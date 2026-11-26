from __future__ import annotations

import sys
import tempfile
import unittest
from dataclasses import dataclass, field
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from eth_abi import encode as abi_encode
from eth_account import Account
from web3 import Web3

from referee_bots.chain import Errors, Key, NamedRevert, decode_exception
from referee_bots.client import Commitment, Plan, PoolConfig, Race, Window
from referee_bots.flow import FlowBot, FlowPool
from referee_bots.keeper import CommitSlot, Keeper, View
from referee_bots.prices import ChainlinkExchangePrice, NoPrice, PriceGate, TapePrice, fee_ticks
from referee_bots.poker import Poker
from referee_bots.scenario import (
    DRAW_PARENT_OFFSET,
    P_DUE,
    RECKLESS_DROP,
    RECKLESS_HOLD_AFTER,
    RECKLESS_RISE,
    REST_SQRT,
    ROUNDS,
    FiredExit,
    RecklessFlow,
    RecklessStrategy,
    ScenarioStrategy,
    commit_id,
    round_of,
    sqrt_of,
    swing_tick,
)
from referee_bots.sender import Recorder, Sender
from referee_bots.strategies import Foresight, Honest, LazyAbandon, LazyEvery, Market, Stay, Wash
from referee_bots.tape import Leg, Tape, TapeClock, tick_of

SPACING = 60
FEE = 3000
Q96 = 1 << 96


def sqrt_at(tick: int) -> int:
    return int(1.0001 ** (tick / 2) * Q96)


def market(tick: int = 0, lo: int = -1200, hi: int = 1200, liquidity: int = 10**18, ts: int = 100000, spacing: int = SPACING) -> Market:
    return Market(block=100, chain_ts=ts, tick=tick, spacing=spacing, horizon=86400, max_width=2400, pos_lower=lo, pos_upper=hi, pos_liquidity=liquidity)


class FakeFn:
    def __init__(self, name):
        self.name = name

    def build_transaction(self, params):
        return {"to": Web3.to_checksum_address("0x" + "ab" * 20), "data": b"\x00", **params}


@dataclass
class FakeClient:
    cfg: PoolConfig = PoolConfig("v", "0x" + "11" * 20, b"\x01" * 32, ("a", "b", 3000, 60, "h"), FEE, SPACING, 86400, 1800, 2400, "honest")
    curator: str = "0x" + "22" * 20
    commitment_value: Commitment = Commitment(0, 0, 0, 0, 0, False)
    window_value: Window = Window(False, False, 0, 0)
    plan_value: Plan = Plan(0, 0, 0, False, False, 0, 0, 0)
    race_value: Race = Race(0, 0, 0, 0, 0)
    armed: bool = False
    tick: int = 0
    position_value: tuple = (-1200, 1200, 10**18)
    sim_error: NamedRevert | None = None
    simulated: list = field(default_factory=list)

    def refresh(self, block):
        pass

    def commitment(self):
        return self.commitment_value

    def window(self):
        return self.window_value

    def plan(self):
        return self.plan_value

    def race(self):
        return self.race_value

    def lapse_armed(self):
        return self.armed

    def slot0(self, block="latest"):
        return sqrt_at(self.tick), self.tick

    def position(self, k=0):
        return self.position_value

    def simulate(self, fn, sender):
        self.simulated.append(fn.name)
        if self.sim_error:
            raise self.sim_error

    def commit_fn(self, lo, hi, full):
        return FakeFn(f"commit:{lo}:{hi}")

    def execute_fn(self):
        return FakeFn("execute")

    refused_value: bool = False

    def refused(self):
        return self.refused_value

    def redraw_fn(self):
        return FakeFn("redraw")

    def refusal_reason(self, plan):
        return "guards refused"

    def commit_tick(self):
        return 0

    def block_timestamp(self, block):
        return 90000


class FakeSender:
    def __init__(self):
        self.sent = []
        self.inflight = set()

    def busy(self, prefix=""):
        return any(i.startswith(prefix) for i in self.inflight)

    def submit(self, intent, fn, gas, value=0, sent_block=0):
        self.sent.append((intent, fn.name, gas))
        self.inflight.add(intent)
        return "0xhash"


class FixedPrice:
    name = "fixed"

    def __init__(self, tick):
        self.tick = tick

    def outside_tick(self, chain_ts):
        if isinstance(self.tick, Exception):
            raise self.tick
        return self.tick


def logger():
    records = []
    def log(event, **fields):
        records.append((event, fields))
    log.records = records
    return log


VIEW = View(block=500, ts=1_000_000, next_ts=1_000_300)


class StrategyTests(unittest.TestCase):
    def test_honest_waits_until_near_edge(self):
        strategy = Honest()
        self.assertIsNone(strategy.decide(market(tick=0), 0))

    def test_honest_recentres_at_edge(self):
        move = Honest().decide(market(tick=1000), 0)
        self.assertEqual((move.lower, move.upper), (-1200, 1200))

    def test_honest_recentres_when_out_of_range(self):
        move = Honest().decide(market(tick=5000), 0)
        self.assertEqual((move.lower, move.upper), (-1200, 1200))

    def test_wash_shares_honest_commits(self):
        self.assertEqual(Wash().decide(market(tick=1000), 0), Honest().decide(market(tick=1000), 0))

    def test_lazy_abandon_commits_and_never_executes(self):
        strategy = LazyAbandon()
        self.assertFalse(strategy.executes)
        self.assertIsNotNone(strategy.decide(market(), 0))

    def test_lazy_every_respects_period(self):
        strategy = LazyEvery(period=86400)
        self.assertIsNone(strategy.decide(market(ts=100), 0))
        self.assertIsNotNone(strategy.decide(market(ts=90000), 0))

    def test_foresight_covers_the_tape_and_stays_inside_max_width(self):
        legs = [Leg(1000 + 3600 * i, sqrt_at(tick)) for i, tick in enumerate([0, 150, -300, 90])]
        tape = Tape(legs)
        clock = TapeClock(tape, chain_anchor=500_000)
        strategy = Foresight(clock, lead=3600)
        m = market(tick=0, ts=clock.chain_ts(tape.start_ts))
        move = strategy.decide(m, 0)
        self.assertLessEqual(move.lower, -300 - 120)
        self.assertGreaterEqual(move.upper, 150 + 120)
        self.assertLess(move.lower, 0)
        self.assertGreater(move.upper, 0)
        self.assertLessEqual(move.upper - move.lower, m.max_width)

    def test_foresight_caps_a_very_wide_path(self):
        legs = [Leg(1000 + 3600 * i, sqrt_at(tick)) for i, tick in enumerate([0, 5000, -5000])]
        tape = Tape(legs)
        clock = TapeClock(tape, chain_anchor=500_000)
        move = Foresight(clock, lead=3600).decide(market(tick=0, ts=clock.chain_ts(tape.start_ts)), 0)
        self.assertLessEqual(move.upper - move.lower, 2400)

    def test_stay_moves_by_one_spacing(self):
        strategy = Stay()
        first = strategy.decide(market(tick=0, lo=-1200, hi=1200), 0)
        second = strategy.decide(market(tick=0, lo=-1200, hi=1200), 0)
        self.assertEqual({first.lower, second.lower}, {-1140, -1260})
        self.assertEqual({first.upper, second.upper}, {1260, 1140})


class GateTests(unittest.TestCase):
    def test_agreement_passes(self):
        gate = PriceGate(FixedPrice(0))
        self.assertTrue(gate.check(10, 1, FEE).ok)

    def test_disagreement_skips_with_reason(self):
        gate = PriceGate(FixedPrice(0))
        result = gate.check(100, 1, FEE)
        self.assertFalse(result.ok)
        self.assertIn("ticks from outside", result.reason)
        self.assertEqual(result.difference, 100)

    def test_limit_scales_with_fee(self):
        self.assertEqual(fee_ticks(3000), 30)
        self.assertEqual(fee_ticks(500), 5)
        self.assertEqual(fee_ticks(10_000), 100)

    def test_no_outside_price_is_a_skip(self):
        result = PriceGate(FixedPrice(NoPrice("offline"))).check(0, 1, FEE)
        self.assertFalse(result.ok)
        self.assertIn("no outside price", result.reason)

    def test_tape_price_follows_the_clock(self):
        tape = Tape([Leg(1000, sqrt_at(0)), Leg(2000, sqrt_at(500))])
        clock = TapeClock(tape, chain_anchor=50_000)
        price = TapePrice(clock)
        self.assertEqual(price.outside_tick(50_000), tick_of(sqrt_at(0)))
        self.assertAlmostEqual(price.outside_tick(51_500), 500, delta=1)

    def test_chainlink_exchange_rejects_stale_and_disagreeing_prices(self):
        class FakeCall:
            def __init__(self, value):
                self.value = value

            def call(self):
                return self.value

        def fake_w3(url):
            return SimpleNamespace(
                eth=SimpleNamespace(
                    contract=lambda address, abi: SimpleNamespace(
                        functions=SimpleNamespace(latestRoundData=lambda: FakeCall(fake_w3.round))
                    )
                )
            )

        fake_w3.round = (1, 200_000_000_000, 0, 1000, 1)
        source = ChainlinkExchangePrice(
            "http://x", "0x" + "11" * 20, 8, 18, 6, exchange_fetch=lambda pair: 2000.0, web3_factory=fake_w3
        )
        tick = source.outside_tick(1500)
        self.assertLess(tick, 0)
        with self.assertRaises(NoPrice):
            source.outside_tick(100000)
        source2 = ChainlinkExchangePrice(
            "http://x", "0x" + "11" * 20, 8, 18, 6, exchange_fetch=lambda pair: 3000.0, web3_factory=fake_w3
        )
        with self.assertRaises(NoPrice):
            source2.outside_tick(1500)


class KeeperTests(unittest.TestCase):
    def make(self, client=None, strategy=None, outside=0):
        client = client or FakeClient()
        sender = FakeSender()
        log = logger()
        keeper = Keeper("v", client, strategy or Honest(), PriceGate(FixedPrice(outside)), sender, log)
        return keeper, client, sender, log

    def test_commits_when_strategy_asks_and_gate_agrees(self):
        keeper, client, sender, _ = self.make(client=FakeClient(tick=1000, position_value=(-1200, 1200, 10**18)), outside=1000)
        keeper.step(VIEW)
        self.assertEqual(sender.sent[0][0], "v:commit:1")
        self.assertEqual(sender.sent[0][1], "commit:-1200:1200")

    def test_gate_disagreement_skips_commit_and_logs_reason(self):
        keeper, client, sender, log = self.make(client=FakeClient(tick=1000), outside=0)
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])
        self.assertEqual(keeper.stats.gate_skips, 1)
        self.assertEqual(log.records[0][0], "gate-skip")
        self.assertIn("ticks from outside", log.records[0][1]["reason"])

    def test_named_commit_revert_is_logged_not_sent(self):
        for name, then in [("AnchorFar", "retry next block"), ("AnchorYoung", "wait"), ("RaceOpen", "skip")]:
            keeper, client, sender, log = self.make(client=FakeClient(tick=1000, sim_error=NamedRevert(name)), outside=1000)
            keeper.step(VIEW)
            self.assertEqual(sender.sent, [])
            self.assertEqual(log.records[0][1]["name"], name)
            self.assertEqual(log.records[0][1]["then"], then)
            self.assertEqual(keeper.stats.named[name], 1)

    def test_no_commit_while_race_open_and_wakes_at_race_end(self):
        client = FakeClient(tick=1000, race_value=Race(1, 2000000, 0, 1, 0))
        keeper, client, sender, _ = self.make(client=client, outside=1000)
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])
        self.assertEqual(keeper._wake_ts, 2000000)

    def test_no_commit_while_lapse_armed(self):
        keeper, client, sender, _ = self.make(client=FakeClient(tick=1000, armed=True), outside=1000)
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])

    def test_inflight_tx_blocks_a_second_send(self):
        keeper, client, sender, _ = self.make(client=FakeClient(tick=1000), outside=1000)
        keeper.step(VIEW)
        keeper.step(View(block=501, ts=1_000_300, next_ts=1_000_600))
        self.assertEqual(len(sender.sent), 1)

    def pending(self, **kw):
        base = dict(commitment_value=Commitment(100, 7, -1200, 1200, 1, False), tick=0)
        base.update(kw)
        return FakeClient(**base)

    def test_executes_in_open_window(self):
        client = self.pending(
            window_value=Window(True, True, 90, 331), plan_value=Plan(90, sqrt_at(0), 1, True, False, 0, -1200, 1200)
        )
        keeper, client, sender, log = self.make(client=client)
        keeper.step(VIEW)
        self.assertEqual(sender.sent[0][:2], ("v:execute:7", "execute"))
        self.assertEqual(log.records[0][0], "execute")

    def test_waits_while_window_shut(self):
        keeper, client, sender, _ = self.make(client=self.pending(window_value=Window(True, False, 0, 331)))
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])

    def test_retries_a_refused_block_and_logs_reason(self):
        client = self.pending(
            window_value=Window(True, True, 90, 331), plan_value=Plan(90, sqrt_at(0), 1, False, False, 0, -1200, 1200)
        )
        keeper, client, sender, log = self.make(client=client)
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])
        self.assertEqual(keeper.stats.refused, 1)
        self.assertEqual(log.records[0][0], "refused")

    def test_gate_blocks_an_execute(self):
        client = self.pending(
            tick=1000,
            window_value=Window(True, True, 90, 331),
            plan_value=Plan(90, sqrt_at(1000), 1, True, False, 1000, -200, 2200),
        )
        keeper, client, sender, log = self.make(client=client, outside=0)
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])
        self.assertEqual(log.records[0][0], "gate-skip")

    def test_named_execute_revert_retries(self):
        client = self.pending(
            window_value=Window(True, True, 90, 331),
            plan_value=Plan(90, sqrt_at(0), 1, True, False, 0, -1200, 1200),
            sim_error=NamedRevert("Refused"),
        )
        keeper, client, sender, log = self.make(client=client)
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])
        self.assertEqual(log.records[0][1]["then"], "retry next block")

    def test_redraws_a_window_the_price_refused(self):
        client = self.pending(window_value=Window(True, False, 90, 700), refused_value=True)
        keeper, client, sender, log = self.make(client=client)
        keeper.step(VIEW)
        self.assertEqual(sender.sent[0][:2], ("v:redraw:7", "redraw"))
        self.assertEqual(keeper.stats.redraws, 1)
        self.assertEqual(log.records[0][0], "redraw")

    def test_lets_a_window_the_price_did_not_refuse_lapse(self):
        keeper, client, sender, _ = self.make(client=self.pending(window_value=Window(True, False, 90, 700)))
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])

    def test_no_redraw_at_or_past_the_lapse_block(self):
        client = self.pending(window_value=Window(True, False, 90, 501), refused_value=True)
        keeper, client, sender, _ = self.make(client=client)
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])

    def test_a_named_redraw_revert_skips(self):
        client = self.pending(window_value=Window(True, False, 90, 700), refused_value=True, sim_error=NamedRevert("NotRefused"))
        keeper, client, sender, log = self.make(client=client)
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])
        self.assertEqual(log.records[0][1]["then"], "skip")

    def test_redraws_from_the_windows_last_block(self):
        client = self.pending(window_value=Window(True, True, 470, 700), refused_value=True)
        keeper, client, sender, _ = self.make(client=client)
        keeper.step(VIEW)
        self.assertEqual(sender.sent[0][:2], ("v:redraw:7", "redraw"))

    def test_executes_in_the_windows_last_block_when_not_refused(self):
        client = self.pending(
            window_value=Window(True, True, 470, 700), plan_value=Plan(470, sqrt_at(0), 1, True, False, 0, -1200, 1200)
        )
        keeper, client, sender, _ = self.make(client=client)
        keeper.step(VIEW)
        self.assertEqual(sender.sent[0][:2], ("v:execute:7", "execute"))

    def test_lazy_never_redraws(self):
        client = self.pending(window_value=Window(True, False, 90, 700), refused_value=True)
        keeper, client, sender, _ = self.make(client=client, strategy=LazyAbandon())
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])

    def test_lazy_never_executes(self):
        client = self.pending(window_value=Window(True, True, 90, 331), plan_value=Plan(90, 0, 0, True, False, 0, 0, 0))
        keeper, client, sender, _ = self.make(client=client, strategy=LazyAbandon())
        keeper.step(VIEW)
        self.assertEqual(sender.sent, [])


class FakeW3:
    def __init__(self):
        self.count = 0
        self.broadcast = []
        self.eth = SimpleNamespace(
            get_transaction_count=lambda addr, tag: self.count,
            gas_price=1,
            chain_id=31337,
            account=Account,
            send_raw_transaction=self._send,
            get_transaction=lambda h: {"from": "0x", "to": "0x", "input": "0x", "value": 0, "gas": 1},
        )

    def _send(self, raw):
        self.broadcast.append(bytes(raw))
        self.count += 1
        return Web3.keccak(bytes(raw))


class FakeChain:
    def __init__(self):
        self.w3 = FakeW3()
        self.receipts = {}
        self.errors = Errors([])

    def receipt(self, tx_hash):
        return self.receipts.get(tx_hash)


class SenderTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.chain = FakeChain()
        self.key = Key("curator", "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d")

    def tearDown(self):
        self.tmp.cleanup()

    def sender(self):
        return Sender(self.chain, self.key, self.dir / "journal.json", Recorder(self.dir / "tx.jsonl"))

    def test_second_submit_of_same_intent_does_not_send_again(self):
        sender = self.sender()
        first = sender.submit("v:commit:1", FakeFn("commit"), 100000)
        second = sender.submit("v:commit:1", FakeFn("commit"), 100000)
        self.assertEqual(first, second)
        self.assertEqual(len(self.chain.w3.broadcast), 1)

    def test_nonces_increment(self):
        sender = self.sender()
        sender.submit("a:commit:1", FakeFn("commit"), 100000)
        sender.submit("b:commit:1", FakeFn("commit"), 100000)
        self.assertEqual(sender.inflight["a:commit:1"].nonce, 0)
        self.assertEqual(sender.inflight["b:commit:1"].nonce, 1)

    def test_restart_rebroadcasts_journaled_raw_tx_once_and_keeps_intent(self):
        sender = self.sender()
        tx_hash = sender.submit("v:execute:3", FakeFn("execute"), 100000)
        self.assertEqual(len(self.chain.w3.broadcast), 1)
        restarted = self.sender()
        self.assertEqual(len(self.chain.w3.broadcast), 2)
        self.assertEqual(self.chain.w3.broadcast[0], self.chain.w3.broadcast[1])
        self.assertTrue(restarted.has_intent("v:execute:3"))
        self.assertEqual(restarted.submit("v:execute:3", FakeFn("execute"), 100000), tx_hash)
        self.assertEqual(len(self.chain.w3.broadcast), 2)

    def test_restart_after_mined_receipt_does_not_rebroadcast(self):
        sender = self.sender()
        tx_hash = sender.submit("v:commit:9", FakeFn("commit"), 100000)
        self.chain.receipts[tx_hash] = {"status": 1, "blockNumber": 10, "gasUsed": 50000}
        self.sender()
        self.assertEqual(len(self.chain.w3.broadcast), 1)

    def test_reap_clears_intent_and_records_status(self):
        sender = self.sender()
        tx_hash = sender.submit("v:commit:2", FakeFn("commit"), 100000)
        self.assertEqual(sender.reap(), [])
        self.chain.receipts[tx_hash] = {"status": 1, "blockNumber": 11, "gasUsed": 60000}
        done = sender.reap()
        self.assertEqual(done[0].intent, "v:commit:2")
        self.assertFalse(sender.busy())
        self.assertEqual(sender.recorder.rows[0]["status"], 1)


class RecorderTests(unittest.TestCase):
    def test_a_row_seen_twice_is_recorded_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            recorder = Recorder(Path(tmp) / "tx.jsonl")
            row = {"hash": "0x1", "intent": "a"}
            recorder.add(row)
            recorder.add(row)
            self.assertEqual(len(recorder.rows), 1)
            restarted = Recorder(Path(tmp) / "tx.jsonl")
            restarted.add(row)
            self.assertEqual(len(restarted.rows), 1)


class FlowRestartTests(unittest.TestCase):
    def test_leg_index_is_saved_before_any_swap_goes_out(self):
        seen = []

        class RecordingSender:
            counts = {}

            def count(self, kind):
                return self.counts.get(kind, 0)

            def submit(self, intent, fn, gas, sent_block=0):
                seen.append((intent, dict(self.counts)))

        sender = RecordingSender()
        router = SimpleNamespace(functions=SimpleNamespace(swap=lambda *a: FakeFn("swap")))
        clock = SimpleNamespace(tape=SimpleNamespace(legs=[]))
        bot = FlowBot(None, sender, None, router, [FlowPool("a", (), b"")], clock, lambda *a, **k: None)
        bot._send_leg(View(1, 0, 1), Leg(0, 2**96 + 5))
        self.assertEqual(seen[0][1]["flowleg"], 1)


class ScenarioTests(unittest.TestCase):
    def test_rounds_follow_the_card_count_then_stop(self):
        self.assertEqual(round_of(0).name, "no call")
        self.assertEqual(round_of(1).name, "win")
        self.assertEqual(round_of(2).name, "loss")
        self.assertIsNone(round_of(3))

    def test_commits_only_after_the_position_is_seasoned(self):
        client = SimpleNamespace(card_count=lambda: 0, held_since=lambda: 1000)
        strategy = ScenarioStrategy(client)
        self.assertIsNone(strategy.decide(market(ts=1000 + 86400), 0))
        move = strategy.decide(market(ts=1000 + 86400 + 900), 0)
        self.assertEqual((move.lower, move.upper), (ROUNDS[0].lower, ROUNDS[0].upper))

    def test_a_launch_holding_never_raced_commits_without_waiting(self):
        client = SimpleNamespace(card_count=lambda: 0, held_since=lambda: (1 << 40) - 1)
        move = ScenarioStrategy(client).decide(market(ts=1000), 0)
        self.assertEqual((move.lower, move.upper), (ROUNDS[0].lower, ROUNDS[0].upper))

    def test_swings_alternate_then_rest_at_the_centre_before_the_mark(self):
        horizon = 86400
        self.assertEqual(swing_tick(ROUNDS[1], 0, horizon), 180)
        slot = (horizon - 7200) // 9
        self.assertEqual(swing_tick(ROUNDS[1], slot, horizon), -180)
        self.assertEqual(swing_tick(ROUNDS[1], slot * 8, horizon), 0)
        self.assertEqual(swing_tick(ROUNDS[1], horizon - 1, horizon), 0)

    def test_the_rest_price_is_off_the_tick_boundary(self):
        self.assertEqual(tick_of(REST_SQRT), 0)
        self.assertNotEqual(REST_SQRT, Q96)

    def test_commit_id_matches_the_contracts_encoding(self):
        vault = "0x" + "11" * 20
        expected = Web3.keccak(abi_encode(["address", "uint256", "uint256"], [Web3.to_checksum_address(vault), 3, 77]))
        self.assertEqual(commit_id(vault, 3, 77), bytes(expected))
        self.assertEqual(P_DUE, ((1 << 256) - 1) // 24)
        self.assertEqual(DRAW_PARENT_OFFSET, 9)


class FakeRouter:
    def __init__(self):
        self.functions = SimpleNamespace(swap=lambda key, params, settings, data: FakeFn(f"swap:{params[2]}"))


class CountingSender(FakeSender):
    def __init__(self, address: str = "0x" + "33" * 20):
        super().__init__()
        self.counts = {}
        self.key = SimpleNamespace(address=address)


class RecklessTests(unittest.TestCase):
    def test_concentrates_the_whole_vault_at_the_price_until_fired(self):
        state = {"fired": False}
        client = SimpleNamespace(card_count=lambda: 2, fired=lambda: state["fired"])
        strategy = RecklessStrategy(client)
        move = strategy.decide(market(), 0)
        self.assertEqual((move.lower, move.upper), (-SPACING, SPACING))
        state["fired"] = True
        self.assertIsNone(strategy.decide(market(), 0))

    def _flow(self, race, cards, tick=0):
        client = FakeClient()
        client.race_value = race
        client.tick = tick
        client.card_count = lambda: cards
        sender = CountingSender()
        flow = RecklessFlow(sender, FakeRouter(), client, FlowPool("reckless", ("k",), b"\x01" * 32), logger())
        return flow, sender

    def test_the_market_falls_an_hour_after_the_move_and_holds(self):
        race = Race(1000, 1000 + 86400, 1000 + 86400 - 1800, 1, 0)
        flow, sender = self._flow(race, cards=1, tick=2 * RECKLESS_RISE)
        flow.step(View(10, 1000 + RECKLESS_HOLD_AFTER - 60, 1000 + RECKLESS_HOLD_AFTER - 30))
        self.assertEqual(sender.sent, [], "nothing in the first hour")
        flow.step(View(11, 1000 + RECKLESS_HOLD_AFTER, 1000 + RECKLESS_HOLD_AFTER + 12))
        self.assertEqual(sender.sent[0][1], f"swap:{sqrt_of(2 * RECKLESS_RISE - RECKLESS_DROP)}")

    def test_between_races_the_price_rests_one_rise_higher_each_race(self):
        flow, sender = self._flow(Race(0, 0, 0, 0, 0), cards=2, tick=-1000)
        flow.step(View(20, 5000, 5012))
        self.assertEqual(sender.sent[0][1], f"swap:{sqrt_of(3 * RECKLESS_RISE) + 1}")
        self.assertLess(RECKLESS_RISE - SPACING, 480, "inside one step of the last range, so the move is not a bid")

    def test_anyone_fires_a_fired_vault_once_and_the_depositor_then_exits(self):
        state = {"fired": True, "parked": False}
        client = FakeClient()
        client.fired = lambda: state["fired"]
        client.parked = lambda: state["parked"]
        client.fire_fn = lambda: FakeFn("fire")
        client.withdraw_fn = lambda shares: FakeFn(f"withdraw:{shares}")
        client.shares_of = lambda owner: 7
        poker_sender = CountingSender()
        poker = Poker({"reckless": client}, poker_sender, "0x" + "44" * 20, logger())
        poker.step(View(30, 9000, 9012))
        self.assertEqual([s[1] for s in poker_sender.sent], ["fire"])
        exits = FiredExit(CountingSender(), [client], logger())
        exits.step(View(30, 9000, 9012))
        self.assertEqual(exits.sender.sent, [], "no exit before the vault is parked")
        state["parked"] = True
        poker_sender.inflight.clear()
        poker.step(View(31, 9012, 9024))
        self.assertEqual(len(poker_sender.sent), 1, "a parked vault is not fired again")
        exits.step(View(31, 9012, 9024))
        exits.step(View(32, 9024, 9036))
        self.assertEqual([s[1] for s in exits.sender.sent], ["withdraw:7"], "the depositor exits once")


class CommitSlotTests(unittest.TestCase):
    def test_one_commit_per_block(self):
        slot = CommitSlot()
        self.assertTrue(slot.take(10))
        self.assertFalse(slot.take(10))
        self.assertTrue(slot.take(11))


class RevertNamingTests(unittest.TestCase):
    def test_custom_error_by_selector(self):
        errors = Errors([])
        errors.by_selector[Web3.keccak(text="AnchorFar()")[:4].hex()] = "AnchorFar"
        selector = "0x" + errors_selector("AnchorFar()")
        exc = decode_exception(ValueError(f"execution reverted, data: {selector}"), errors)
        self.assertEqual(exc.name, "AnchorFar")

    def test_error_string_decodes(self):
        errors = Errors([])
        data = "0x08c379a0" + abi_encode(["string"], ["boom"]).hex()
        self.assertEqual(errors.name_of(data), "Error(boom)")

    def test_unknown_selector_is_reported(self):
        self.assertEqual(Errors([]).name_of("0xdeadbeef"), "Unknown(deadbeef)")


def errors_selector(sig: str) -> str:
    return Web3.keccak(text=sig)[:4].hex()


class TapeTests(unittest.TestCase):
    def test_tick_of(self):
        self.assertEqual(tick_of(Q96), 0)
        self.assertAlmostEqual(tick_of(sqrt_at(-5000)), -5000, delta=1)

    def test_extremes_window(self):
        tape = Tape([Leg(1000, sqrt_at(0)), Leg(2000, sqrt_at(120)), Leg(9000, sqrt_at(-60))])
        low, high = tape.extremes(1000, 2000)
        self.assertEqual(low, 0)
        self.assertAlmostEqual(high, 120, delta=1)

    def test_load_rebases_to_start_at_tick_zero(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "t.bin"
            with open(path, "wb") as f:
                f.write((2).to_bytes(8, "big"))
                for ts, sq in [(1_000, sqrt_at(-200_000)), (2_000, sqrt_at(-199_900))]:
                    f.write(ts.to_bytes(12, "big"))
                    f.write(sq.to_bytes(20, "big"))
            tape = Tape.load(path)
            self.assertEqual(tape.legs[0].sqrt_price, Q96)
            self.assertAlmostEqual(tick_of(tape.legs[1].sqrt_price), 100, delta=1)


if __name__ == "__main__":
    unittest.main()
