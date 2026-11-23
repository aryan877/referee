from __future__ import annotations

from typing import Callable

from .chain import GAS, Chain, NamedRevert
from .keeper import View
from .sender import Sender

Log = Callable[..., None]

MOVE_EVERY_RACES = 2


class BookLP:
    """A third-party LP holding PositionManager NFTs in one Referee pool. It re-centres about every other race length
    through an operator contract it approved; the NFTs stay its own. Anyone may sync and settle its races; this bot does
    both itself. It is scored like a vault and never paid."""

    def __init__(self, chain: Chain, sender: Sender, entry: dict, addresses: dict, log: Log):
        self.chain = chain
        self.sender = sender
        self.entry = entry
        self.owner = entry["owner"]
        self.label = entry["label"]
        self.key = tuple(entry["pool_key"])
        self.pool_id = bytes.fromhex(entry["pool_id"].removeprefix("0x"))
        self.spacing = int(entry["spacing"])
        self.half = int(entry["half"])
        self.liquidity = int(entry["liquidity"])
        self.horizon = int(entry["horizon"])
        self.log = log
        self.operator = chain.contract("PositionLP", entry["operator"])
        self.adapter = chain.contract("PositionAdapter", addresses["positions"])
        self.lens = chain.contract("RefereeLens", addresses["lens"])
        self.hook = chain.contract("RefereeHook", addresses["hook"])
        self.manager = chain.contract("PoolManager", addresses["manager"])

    def _seat(self) -> tuple[int, tuple] | None:
        for i in (1, 2):
            seat = self.chain.call(self.lens.functions.seat(self.pool_id, i), block="latest")
            if seat[0].lower() == self.owner.lower():
                return i, seat
        return None

    def step(self, view: View) -> None:
        if self.sender.busy(f"{self.label}:"):
            return
        found = self._seat()
        if found is None:
            return
        i, seat = found
        race = self.chain.call(self.lens.functions.race(self.pool_id, i), block="latest")
        start, end, flags = int(race[0]), int(race[1]), int(race[3])
        if flags & 1:
            if view.next_ts >= end:
                self._send(f"{self.label}:settle:{start}", self.hook.functions.settle(self.owner), "settle", view)
            return
        _, refs = self.chain.call(self.adapter.functions.positions(self.owner), block="latest")
        held = [(int(r[0]), int(r[1])) for r in refs]
        watched = [(int(seat[6][0]), int(seat[6][1]))]
        if held and held != watched:
            self._send(f"{self.label}:sync:{view.block}", self.hook.functions.sync(self.owner), "sync", view)
            return
        if start and view.next_ts < end + (MOVE_EVERY_RACES - 1) * self.horizon:
            return
        first, _ = self.chain.call(self.adapter.functions.book(self.owner), block="latest")
        if first == 0:
            return
        _, tick = self.chain.slot0(self.manager, self.pool_id)
        centre = (tick // self.spacing) * self.spacing
        lo, hi = centre - self.half, centre + self.half
        if (lo, hi) == watched[0]:
            return
        fn = self.operator.functions.move(self.key, int(first), lo, hi, self.liquidity)
        if self._send(f"{self.label}:move:{view.block}", fn, "book", view):
            self.log("book-move", owner=self.owner, lower=lo, upper=hi)

    def _send(self, intent: str, fn, kind: str, view: View) -> bool:
        try:
            self.chain.call(fn, sender=self.owner)
        except NamedRevert as revert:
            self.log("revert", book=self.owner, action=kind, name=revert.name, then="skip")
            return False
        self.sender.submit(intent, fn, GAS[kind], sent_block=view.block)
        self.log(kind, book=self.owner)
        return True
