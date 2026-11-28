from __future__ import annotations

import bisect
import math
import struct
from dataclasses import dataclass
from pathlib import Path

Q96 = 1 << 96
TICK_LOG = math.log(1.0001)


def tick_of(sqrt_price_x96: int) -> int:
    return math.floor(2 * math.log(sqrt_price_x96 / Q96) / TICK_LOG)


@dataclass(frozen=True)
class Leg:
    tape_ts: int
    sqrt_price: int


class Tape:
    def __init__(self, legs: list[Leg]):
        if not legs:
            raise ValueError("empty tape")
        self.legs = legs
        self.tape_times = [leg.tape_ts for leg in legs]

    @classmethod
    def load(cls, path: str | Path, start_day: float = 0, days: float | None = None, rebase_to: int | None = Q96) -> "Tape":
        raw = Path(path).read_bytes()
        count = struct.unpack(">Q", raw[:8])[0]
        if len(raw) != 8 + 32 * count:
            raise ValueError("bad tape length")
        first_ts = int.from_bytes(raw[8:20], "big")
        window_start = first_ts + int(start_day * 86400)
        window_end = None if days is None else window_start + int(days * 86400)
        legs: list[Leg] = []
        for i in range(count):
            offset = 8 + 32 * i
            ts = int.from_bytes(raw[offset:offset + 12], "big")
            if ts < window_start or (window_end is not None and ts >= window_end):
                continue
            legs.append(Leg(ts, int.from_bytes(raw[offset + 12:offset + 32], "big")))
        tape = cls(legs)
        if rebase_to is not None:
            base = legs[0].sqrt_price
            tape = cls([Leg(leg.tape_ts, leg.sqrt_price * rebase_to // base) for leg in legs])
        return tape

    @property
    def start_ts(self) -> int:
        return self.legs[0].tape_ts

    @property
    def end_ts(self) -> int:
        return self.legs[-1].tape_ts

    def duration(self) -> int:
        return self.end_ts - self.start_ts

    def index_after(self, tape_ts: int) -> int:
        return bisect.bisect_right(self.tape_times, tape_ts)

    def sqrt_at(self, tape_ts: int) -> int:
        i = self.index_after(tape_ts)
        return self.legs[0].sqrt_price if i == 0 else self.legs[i - 1].sqrt_price

    def tick_at(self, tape_ts: int) -> int:
        return tick_of(self.sqrt_at(tape_ts))

    def extremes(self, tape_ts: int, span: int) -> tuple[int, int]:
        i = self.index_after(tape_ts)
        j = bisect.bisect_right(self.tape_times, tape_ts + span, lo=i)
        current = self.tick_at(tape_ts)
        lo = hi = current
        for k in range(i, j):
            t = tick_of(self.legs[k].sqrt_price)
            lo, hi = min(lo, t), max(hi, t)
        return lo, hi


class TapeClock:
    def __init__(self, tape: Tape, chain_anchor: int, speed: float = 1):
        self.tape = tape
        self.chain_anchor = chain_anchor
        self.speed = speed

    def tape_ts(self, chain_ts: int) -> int:
        return self.tape.start_ts + int((chain_ts - self.chain_anchor) * self.speed)

    def chain_ts(self, tape_ts: int) -> int:
        return self.chain_anchor + math.ceil((tape_ts - self.tape.start_ts) / self.speed)

    def tape_span(self, chain_seconds: int) -> int:
        return int(chain_seconds * self.speed)

    def finished(self, chain_ts: int) -> bool:
        return self.tape_ts(chain_ts) > self.tape.end_ts
