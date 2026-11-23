from __future__ import annotations

from dataclasses import dataclass
from typing import Callable

from eth_abi import encode as abi_encode
from web3 import Web3

from .chain import GAS, Chain
from .client import VaultClient
from .flow import AMOUNT_SPECIFIED, TEST_SETTINGS, FlowPool
from .keeper import View
from .sender import Sender
from .strategies import Market, Move
from .tape import Q96

Log = Callable[..., None]

SWINGS = 8
SETTLE_BEFORE_END = 2 * 3600
HEARTBEAT_SECONDS = 1200
SEASON_MARGIN = 900
DRAW_PARENT_OFFSET = 9
P_DUE = ((1 << 256) - 1) // 24
MAX_GRIND = 5000
REST_SQRT = Q96 + 1


@dataclass(frozen=True)
class Round:
    name: str
    lower: int
    upper: int
    amplitude: int


ROUNDS = (
    Round("no call", -1140, 1260, 300),
    Round("win", -240, 240, 180),
    Round("loss", -1200, 1200, 180),
)


def round_of(cards_closed: int) -> Round | None:
    return ROUNDS[cards_closed] if cards_closed < len(ROUNDS) else None


def swing_tick(round_: Round, elapsed: int, horizon: int) -> int:
    slot = (horizon - SETTLE_BEFORE_END) // (SWINGS + 1)
    index = elapsed // slot
    if index >= SWINGS:
        return 0
    return round_.amplitude if index % 2 == 0 else -round_.amplitude


def sqrt_of(tick: int) -> int:
    return int(1.0001 ** (tick / 2) * Q96)


NEVER_RACED = (1 << 40) - 1


class ScenarioStrategy:
    name = "scenario"
    executes = True

    def __init__(self, client: VaultClient):
        self.client = client

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        round_ = round_of(self.client.card_count())
        held = self.client.held_since()
        if round_ is None or (held != NEVER_RACED and market.chain_ts < held + market.horizon + SEASON_MARGIN):
            return None
        return Move(round_.lower, round_.upper)


class OwnTick:
    name = "scripted"

    def __init__(self, client: VaultClient):
        self.client = client

    def outside_tick(self, chain_ts: int) -> int:
        return self.client.slot0()[1]


class ScenarioFlow:
    def __init__(self, sender: Sender, router, client: VaultClient, pool: FlowPool, log: Log):
        self.sender = sender
        self.router = router
        self.client = client
        self.pool = pool
        self.log = log
        self.beat_key = f"scnbeat:{pool.label}"

    def step(self, view: View) -> None:
        self.client.refresh(view.block)
        race = self.client.race()
        current, _ = self.client.slot0()
        if race.open:
            round_ = round_of(self.client.card_count())
            tick = 0 if round_ is None else swing_tick(round_, view.next_ts - race.start, self.client.cfg.horizon)
            target = sqrt_of(tick) if tick != 0 else REST_SQRT
        else:
            if view.ts < self.sender.counts.get(self.beat_key, 0):
                return
            self.sender.counts[self.beat_key] = view.ts + HEARTBEAT_SECONDS
            target = REST_SQRT + 1 if current == REST_SQRT else REST_SQRT
        if target != current:
            self._swap(view, target, current)

    def _swap(self, view: View, target: int, current: int) -> None:
        n = self.sender.counts.get("scnswap", 0)
        self.sender.counts["scnswap"] = n + 1
        zero_for_one = target < current
        fn = self.router.functions.swap(self.pool.key, (zero_for_one, AMOUNT_SPECIFIED, target), TEST_SETTINGS, b"")
        self.sender.submit(f"flowswap:{self.pool.label}:{n}", fn, GAS["swap"], sent_block=view.block)


class DrawPin:
    def __init__(self, chain: Chain, clients: list[VaultClient]):
        self.chain = chain
        self.clients = clients

    def commits_due(self, block: int) -> list[bytes]:
        due = []
        for client in self.clients:
            client.refresh(block)
            commitment = client.commitment()
            if commitment.state == 1 and commitment.at + DRAW_PARENT_OFFSET == block + 1:
                due.append(commit_id(client.cfg.vault, commitment.nonce, commitment.at))
        return due

    def mine(self, next_ts: int, ids: list[bytes]) -> None:
        for _ in range(MAX_GRIND):
            snapshot = self.chain.rpc("evm_snapshot")
            self.chain.rpc("anvil_setNextBlockTimestamp", [next_ts])
            self.chain.mine()
            block_hash = bytes(self.chain.w3.eth.get_block("latest")["hash"])
            if all(int.from_bytes(Web3.keccak(block_hash + i), "big") < P_DUE for i in ids):
                return
            self.chain.rpc("evm_revert", [snapshot])
        raise RuntimeError("no block hash drew the commit within the grind limit")


def commit_id(vault: str, nonce: int, commit_block: int) -> bytes:
    return bytes(Web3.keccak(abi_encode(["address", "uint256", "uint256"], [Web3.to_checksum_address(vault), nonce, commit_block])))
