from __future__ import annotations

import json
import sys
import time
from pathlib import Path
from typing import Callable

from .chain import Chain
from .keeper import View


class Logger:
    def __init__(self, path: Path | None = None, echo: bool = True):
        self.path = path
        self.echo = echo
        if path is not None:
            path.parent.mkdir(parents=True, exist_ok=True)

    def __call__(self, event: str, **fields) -> None:
        line = {"t": round(time.time(), 2), "event": event, **fields}
        text = json.dumps(line, default=str)
        if self.path is not None:
            with self.path.open("a") as f:
                f.write(text + "\n")
        if self.echo:
            print(text, file=sys.stdout, flush=True)


class Conductor:
    def __init__(
        self,
        chain: Chain,
        senders: list,
        roles: list,
        warp: int,
        wait_step: int,
        pace: float,
        log: Callable[..., None],
        wake_times: Callable[[int], list[int]] | None = None,
        waiting: Callable[[int], bool] | None = None,
        draw_pin=None,
    ):
        self.chain = chain
        self.senders = senders
        self.roles = roles
        self.warp = warp
        self.wait_step = wait_step
        self.pace = pace
        self.log = log
        self.wake_times = wake_times
        self.waiting = waiting
        self.draw_pin = draw_pin
        self.blocks_run = 0

    def _next_ts(self, block: int, ts: int) -> int:
        if self.waiting is not None and self.waiting(block):
            return ts + self.wait_step
        wakes = [w for w in (self.wake_times(block) if self.wake_times else []) if w > ts]
        step = min([self.warp] + [w - ts for w in wakes])
        return ts + max(1, step)

    def tick(self) -> View:
        for sender in self.senders:
            sender.reap()
        block, ts = self.chain.latest_block()
        next_ts = self._next_ts(block, ts)
        view = View(block, ts, next_ts)
        due = self.draw_pin.commits_due(block) if self.draw_pin is not None else []
        if due:
            self.draw_pin.mine(next_ts, due)
        else:
            self.chain.rpc("anvil_setNextBlockTimestamp", [next_ts])
            for role in self.roles:
                role.step(view)
            self.chain.mine()
        self.blocks_run += 1
        return view

    def run(
        self,
        blocks: int | None = None,
        stop_flag: Path | None = None,
        stop_when: Callable[[View], bool] | None = None,
    ) -> None:
        while blocks is None or self.blocks_run < blocks:
            if stop_flag is not None and stop_flag.exists():
                self.log("stopping", reason="stop flag")
                break
            view = self.tick()
            if stop_when is not None and stop_when(view):
                self.log("stopping", reason="tape finished")
                break
            if self.pace:
                time.sleep(self.pace)
        for sender in self.senders:
            sender.reap()
