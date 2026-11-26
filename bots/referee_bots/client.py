from __future__ import annotations

from dataclasses import dataclass

from web3 import Web3

from .chain import Chain
from .tape import tick_of

F_OPEN = 1
F_LAPSE = 32768
POOL_NAMESPACE = 0x726566657265652e706f6f6c
SEATS_WORD = 40
SEAT_STRIDE = 16
SEAT_COMMIT_WORD = 8
COMMIT_TICK_SHIFT = 56
EXECUTE_BAND_TICKS = 120


@dataclass(frozen=True)
class PoolConfig:
    label: str
    vault: str
    pool_id: bytes
    pool_key: tuple
    fee: int
    spacing: int
    horizon: int
    mark_window: int
    max_width: int
    strategy: str


@dataclass(frozen=True)
class Commitment:
    at: int
    nonce: int
    lower: int
    upper: int
    state: int
    full: bool


@dataclass(frozen=True)
class Window:
    pending: bool
    open: bool
    n_star: int
    lapse_block: int


@dataclass(frozen=True)
class Plan:
    n_star: int
    s_ref: int
    v_pre: int
    ok: bool
    bid: bool
    ref_tick: int
    tick_lower: int
    tick_upper: int


@dataclass(frozen=True)
class Race:
    start: int
    end: int
    mark_start: int
    flags: int
    centre: int

    @property
    def open(self) -> bool:
        return bool(self.flags & F_OPEN)


class VaultClient:
    def __init__(self, chain: Chain, cfg: PoolConfig, addresses: dict, curator: str):
        self.chain = chain
        self.cfg = cfg
        self.curator = curator
        self._cache_block = -1
        self._cache: dict[str, object] = {}
        self.vault = chain.contract("ScoredVault", cfg.vault)
        self.planner = chain.contract("VaultPlanner", addresses["planner"])
        self.lens = chain.contract("RefereeLens", addresses["lens"])
        self.hook = chain.contract("RefereeHook", addresses["hook"])
        self.manager = chain.contract("PoolManager", addresses["manager"])

    def refresh(self, block: int) -> None:
        if block != self._cache_block:
            self._cache_block = block
            self._cache.clear()

    def _cached(self, name: str, reader):
        if name not in self._cache:
            self._cache[name] = reader()
        return self._cache[name]

    def commitment(self) -> Commitment:
        def read():
            at, nonce, lo, hi, state, full = self.chain.call(self.vault.functions.commitment(), block="latest")
            return Commitment(int(at), int(nonce), int(lo), int(hi), int(state), bool(full))

        return self._cached("commitment", read)

    def window(self) -> Window:
        def read():
            pending, open_, n_star, lapse_block = self.chain.call(self.planner.functions.window(self.cfg.vault))
            return Window(bool(pending), bool(open_), int(n_star), int(lapse_block))

        return self._cached("window", read)

    def plan(self) -> Plan:
        p = self.chain.call(self.planner.functions.plan(self.cfg.vault))
        return Plan(int(p[0]), int(p[1]), int(p[2]), bool(p[3]), bool(p[4]), int(p[5]), int(p[6]), int(p[7]))

    def race(self) -> Race:
        def read():
            r = self.chain.call(self.lens.functions.race(self.cfg.pool_id, 0), block="latest")
            return Race(int(r[0]), int(r[1]), int(r[2]), int(r[3]), int(r[9]))

        return self._cached("race", read)

    def lapse_armed(self) -> bool:
        return self._cached(
            "armed", lambda: bool(self.chain.call(self.lens.functions.header(self.cfg.pool_id), block="latest")[8])
        )

    def slot0(self, block: str = "latest") -> tuple[int, int]:
        if block != "latest":
            return self.chain.slot0(self.manager, self.cfg.pool_id, block=block)
        return self._cached("slot0", lambda: self.chain.slot0(self.manager, self.cfg.pool_id, block="latest"))

    def position(self, k: int = 0) -> tuple[int, int, int]:
        def read():
            lo, hi, liquidity = self.chain.call(self.vault.functions.position(k), block="latest")
            return int(lo), int(hi), int(liquidity)

        return self._cached(f"position{k}", read)

    def card_count(self) -> int:
        return self._cached("cards", lambda: int(self.chain.call(self.lens.functions.cards(self.cfg.vault), block="latest")))

    def held_since(self) -> int:
        return self._cached("held", lambda: int(self.chain.call(self.lens.functions.seat(self.cfg.pool_id, 0), block="latest")[4]))

    def simulate(self, fn, sender: str) -> None:
        self.chain.call(fn, sender=sender)

    def commit_fn(self, lower: int, upper: int, full: bool):
        return self.vault.functions.commitFullRange() if full else self.vault.functions.commit(lower, upper)

    def execute_fn(self):
        return self.vault.functions.execute()

    def lapse_fn(self):
        return self.vault.functions.lapse()

    def refused(self) -> bool:
        return bool(self.chain.call(self.planner.functions.refused(self.cfg.vault), block="latest"))

    def redraw_fn(self):
        return self.vault.functions.redraw()

    def accrue_fn(self):
        return self.vault.functions.accrue()

    def fired(self) -> bool:
        return self._cached("fired", lambda: bool(self.chain.call(self.vault.functions.fired(), block="latest")))

    def parked(self) -> bool:
        return self._cached("parked", lambda: bool(self.chain.call(self.vault.functions.parked(), block="latest")))

    def shares_of(self, owner: str) -> int:
        return int(self.chain.call(self.vault.functions.balanceOf(owner), block="latest"))

    def fire_fn(self):
        return self.vault.functions.fire()

    def withdraw_fn(self, shares: int):
        return self.vault.functions.withdraw(shares, 0, 0)

    def settle_fn(self):
        return self.hook.functions.settle(self.cfg.vault)

    def sync_fn(self):
        return self.hook.functions.sync(self.cfg.vault)

    def refusal_reason(self, plan: Plan) -> str:
        spot, _ = self.slot0(block="pending")
        planner = self.planner.functions
        block_open = self.chain.call(planner.openPrice(self.hook.address, self.cfg.pool_id, self.chain.latest_block()[0] + 1))
        window_open = self.chain.call(planner.openPrice(self.hook.address, self.cfg.pool_id, plan.n_star))
        if not self.chain.call(planner.guard(spot, block_open, self.cfg.fee // 4)):
            return "spot moved past a quarter of the fee inside this block"
        if not self.chain.call(planner.guard(spot, window_open, self.cfg.fee)):
            return "spot moved past the fee from the window's opening price"
        if abs(tick_of(window_open) - self.commit_tick()) > EXECUTE_BAND_TICKS:
            return "the window's opening price is over 120 ticks from the commit tick"
        if plan.bid:
            return "a full-range commit cannot run when the price has left the step"
        return "guards refused"

    def commit_tick(self) -> int:
        slot = int.from_bytes(Web3.keccak(self.cfg.pool_id + POOL_NAMESPACE.to_bytes(32, "big")), "big") + SEATS_WORD + SEAT_COMMIT_WORD
        word = self.chain.call(self.hook.get_function_by_signature("extsload(bytes32)")(slot.to_bytes(32, "big")))
        tick = (int.from_bytes(word, "big") >> COMMIT_TICK_SHIFT) & 0xFFFFFF
        return tick - (1 << 24) if tick >= 1 << 23 else tick

    def block_timestamp(self, block: int) -> int:
        return int(self.chain.w3.eth.get_block(block)["timestamp"])
