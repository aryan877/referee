from __future__ import annotations

from dataclasses import dataclass, field
from typing import Callable

from .chain import GAS, NamedRevert
from .client import VaultClient
from .prices import PriceGate
from .sender import Sender
from .strategies import Market, Strategy

Log = Callable[..., None]

WINDOW = 30
WAIT_ERRORS = {"AnchorYoung"}
RETRY_ERRORS = {"AnchorFar", "Refused", "NotOpen"}
SKIP_ERRORS = {
    "RaceOpen", "Armed", "WindowClosed", "NoCommit", "NotCurator", "TooEarly", "MarkWindow", "BadRange", "NotRefused",
    "Fired",
}


@dataclass
class KeeperStats:
    commits: int = 0
    executes: int = 0
    refused: int = 0
    gate_skips: int = 0
    redraws: int = 0
    named: dict[str, int] = field(default_factory=dict)

    def bump_named(self, name: str) -> None:
        self.named[name] = self.named.get(name, 0) + 1


class CommitSlot:
    def __init__(self):
        self.block: int | None = None

    def take(self, block: int) -> bool:
        if self.block == block:
            return False
        self.block = block
        return True


@dataclass(frozen=True)
class View:
    block: int
    ts: int
    next_ts: int

    @property
    def next_block(self) -> int:
        return self.block + 1


class Keeper:
    def __init__(
        self,
        label: str,
        client: VaultClient,
        strategy: Strategy,
        gate: PriceGate,
        sender: Sender,
        log: Log,
        commit_slot: CommitSlot | None = None,
        hold: Callable[[str], bool] | None = None,
        max_cards: int | None = None,
    ):
        self.hold = hold
        self.max_cards = max_cards
        self.label = label
        self.client = client
        self.strategy = strategy
        self.gate = gate
        self.sender = sender
        self.log = log
        self.commit_slot = commit_slot
        self.stats = KeeperStats()
        self._last_commit_block = None
        self._last_commit_ts = 0
        self._wake_ts = 0

    def step(self, view: View) -> None:
        self.client.refresh(view.block)
        if view.ts < self._wake_ts or self.sender.busy(f"{self.label}:"):
            return
        commitment = self.client.commitment()
        if commitment.state == 1:
            self._handle_window(view, commitment)
            return
        race = self.client.race()
        if race.open:
            self._wake_ts = race.end
            return
        if self.client.lapse_armed():
            return
        self._maybe_commit(view, commitment)

    def _market(self, view: View) -> Market:
        _, tick = self.client.slot0()
        lo, hi, liquidity = self.client.position(0)
        return Market(
            block=view.block,
            chain_ts=view.ts,
            tick=tick,
            spacing=self.client.cfg.spacing,
            horizon=self.client.cfg.horizon,
            max_width=self.client.cfg.max_width,
            pos_lower=lo,
            pos_upper=hi,
            pos_liquidity=liquidity,
        )

    def _last_commit_time(self, commitment) -> int:
        if commitment.at != self._last_commit_block:
            self._last_commit_ts = self.client.block_timestamp(commitment.at)
            self._last_commit_block = commitment.at
        return self._last_commit_ts

    def _gate_ok(self, view: View, action: str) -> bool:
        _, tick = self.client.slot0()
        result = self.gate.check(tick, view.ts, self.client.cfg.fee)
        if result.ok:
            return True
        self.stats.gate_skips += 1
        self.log("gate-skip", vault=self.label, action=action, source=self.gate.source.name, reason=result.reason)
        return False

    def _maybe_commit(self, view: View, commitment) -> None:
        if self.max_cards is not None and self.client.card_count() >= self.max_cards:
            return
        market = self._market(view)
        move = self.strategy.decide(market, self._last_commit_time(commitment))
        if move is None:
            return
        if not self._gate_ok(view, "commit"):
            return
        fn = self.client.commit_fn(move.lower, move.upper, move.full)
        try:
            self.client.simulate(fn, self.client.curator)
        except NamedRevert as revert:
            self._named("commit", revert)
            return
        if self.commit_slot is not None and not self.commit_slot.take(view.block):
            return
        intent = f"{self.label}:commit:{commitment.nonce + 1}"
        self.sender.submit(intent, fn, GAS["commit"], sent_block=view.block)
        self.stats.commits += 1
        self.log(
            "commit",
            vault=self.label,
            strategy=self.strategy.name,
            lower=move.lower,
            upper=move.upper,
            full=move.full,
            tick=market.tick,
        )

    def _handle_window(self, view: View, commitment) -> None:
        if not self.strategy.executes:
            return
        window = self.client.window()
        if window.n_star and view.block >= window.n_star + WINDOW and view.next_block < window.lapse_block:
            if self.client.refused():
                self._redraw(view, commitment, window)
                return
        if not window.open:
            return
        if self.hold is not None and self.hold(self.label):
            return
        plan = self.client.plan()
        if not plan.ok:
            self.stats.refused += 1
            self.log(
                "refused",
                vault=self.label,
                block=view.next_block,
                nStar=plan.n_star,
                bid=plan.bid,
                refTick=plan.ref_tick,
                spotTick=self.client.slot0()[1],
                commitTick=self.client.commit_tick(),
                reason=self.client.refusal_reason(plan),
            )
            return
        if not self._gate_ok(view, "execute"):
            return
        fn = self.client.execute_fn()
        try:
            self.client.simulate(fn, self.client.curator)
        except NamedRevert as revert:
            self._named("execute", revert)
            return
        intent = f"{self.label}:execute:{commitment.nonce}"
        self.sender.submit(intent, fn, GAS["execute"], sent_block=view.block)
        self.stats.executes += 1
        self.log(
            "execute",
            vault=self.label,
            nStar=window.n_star,
            tickLower=plan.tick_lower,
            tickUpper=plan.tick_upper,
            bid=plan.bid,
            refTick=plan.ref_tick,
        )

    def _redraw(self, view: View, commitment, window) -> None:
        fn = self.client.redraw_fn()
        try:
            self.client.simulate(fn, self.client.curator)
        except NamedRevert as revert:
            self._named("redraw", revert)
            return
        intent = f"{self.label}:redraw:{commitment.nonce}"
        self.sender.submit(intent, fn, GAS["redraw"], sent_block=view.block)
        self.stats.redraws += 1
        self.log("redraw", vault=self.label, nStar=window.n_star, lapseBlock=window.lapse_block)

    def _named(self, action: str, revert: NamedRevert) -> None:
        self.stats.bump_named(revert.name)
        if revert.name in WAIT_ERRORS:
            detail = "wait"
        elif revert.name in RETRY_ERRORS:
            detail = "retry next block"
        elif revert.name in SKIP_ERRORS:
            detail = "skip"
        else:
            detail = "unexpected"
        self.log("revert", vault=self.label, action=action, name=revert.name, then=detail)
