from __future__ import annotations

from typing import Callable

from .chain import GAS, NamedRevert
from .client import VaultClient
from .keeper import View
from .sender import Sender

Log = Callable[..., None]


class Poker:
    def __init__(self, clients: dict[str, VaultClient], sender: Sender, address: str, log: Log, sync_every: int | None = 40):
        self.clients = clients
        self.sender = sender
        self.address = address
        self.log = log
        self.sync_every = sync_every
        self._wake_ts: dict[str, int] = {}

    def step(self, view: View) -> None:
        for label, client in self.clients.items():
            client.refresh(view.block)
            self._poke(label, client, view)

    def _poke(self, label: str, client: VaultClient, view: View) -> None:
        if view.next_ts < self._wake_ts.get(label, 0) or self.sender.busy(f"{label}:"):
            return
        if client.fired():
            if not client.parked():
                self._send(label, f"{label}:fire", client.fire_fn(), "fire", view, client)
            return
        commitment = client.commitment()
        if commitment.state == 1:
            window = client.window()
            if view.next_block >= window.lapse_block > 0:
                self._send(label, f"{label}:lapse:{commitment.nonce}", client.lapse_fn(), "lapse", view, client)
            return
        race = client.race()
        if race.open and view.next_ts < race.end:
            self._wake_ts[label] = race.end
            return
        if race.open:
            self._send(label, f"{label}:settle:{race.start}", client.settle_fn(), "settle", view, client)
            self._send(label, f"{label}:accrue:{race.start}", client.accrue_fn(), "accrue", view, client)
        elif self.sync_every and view.block % self.sync_every == 0:
            self._send(label, f"{label}:sync:{view.block}", client.sync_fn(), "sync", view, client)

    def _send(self, label: str, intent: str, fn, kind: str, view: View, client: VaultClient) -> None:
        try:
            client.simulate(fn, self.address)
        except NamedRevert as revert:
            self.log("revert", vault=label, action=kind, name=revert.name, then="skip")
            return
        self.sender.submit(intent, fn, GAS[kind], sent_block=view.block)
        self.log(kind, vault=label, by="anyone-wallet")
