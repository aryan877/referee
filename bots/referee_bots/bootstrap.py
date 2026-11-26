from __future__ import annotations

import json
import re
from dataclasses import asdict
from pathlib import Path

from web3 import Web3

from .chain import ANVIL_KEYS, Chain, GAS, Key, artifact
from .client import PoolConfig
from .tape import Q96

LV = 200_000_000_000_000_000
SEED = 20_000_000_000_000_000
DEPTH_MULTIPLE = 10
MAX_UINT = (1 << 256) - 1
TOKENS_EACH = 10**24
DEPOSIT_TOLERANCE_BPS = 50

SCRIPT_VAULTS = {
    600: ("fast", 500, 10, 150, 400, "honest"),
    86400: ("foresight", 3000, 60, 1800, 2400, "foresight"),
    604800: ("slow", 6000, 120, 1800, 4800, "honest"),
}

EXTRA_VAULTS = [
    ("honest", 3100, 60, 86400, 1800, 2400, "honest"),
    ("lazy", 3200, 60, 86400, 1800, 2400, "lazy-abandon"),
    ("wash", 3300, 60, 86400, 1800, 2400, "wash"),
    ("stay", 3400, 60, 86400, 1800, 2400, "stay"),
]
SCENARIO_VAULT = ("scenario", 3500, 60, 86400, 1800, 2400, "scenario")
RECKLESS_VAULT = ("reckless", 3600, 60, 86400, 1800, 2400, "reckless")
BOOK_POOL = "honest"
BOOK_HALF_SPACINGS = 10
BOOK_LABEL = "A third-party LP's PositionManager NFTs"

LABELS = {
    "fast": "Honest, 10-minute races",
    "foresight": "Perfect foresight (reads the tape ahead)",
    "slow": "Honest, 7-day races",
    "honest": "Honest re-centre",
    "lazy": "Lazy (commits, never moves)",
    "wash": "Wash trader",
    "stay": "Nudger (shifts one tick spacing)",
    "scenario": "Scripted rounds",
    "reckless": "Reckless (stakes each move on one side)",
}


def parse_deploy(log_text: str) -> dict:
    patterns = {
        "manager": r"PoolManager (0x[0-9a-fA-F]{40})",
        "hook": r"RefereeHook \(flags 0x10E0\) (0x[0-9a-fA-F]{40})",
        "lens": r"RefereeLens (0x[0-9a-fA-F]{40})",
        "planner": r"VaultPlanner (0x[0-9a-fA-F]{40})",
        "factory": r"VaultFactory (0x[0-9a-fA-F]{40})",
        "depth": r"DepthLP \(independent full-range depth\), its owner (0x[0-9a-fA-F]{40})",
        "positions": r"PositionAdapter, PositionManager (0x[0-9a-fA-F]{40})",
        "posm": r"PositionAdapter, PositionManager 0x[0-9a-fA-F]{40} (0x[0-9a-fA-F]{40})",
    }
    out = {name: re.search(p, log_text).group(1) for name, p in patterns.items()}
    tokens = re.search(r"currency0 / currency1 (0x[0-9a-fA-F]{40}) (0x[0-9a-fA-F]{40})", log_text)
    out["token0"], out["token1"] = tokens.group(1), tokens.group(2)
    vaults = re.findall(r"ScoredVault, curator, horizon \(s\) (0x[0-9a-fA-F]{40}) (0x[0-9a-fA-F]{40}) (\d+)", log_text)
    out["vaults"] = [(addr, curator, int(hz)) for addr, curator, hz in vaults]
    return out


def deploy_block(chain: Chain, address: str) -> int:
    target = Web3.to_checksum_address(address)
    low, high = 0, int(chain.w3.eth.block_number)
    while low < high:
        mid = (low + high) // 2
        if chain.w3.eth.get_code(target, block_identifier=mid):
            high = mid
        else:
            low = mid + 1
    return low


def _with_tolerance(amount: int) -> int:
    return amount + amount * DEPOSIT_TOLERANCE_BPS // 10_000 + 1


def _send(chain: Chain, key: Key, fn, gas: int, value: int = 0):
    tx = fn.build_transaction(
        {
            "from": key.address,
            "nonce": chain.w3.eth.get_transaction_count(key.address, "pending"),
            "gas": gas,
            "gasPrice": chain.w3.eth.gas_price,
            "value": value,
            "chainId": chain.w3.eth.chain_id,
        }
    )
    signed = chain.w3.eth.account.sign_transaction(tx, key.private_key)
    tx_hash = chain.w3.eth.send_raw_transaction(signed.raw_transaction)
    receipt = chain.w3.eth.wait_for_transaction_receipt(tx_hash, timeout=60)
    if receipt["status"] != 1:
        raise RuntimeError(f"transaction reverted: {tx_hash.hex()}")
    return receipt


def _deploy(chain: Chain, key: Key, name: str, args: tuple):
    built = artifact(name)
    factory = chain.w3.eth.contract(abi=built["abi"], bytecode=built["bytecode"]["object"])
    receipt = _send(chain, key, factory.constructor(*args), GAS["deploy"])
    return receipt["contractAddress"]


def pool_id(key: tuple) -> bytes:
    c0, c1, fee, spacing, hook = key
    encoded = (
        int(c0, 16).to_bytes(32, "big")
        + int(c1, 16).to_bytes(32, "big")
        + fee.to_bytes(32, "big")
        + (spacing & ((1 << 256) - 1)).to_bytes(32, "big")
        + int(hook, 16).to_bytes(32, "big")
    )
    return bytes(Web3.keccak(encoded))


def _usable(spacing: int) -> tuple[int, int]:
    max_tick = 887272
    return -(max_tick // spacing) * spacing, (max_tick // spacing) * spacing


def _full_range_depth(chain: Chain, depth, lp: Key, key: tuple, spacing: int, delta: int) -> None:
    low, high = _usable(spacing)
    _send(chain, lp, depth.functions.modify(key, low, high, delta), GAS["modify"])


def launch_extra_vault(chain: Chain, factory_addr: str, curator: Key, addresses: dict, cfg) -> str:
    name, fee, spacing, horizon, mark, width, strategy = cfg
    c0, c1 = addresses["token0"], addresses["token1"]
    hook = addresses["hook"]
    params = (hook, c0, c1, fee, spacing, horizon, mark, width, Q96, -20 * spacing, 20 * spacing, SEED)
    factory = chain.contract("VaultFactory", factory_addr)
    built = artifact("ScoredVault")
    code = bytes.fromhex(built["bytecode"]["object"].removeprefix("0x"))
    predicted = chain.call(factory.functions.predict(curator.address, code, params), block="latest")
    _send(chain, curator, factory.functions.create(code, params), GAS["create"])
    return predicted


def enrol_book(chain: Chain, deployer: Key, owner: Key, addresses: dict, pools: list[dict]) -> dict:
    """A third-party LP mints one PositionManager NFT in the honest pool and enrols it, through an operator contract it
    approves on the PositionManager. The NFT stays its own and nothing is ever paid to it."""
    entry = next(p for p in pools if p["label"] == BOOK_POOL)
    key = tuple(entry["pool_key"])
    posm = chain.contract("PositionManager", addresses["posm"])
    operator = _deploy(
        chain, owner, "PositionLP", (addresses["manager"], addresses["posm"], addresses["positions"], owner.address)
    )
    lp = chain.contract("PositionLP", operator)
    for name in ("token0", "token1"):
        token = chain.contract("MockERC20", addresses[name])
        _send(chain, deployer, token.functions.transfer(owner.address, TOKENS_EACH), GAS["transfer"])
        _send(chain, owner, token.functions.approve(operator, MAX_UINT), GAS["approve"])
    _send(chain, owner, posm.functions.setApprovalForAll(operator, True), GAS["approve"])
    manager = chain.contract("PoolManager", addresses["manager"])
    _, tick = chain.slot0(manager, bytes.fromhex(entry["pool_id"].removeprefix("0x")))
    spacing = entry["spacing"]
    centre = (tick // spacing) * spacing
    half = BOOK_HALF_SPACINGS * spacing
    liquidity = LV // 2
    _send(chain, owner, lp.functions.mint(key, centre - half, centre + half, liquidity), GAS["book"])
    _send(chain, owner, lp.functions.enrol(addresses["hook"], key), GAS["enrol"])
    return {
        "label": "book",
        "display": BOOK_LABEL,
        "owner": owner.address,
        "operator": operator,
        "pool_label": entry["label"],
        "pool_display": entry["display"],
        "pool_id": entry["pool_id"],
        "pool_key": list(key),
        "spacing": spacing,
        "half": half,
        "liquidity": liquidity,
        "horizon": entry["horizon"],
    }


def bootstrap(
    chain: Chain,
    deploy_log: Path,
    config_path: Path,
    web_config_path: Path,
    tape_path: str,
    warp: int,
    depth_overrides: dict[str, int] | None = None,
    scenario: bool = False,
) -> dict:
    chain.set_automine(True)
    deployer = Key("deployer", ANVIL_KEYS["deployer"])
    curator = Key("curator", ANVIL_KEYS["curator"])
    depositor = Key("depositor", ANVIL_KEYS["depositor"])
    flow = Key("flow", ANVIL_KEYS["flow"])
    lp = Key("lp", ANVIL_KEYS["lp"])
    poker = Key("poker", ANVIL_KEYS["poker"])
    wash = Key("wash", ANVIL_KEYS["wash"])
    book = Key("book", ANVIL_KEYS["book"])
    addresses = parse_deploy(deploy_log.read_text())
    token0 = chain.contract("MockERC20", addresses["token0"])
    token1 = chain.contract("MockERC20", addresses["token1"])
    depth = chain.contract("DepthLP", addresses["depth"])

    router = _deploy(chain, deployer, "PoolSwapTest", (addresses["manager"],))
    addresses["router"] = router

    for who in (depositor, flow, wash):
        for token in (token0, token1):
            _send(chain, deployer, token.functions.transfer(who.address, TOKENS_EACH), GAS["transfer"])
    for who in (flow, wash):
        for token in (token0, token1):
            _send(chain, who, token.functions.approve(router, MAX_UINT), GAS["approve"])

    created: list[tuple[str, tuple]] = []
    for addr, _, horizon in addresses["vaults"]:
        created.append((addr, SCRIPT_VAULTS[horizon]))
    for cfg in [*EXTRA_VAULTS, *([SCENARIO_VAULT, RECKLESS_VAULT] if scenario else [])]:
        addr = launch_extra_vault(chain, addresses["factory"], curator, addresses, cfg)
        created.append((addr, (cfg[0], cfg[1], cfg[2], cfg[4], cfg[5], cfg[6])))

    pools: list[dict] = []
    for addr, cfg in created:
        name, fee, spacing, mark, width, strategy = cfg
        key = (addresses["token0"], addresses["token1"], fee, spacing, addresses["hook"])
        vault = chain.contract("ScoredVault", addr)
        horizon = chain.call(vault.functions.refereeConfig(), block="latest")[1]
        for token in (token0, token1):
            _send(chain, depositor, token.functions.approve(addr, MAX_UINT), GAS["approve"])
        quote = chain.call(
            vault.functions.deposit(LV - SEED, MAX_UINT, MAX_UINT), sender=depositor.address, block="latest"
        )
        _send(
            chain,
            depositor,
            vault.functions.deposit(LV - SEED, *(_with_tolerance(q) for q in quote)),
            GAS["deposit"],
        )
        total_supply = chain.call(vault.functions.totalSupply(), block="latest")
        existing = 2 * SEED if name in ("fast", "foresight", "slow") else 0
        multiple = (depth_overrides or {}).get(name, DEPTH_MULTIPLE)
        delta = max(int(multiple * total_supply) - existing, 0)
        if delta > 0:
            _full_range_depth(chain, depth, lp, key, spacing, delta)
        pid = pool_id(key)
        pools.append(
            asdict(
                PoolConfig(
                    name, addr, pid.hex(), key, fee, spacing, horizon, mark, width, strategy,
                )
            )
        )
        pools[-1]["pool_id"] = "0x" + pid.hex()
        pools[-1]["display"] = LABELS[name]
        pools[-1]["slot0"] = "0x" + Web3.keccak(pid + (6).to_bytes(32, "big")).hex()

    outside = []
    if int(addresses.get("positions", "0x0"), 16) and any(p["label"] == BOOK_POOL for p in pools):
        outside.append(enrol_book(chain, deployer, book, addresses, pools))
    config = {
        "rpc": chain.url,
        "warp": warp,
        "deploy_block": deploy_block(chain, addresses["hook"]),
        "tape": str(tape_path),
        "addresses": {k: v for k, v in addresses.items() if k != "vaults"},
        "pools": pools,
        "outside": outside,
        "keys": {
            "curator": curator.address,
            "depositor": depositor.address,
            "flow": flow.address,
            "lp": lp.address,
            "poker": poker.address,
            "wash": wash.address,
            "book": book.address,
        },
    }
    config_path.parent.mkdir(parents=True, exist_ok=True)
    config_path.write_text(json.dumps(config, indent=2))
    web_config = {
        "rpc": config["rpc"],
        "warp": warp,
        "deploy_block": config["deploy_block"],
        "addresses": config["addresses"],
        "keys": config["keys"],
        "pools": [
            {
                k: p[k]
                for k in ("label", "vault", "pool_id", "slot0", "fee", "spacing", "horizon", "mark_window", "max_width", "strategy", "display")
            }
            for p in pools
        ],
        "outside": [
            {k: o[k] for k in ("label", "display", "owner", "pool_id", "pool_display", "horizon")} for o in outside
        ],
    }
    web_config_path.parent.mkdir(parents=True, exist_ok=True)
    web_config_path.write_text(json.dumps(web_config, indent=2))
    return config


__all__ = ["bootstrap", "deploy_block", "parse_deploy", "pool_id", "LV", "SEED"]
