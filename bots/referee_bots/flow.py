from __future__ import annotations

from dataclasses import dataclass
from typing import Callable

from .chain import GAS, Chain
from .keeper import View
from .sender import Sender
from .tape import TapeClock, Leg, tick_of

Log = Callable[..., None]

AMOUNT_SPECIFIED = -(10**30)
TEST_SETTINGS = (False, False)


@dataclass
class FlowPool:
    label: str
    key: tuple
    pool_id: bytes
    price: int = 0


class FlowBot:
    def __init__(
        self,
        chain: Chain,
        sender: Sender,
        manager,
        router,
        pools: list[FlowPool],
        clock: TapeClock,
        log: Log,
        collapse: bool = False,
    ):
        self.collapse = collapse
        self.paused: set[str] = set()
        self.chain = chain
        self.sender = sender
        self.manager = manager
        self.router = router
        self.pools = pools
        self.clock = clock
        self.log = log
        self.index = self._restore_index()
        self.swaps = 0
        self.tape_done = False

    def _restore_index(self) -> int:
        return self.sender.count("flowleg")

    def _refresh_prices(self) -> None:
        for pool in self.pools:
            pool.price, _ = self.chain.slot0(self.manager, pool.pool_id)

    def expected_price(self, label: str) -> int:
        for pool in self.pools:
            if pool.label == label:
                return pool.price
        raise KeyError(label)

    def step(self, view: View) -> None:
        if self.tape_done:
            return
        deadline = self.clock.tape_ts(view.next_ts)
        legs: list[Leg] = []
        i = self.index
        while i < len(self.clock.tape.legs) and self.clock.tape.legs[i].tape_ts <= deadline:
            legs.append(self.clock.tape.legs[i])
            i += 1
        if legs:
            self._refresh_prices()
        if self.collapse and len(legs) > 1:
            self.index += len(legs) - 1
            legs = legs[-1:]
        for leg in legs:
            self._send_leg(view, leg)
            self.index += 1
        if self.index >= len(self.clock.tape.legs):
            self.tape_done = True
            self.log("flow", simulated=True, note="tape finished", legs=self.index)

    def _send_leg(self, view: View, leg: Leg) -> None:
        self.sender.counts["flowleg"] = self.index + 1
        for pool in self.pools:
            target = leg.sqrt_price
            if target == pool.price or pool.label in self.paused:
                continue
            zero_for_one = target < pool.price
            params = (zero_for_one, AMOUNT_SPECIFIED, target)
            fn = self.router.functions.swap(pool.key, params, TEST_SETTINGS, b"")
            self.sender.submit(f"flowswap:{pool.label}:{self.index}", fn, GAS["swap"], sent_block=view.block)
            pool.price = target
            self.swaps += 1
        self.log("flow", simulated=True, leg=self.index, tick=tick_of(leg.sqrt_price))


class WashTrader:
    def __init__(self, chain: Chain, sender: Sender, router, client, pool: FlowPool, flow: FlowBot, log: Log, every: int = 3 * 3600):
        self.chain = chain
        self.sender = sender
        self.router = router
        self.client = client
        self.pool = pool
        self.flow = flow
        self.log = log
        self.every = every
        self.next_key = f"washnext:{pool.label}"
        self.round_key = f"washround:{pool.label}"
        self.rounds = sender.counts.get(self.round_key, 0)

    def step(self, view: View) -> None:
        self.client.refresh(view.block)
        race = self.client.race()
        if not race.open or view.next_ts >= race.end:
            return
        if view.ts < self.sender.counts.get(self.next_key, 0):
            return
        self.sender.counts[self.next_key] = view.ts + self.every
        lo, hi, liquidity = self.client.position(0)
        if liquidity == 0:
            return
        sqrt_now = self.flow.expected_price(self.pool.label)
        tick = tick_of(sqrt_now)
        target_tick = min(tick + 120, hi - self.client.cfg.spacing)
        if target_tick == tick or target_tick <= lo or target_tick >= hi:
            return
        target_sqrt = int(1.0001 ** (target_tick / 2) * (1 << 96))
        up = target_sqrt > sqrt_now
        swap = self.router.functions.swap
        out = swap(self.pool.key, (not up, AMOUNT_SPECIFIED, target_sqrt), TEST_SETTINGS, b"")
        back = swap(self.pool.key, (up, AMOUNT_SPECIFIED, sqrt_now), TEST_SETTINGS, b"")
        n = self.rounds
        self.sender.counts[self.round_key] = n + 1
        self.sender.submit(f"wash:{self.pool.label}:{n}:out", out, GAS["swap"], sent_block=view.block)
        self.sender.submit(f"wash:{self.pool.label}:{n}:back", back, GAS["swap"], sent_block=view.block)
        self.rounds += 1
        self.log("wash", vault=self.pool.label, tick=tick, target=target_tick, note="second wallet round trip")
