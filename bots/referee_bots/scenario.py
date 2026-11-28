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


def swing_tick(round_: Round, elapsed: int, horizon: int, settle_before_end: int = SETTLE_BEFORE_END) -> int:
    slot = (horizon - settle_before_end) // (SWINGS + 1)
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

    def __init__(self, client: VaultClient, season_margin: int = SEASON_MARGIN):
        self.client = client
        self.season_margin = season_margin

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        round_ = round_of(self.client.card_count())
        held = self.client.held_since()
        if round_ is None or (held != NEVER_RACED and market.chain_ts < held + market.horizon + self.season_margin):
            return None
        return Move(round_.lower, round_.upper)


RECKLESS_DROP = 2400
RECKLESS_RISE = 420
RECKLESS_HOLD_AFTER = 3600


def reckless_rest(cards_closed: int, rise: int = RECKLESS_RISE) -> int:
    return rise * (cards_closed + 1)


class RecklessStrategy:
    """Concentrates the whole vault in the narrowest range at the price, one spacing each side, every race."""

    name = "reckless"
    executes = True

    def __init__(self, client: VaultClient):
        self.client = client

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        if self.client.fired():
            return None
        return Move(-market.spacing, market.spacing)


class RecklessFlow:
    """The reckless pool's own market. Between races the price rests RECKLESS_RISE ticks above the last rest, inside one
    step of the vault's last range, so each move leaves a twin lower down. An hour after each move the price falls
    RECKLESS_DROP ticks below the rest and stays there to the close: the narrow range turns all its token1 into token0 at
    the top of the fall and the twin lower down, so every race is a loss."""

    def __init__(
        self,
        sender: Sender,
        router,
        client: VaultClient,
        pool: FlowPool,
        log: Log,
        rise: int = RECKLESS_RISE,
        drop: int = RECKLESS_DROP,
        hold_after: int = RECKLESS_HOLD_AFTER,
        heartbeat: int = HEARTBEAT_SECONDS,
    ):
        self.sender = sender
        self.router = router
        self.client = client
        self.pool = pool
        self.log = log
        self.rise = rise
        self.drop = drop
        self.hold_after = hold_after
        self.heartbeat = heartbeat
        self.beat_key = f"recklessbeat:{pool.label}"

    def step(self, view: View) -> None:
        self.client.refresh(view.block)
        race = self.client.race()
        current, _ = self.client.slot0()
        rest = reckless_rest(self.client.card_count(), self.rise)
        if race.open:
            if view.next_ts < race.start + self.hold_after:
                return
            target = sqrt_of(rest - self.drop)
        else:
            if view.ts < self.sender.counts.get(self.beat_key, 0):
                return
            self.sender.counts[self.beat_key] = view.ts + self.heartbeat
            at_rest = sqrt_of(rest) + 1
            target = at_rest + 1 if current == at_rest else at_rest
        if target != current:
            n = self.sender.counts.get("recklessswap", 0)
            self.sender.counts["recklessswap"] = n + 1
            fn = self.router.functions.swap(self.pool.key, (target < current, AMOUNT_SPECIFIED, target), TEST_SETTINGS, b"")
            self.sender.submit(f"flowswap:{self.pool.label}:r{n}", fn, GAS["swap"], sent_block=view.block)


class FiredExit:
    """Once a fired vault is parked, its depositor takes all its shares out of the idle claims."""

    def __init__(self, sender: Sender, clients: list[VaultClient], log: Log):
        self.sender = sender
        self.clients = clients
        self.log = log
        self.done: set[str] = set()

    def step(self, view: View) -> None:
        for client in self.clients:
            label = client.cfg.label
            client.refresh(view.block)
            if label in self.done or not client.parked():
                continue
            shares = client.shares_of(self.sender.key.address)
            self.done.add(label)
            if shares == 0:
                continue
            self.sender.submit(f"{label}:exit", client.withdraw_fn(shares), GAS["withdraw"], sent_block=view.block)
            self.log("exit", vault=label, shares=shares, by="depositor")


class OwnTick:
    name = "scripted"

    def __init__(self, client: VaultClient):
        self.client = client

    def outside_tick(self, chain_ts: int) -> int:
        return self.client.slot0()[1]


class ScenarioFlow:
    def __init__(
        self,
        sender: Sender,
        router,
        client: VaultClient,
        pool: FlowPool,
        log: Log,
        settle_before_end: int = SETTLE_BEFORE_END,
        heartbeat: int = HEARTBEAT_SECONDS,
    ):
        self.sender = sender
        self.router = router
        self.client = client
        self.pool = pool
        self.log = log
        self.settle_before_end = settle_before_end
        self.heartbeat = heartbeat
        self.beat_key = f"scnbeat:{pool.label}"

    def step(self, view: View) -> None:
        self.client.refresh(view.block)
        race = self.client.race()
        current, _ = self.client.slot0()
        if race.open:
            round_ = round_of(self.client.card_count())
            elapsed = view.next_ts - race.start
            tick = 0 if round_ is None else swing_tick(round_, elapsed, self.client.cfg.horizon, self.settle_before_end)
            target = sqrt_of(tick) if tick != 0 else REST_SQRT
        else:
            if view.ts < self.sender.counts.get(self.beat_key, 0):
                return
            self.sender.counts[self.beat_key] = view.ts + self.heartbeat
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
