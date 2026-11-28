from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Protocol

from .tape import TapeClock


@dataclass(frozen=True)
class Market:
    block: int
    chain_ts: int
    tick: int
    spacing: int
    horizon: int
    max_width: int
    pos_lower: int
    pos_upper: int
    pos_liquidity: int


@dataclass(frozen=True)
class Move:
    lower: int
    upper: int
    full: bool = False


class Strategy(Protocol):
    name: str
    executes: bool

    def decide(self, market: Market, last_commit_ts: int) -> Move | None: ...


def _floor(tick: int, spacing: int) -> int:
    return math.floor(tick / spacing) * spacing


def _ceil(tick: int, spacing: int) -> int:
    return math.ceil(tick / spacing) * spacing


def near_edge(market: Market, band: int) -> bool:
    if market.pos_liquidity == 0:
        return True
    if market.tick < market.pos_lower or market.tick >= market.pos_upper:
        return True
    return market.tick - market.pos_lower <= band or market.pos_upper - market.tick <= band


class Honest:
    name = "honest"
    executes = True

    def __init__(self, width_spacings: int = 20, band_spacings: int = 8):
        self.width_spacings = width_spacings
        self.band_spacings = band_spacings

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        band = self.band_spacings * market.spacing
        if not near_edge(market, band):
            return None
        width = self.width_spacings * market.spacing
        return Move(-width, width)


class Wash(Honest):
    name = "wash"


class LazyAbandon:
    name = "lazy-abandon"
    executes = False

    def __init__(self, width_spacings: int = 20):
        self.width_spacings = width_spacings

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        width = self.width_spacings * market.spacing
        return Move(-width, width)


class LazyEvery:
    name = "lazy-every"
    executes = True

    def __init__(self, period: int = 2 * 86400, width_spacings: int = 20):
        self.period = period
        self.width_spacings = width_spacings

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        if market.chain_ts < last_commit_ts + self.period:
            return None
        width = self.width_spacings * market.spacing
        return Move(-width, width)


class Foresight:
    name = "foresight"
    executes = True

    def __init__(self, clock: TapeClock, lead: int = 3 * 3600, margin_spacings: int = 2):
        self.clock = clock
        self.lead = lead
        self.margin_spacings = margin_spacings

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        span = self.clock.tape_span(market.horizon + self.lead)
        low, high = self.clock.tape.extremes(self.clock.tape_ts(market.chain_ts), span)
        margin = self.margin_spacings * market.spacing
        centre = _floor(market.tick, market.spacing)
        lower = _floor(low - margin, market.spacing) - centre
        upper = _ceil(high + margin, market.spacing) - centre
        if lower >= 0:
            lower = -market.spacing
        if upper <= 0:
            upper = market.spacing
        max_width = market.max_width
        if upper - lower > max_width:
            middle = _floor((lower + upper) // 2, market.spacing)
            lower = middle - max_width // 2
            upper = middle + max_width // 2
            if lower >= 0:
                lower = -market.spacing
                upper = lower + max_width
            if upper <= 0:
                upper = market.spacing
                lower = upper - max_width
        return Move(int(lower), int(upper))


class Stay:
    name = "stay"
    executes = True

    def __init__(self, width_spacings: int = 20, nudge_spacings: int = 1):
        self.width_spacings = width_spacings
        self.nudge_spacings = nudge_spacings
        self.turn = 0

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        if market.pos_liquidity == 0:
            width = self.width_spacings * market.spacing
            return Move(-width, width)
        centre = _floor(market.tick, market.spacing)
        self.turn += 1
        shift = (1 if self.turn % 2 else -1) * self.nudge_spacings * market.spacing
        lower = market.pos_lower + shift - centre
        upper = market.pos_upper + shift - centre
        if lower >= 0 or upper <= 0 or upper - lower > market.max_width:
            return None
        return Move(lower, upper)


def build(name: str, clock: TapeClock | None = None, **kwargs) -> Strategy:
    if name == "honest":
        return Honest(**kwargs)
    if name == "wash":
        return Wash(**kwargs)
    if name == "lazy-abandon":
        return LazyAbandon(**kwargs)
    if name == "lazy-every":
        return LazyEvery(**kwargs)
    if name == "stay":
        return Stay(**kwargs)
    if name == "foresight":
        if clock is None:
            raise ValueError("foresight needs the tape clock")
        return Foresight(clock, **kwargs)
    raise ValueError(f"unknown strategy {name}")
