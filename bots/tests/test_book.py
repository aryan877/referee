from __future__ import annotations

import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from referee_bots.book import BookLP
from referee_bots.chain import NamedRevert
from referee_bots.keeper import View

OWNER = "0x" + "4e" * 20
POOL_ID = "0x" + "01" * 32


class Fn:
    def __init__(self, name, *args):
        self.name = name
        self.args = args


class Functions:
    def __getattr__(self, name):
        return lambda *args: Fn(name, *args)


class Contract:
    def __init__(self):
        self.functions = Functions()


class FakeChain:
    def __init__(self, seat_ticks=(-600, 600), held=((-600, 600),), race=(0, 0, 0, 0), tick=300, refuse=None):
        self.seat_ticks = seat_ticks
        self.held = held
        self.race = race
        self.tick = tick
        self.refuse = refuse
        self.calls = []

    def contract(self, name, address):
        return Contract()

    def slot0(self, manager, pool_id):
        return 0, self.tick

    def call(self, fn, sender=None, block="pending"):
        self.calls.append(fn.name)
        if self.refuse and fn.name == self.refuse:
            raise NamedRevert("Refused")
        if fn.name == "seat":
            owner = OWNER if fn.args[1] == 1 else "0x" + "00" * 20
            return (owner, 1, 10**6, 1, 1, 1, [self.seat_ticks[0], self.seat_ticks[1], 0, 0], [1, 0], True)
        if fn.name == "race":
            start, end, _, flags = self.race
            return (start, end, 0, flags, 1, [0, 0, 0, 0], [0, 0], 0, 0, 0)
        if fn.name == "positions":
            return OWNER, [(lo, hi, b"\x00" * 32) for lo, hi in self.held]
        if fn.name == "book":
            return (7, 0) if self.held else (0, 0)
        return None


class FakeSender:
    def __init__(self):
        self.sent = []
        self.key = SimpleNamespace(address=OWNER)

    def busy(self, prefix=""):
        return any(i.startswith(prefix) for i, _ in self.sent)

    def submit(self, intent, fn, gas, value=0, sent_block=0):
        self.sent.append((intent, fn))


def book(chain, sender):
    entry = {
        "label": "book", "owner": OWNER, "pool_key": ["a", "b", 3000, 60, "h"], "pool_id": POOL_ID, "spacing": 60,
        "half": 600, "liquidity": 10**17, "horizon": 86400, "operator": "0x" + "33" * 20,
    }
    addresses = {"positions": "0x" + "44" * 20, "lens": "0x" + "55" * 20, "hook": "0x" + "66" * 20, "manager": "0x" + "77" * 20}
    return BookLP(chain, sender, entry, addresses, lambda *a, **k: None)


VIEW = View(block=500, ts=1_000_000, next_ts=1_000_300)


class BookTests(unittest.TestCase):
    def test_a_changed_book_is_synced_and_not_moved(self):
        chain, sender = FakeChain(held=((0, 1200),)), FakeSender()
        book(chain, sender).step(VIEW)
        self.assertEqual([f.name for _, f in sender.sent], ["sync"])

    def test_a_running_race_is_left_alone_until_its_end_then_settled(self):
        chain, sender = FakeChain(race=(900_000, 1_100_000, 0, 1)), FakeSender()
        book(chain, sender).step(VIEW)
        self.assertEqual(sender.sent, [])
        chain.race = (900_000, 1_000_200, 0, 1)
        book(chain, sender).step(VIEW)
        self.assertEqual([f.name for _, f in sender.sent], ["settle"])

    def test_it_recentres_one_race_length_after_its_last_race(self):
        chain, sender = FakeChain(race=(860_000, 950_000, 0, 16), tick=3000), FakeSender()
        book(chain, sender).step(VIEW)
        self.assertEqual(sender.sent, [], "waits a race length after the last race")
        chain.race = (700_000, 800_000, 0, 16)
        book(chain, sender).step(VIEW)
        (intent, fn), = sender.sent
        self.assertEqual(fn.name, "move")
        self.assertEqual(fn.args[2:4], (2400, 3600), "centred on the price, its width kept")

    def test_a_refused_sync_is_skipped_not_sent(self):
        chain, sender = FakeChain(held=((0, 1200),), refuse="sync"), FakeSender()
        book(chain, sender).step(VIEW)
        self.assertEqual(sender.sent, [])


if __name__ == "__main__":
    unittest.main()
