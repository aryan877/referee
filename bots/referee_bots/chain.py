from __future__ import annotations

import json
import os
import re
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from eth_account import Account
from eth_abi import decode as abi_decode
from web3 import Web3
from web3.exceptions import ContractCustomError, ContractLogicError, TransactionNotFound, Web3RPCError

ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = Path(os.environ.get("REFEREE_OUT", ROOT / "out"))
Q96 = 1 << 96
POOLS_SLOT = 6

ANVIL_KEYS = {
    "deployer": "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80",
    "curator": "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d",
    "depositor": "0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a",
    "flow": "0x7c852118294e51e653712a81e05800f419141751be58f605c371e15141b007a6",
    "lp": "0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a",
    "poker": "0x8b3a350cf5c34c9194ca85829a2df0ec3153be0318b5e2d3348e872092edffba",
    "wash": "0x92db14e403b83dfe3df233f83dfa3a0d7096f21ca9b0d6d6b8d88b2b4ec1564e",
    "book": "0x4bbbf85ce3377467afe5d46f804f221813b2bb87f24d81f60f1fcdbf7cbf4356",
}

ARTIFACTS = [
    "ScoredVault",
    "VaultPlanner",
    "RefereeLens",
    "RefereeHook",
    "RaceLib",
    "VaultFactory",
    "PoolManager",
    "PoolSwapTest",
    "DepthLP",
    "MockERC20",
    "Pool",
    "TickMath",
    "Hooks",
    "SafeCast",
    "CurrencyReserves",
    "Position",
    "PositionManager",
    "PositionAdapter",
    "PositionLP",
    "DrawPusher",
]

GAS = {
    "commit": 1_200_000,
    "execute": 3_000_000,
    "swap": 2_500_000,
    "accrue": 2_000_000,
    "settle": 1_200_000,
    "sync": 800_000,
    "lapse": 2_000_000,
    "redraw": 600_000,
    "fire": 1_000_000,
    "withdraw": 1_500_000,
    "deposit": 2_000_000,
    "approve": 120_000,
    "transfer": 120_000,
    "modify": 1_500_000,
    "create": 8_000_000,
    "deploy": 6_000_000,
    "book": 3_000_000,
    "enrol": 2_000_000,
}


class NamedRevert(Exception):
    def __init__(self, name: str, data: str = ""):
        super().__init__(name)
        self.name = name
        self.data = data


def artifact(name: str) -> dict:
    matches = sorted(OUT_DIR.glob(f"*.sol/{name}.json"))
    if not matches:
        raise FileNotFoundError(f"{name}.json not found under {OUT_DIR}: run forge build first")
    return json.loads(matches[0].read_text())


class Errors:
    def __init__(self, names: list[str] = ARTIFACTS):
        self.by_selector: dict[str, str] = {}
        for name in names:
            try:
                abi = artifact(name)["abi"]
            except FileNotFoundError:
                continue
            for item in abi:
                if item.get("type") != "error":
                    continue
                types = ",".join(i["type"] for i in item["inputs"])
                sig = f"{item['name']}({types})"
                selector = Web3.keccak(text=sig)[:4].hex()
                self.by_selector[selector] = item["name"]

    def name_of(self, data: str) -> str:
        if not data:
            return "EmptyRevert"
        hexdata = data[2:] if data.startswith("0x") else data
        selector = hexdata[:8]
        if selector == "08c379a0":
            try:
                reason = abi_decode(["string"], bytes.fromhex(hexdata[8:]))[0]
            except Exception:
                reason = "unreadable"
            return f"Error({reason})"
        if selector in self.by_selector:
            return self.by_selector[selector]
        return f"Unknown({selector})"


def revert_data(exc: Exception) -> str:
    data = getattr(exc, "data", None)
    if isinstance(data, str) and data.startswith("0x"):
        return data
    text = str(exc)
    match = re.search(r"0x[0-9a-fA-F]{8,}", text)
    return match.group(0) if match else ""


def decode_exception(exc: Exception, errors: Errors) -> NamedRevert:
    if isinstance(exc, NamedRevert):
        return exc
    return NamedRevert(errors.name_of(revert_data(exc)), revert_data(exc))


@dataclass
class Key:
    role: str
    private_key: str = field(repr=False)
    address: str = field(init=False)

    def __post_init__(self):
        self.address = Account.from_key(self.private_key).address


class PatientProvider(Web3.HTTPProvider):
    """Waits and retries when a public RPC answers a request with its rate limit."""

    LIMITED = (-32005, -32029, 429)

    def make_request(self, method, params):
        for attempt in range(6):
            response = super().make_request(method, params)
            error = response.get("error") if isinstance(response, dict) else None
            if not error or error.get("code") not in self.LIMITED and "rate limit" not in str(error.get("message", "")).lower():
                return response
            print(f"rate limited on {method}, waiting {0.5 * 2**attempt}s", file=sys.stderr, flush=True)
            time.sleep(0.5 * 2**attempt)
        return response


class Chain:
    def __init__(self, url: str, errors: Errors | None = None):
        self.url = url
        self.w3 = Web3(PatientProvider(url, request_kwargs={"timeout": 30}))
        self.errors = errors or Errors()
        self.contracts: dict[tuple[str, str], Any] = {}

    def contract(self, name: str, address: str):
        key = (name, address)
        if key not in self.contracts:
            self.contracts[key] = self.w3.eth.contract(
                address=Web3.to_checksum_address(address), abi=artifact(name)["abi"]
            )
        return self.contracts[key]

    def latest_block(self) -> tuple[int, int]:
        block = self.w3.eth.get_block("latest")
        return int(block["number"]), int(block["timestamp"])

    def rpc(self, method: str, params: list | None = None):
        response = self.w3.provider.make_request(method, params or [])
        if "error" in response:
            raise RuntimeError(f"{method}: {response['error']}")
        return response.get("result")

    def mine(self) -> None:
        self.rpc("evm_mine")

    def set_automine(self, enabled: bool) -> None:
        self.rpc("evm_setAutomine", [enabled])

    def slot0(self, manager, pool_id: bytes, block="latest") -> tuple[int, int]:
        slot = Web3.keccak(pool_id + POOLS_SLOT.to_bytes(32, "big"))
        word = int.from_bytes(
            manager.get_function_by_signature("extsload(bytes32)")(slot).call(block_identifier=block), "big"
        )
        sqrt = word & ((1 << 160) - 1)
        tick = (word >> 160) & 0xFFFFFF
        if tick >= 1 << 23:
            tick -= 1 << 24
        return sqrt, tick

    def call(self, fn, sender: str | None = None, block: str = "pending"):
        try:
            tx = {"from": sender} if sender else {}
            return fn.call(tx, block_identifier=block)
        except (ContractCustomError, ContractLogicError, Web3RPCError, ValueError) as exc:
            raise decode_exception(exc, self.errors) from exc

    def receipt(self, tx_hash: str):
        try:
            return self.w3.eth.get_transaction_receipt(tx_hash)
        except TransactionNotFound:
            return None


__all__ = [
    "ROOT",
    "OUT_DIR",
    "Q96",
    "ANVIL_KEYS",
    "GAS",
    "NamedRevert",
    "Errors",
    "Key",
    "Chain",
    "artifact",
    "decode_exception",
]
