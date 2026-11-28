from __future__ import annotations

import json
import os
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

from web3 import Web3

from .chain import Chain, Key, decode_exception


@dataclass
class Resolved:
    intent: str
    tx_hash: str
    status: int
    block: int
    gas_used: int
    revert_name: str = ""


@dataclass
class Inflight:
    intent: str
    tx_hash: str
    nonce: int
    raw: str
    sent_block: int


class Recorder:
    def __init__(self, path: Path | None):
        self.path = path
        self.rows: list[dict] = []
        if path is not None:
            path.parent.mkdir(parents=True, exist_ok=True)
            if path.exists():
                with path.open() as f:
                    self.rows = [json.loads(line) for line in f if line.strip()]
        self.hashes = {row["hash"] for row in self.rows}

    lock = threading.Lock()

    def add(self, row: dict) -> None:
        with self.lock:
            if row["hash"] in self.hashes:
                return
            self.hashes.add(row["hash"])
            self.rows.append(row)
            if self.path is not None:
                with self.path.open("a") as f:
                    f.write(json.dumps(row) + "\n")


class Sender:
    def __init__(
        self,
        chain: Chain,
        key: Key,
        journal_path: Path,
        recorder: Recorder | None = None,
        on_resolved: Callable[[str, Resolved], None] | None = None,
        fees: Callable[[], dict] | None = None,
        stale_blocks: int | None = None,
    ):
        self.chain = chain
        self.key = key
        self.journal_path = journal_path
        self.recorder = recorder
        self.on_resolved = on_resolved
        self.fees = fees
        self.stale_blocks = stale_blocks
        self._chain_id: int | None = None
        self.lock = threading.RLock()
        self.inflight: dict[str, Inflight] = {}
        self.nonce: int | None = None
        self.counts: dict[str, int] = {}
        self._load()

    def _load(self) -> None:
        if not self.journal_path.exists():
            return
        data = json.loads(self.journal_path.read_text())
        self.inflight = {i["intent"]: Inflight(**i) for i in data.get("inflight", [])}
        self.counts = data.get("counts", {})
        for record in list(self.inflight.values()):
            if self.chain.receipt(record.tx_hash) is not None:
                continue
            try:
                self.chain.w3.eth.send_raw_transaction(Web3.to_bytes(hexstr=record.raw))
            except Exception as exc:
                text = str(exc).lower()
                if "already" not in text and "nonce" not in text:
                    raise

    def _save(self) -> None:
        self.journal_path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.journal_path.with_suffix(self.journal_path.suffix + ".tmp")
        tmp.write_text(
            json.dumps(
                {
                    "inflight": [vars(i) for i in list(self.inflight.values())],
                    "counts": dict(self.counts),
                }
            )
        )
        os.replace(tmp, self.journal_path)

    def _next_nonce(self) -> int:
        chain_nonce = self.chain.w3.eth.get_transaction_count(self.key.address, "pending")
        self.nonce = chain_nonce if self.nonce is None else max(chain_nonce, self.nonce)
        return self.nonce

    def busy(self, prefix: str = "") -> bool:
        return any(i.startswith(prefix) for i in list(self.inflight))

    def has_intent(self, intent: str) -> bool:
        return intent in self.inflight

    def count(self, intent_kind: str) -> int:
        return self.counts.get(intent_kind, 0)

    def submit(self, intent: str, fn, gas: int, value: int = 0, sent_block: int = 0, fee_overrides: dict | None = None) -> str:
        with self.lock:
            if intent in self.inflight:
                return self.inflight[intent].tx_hash
            nonce, signed = self.sign(fn, gas, fee_overrides, value)
            return self.send_signed(intent, nonce, signed, sent_block)

    def _known(self, tx_hash: str) -> bool:
        try:
            return self.chain.w3.eth.get_transaction(tx_hash) is not None
        except Exception:
            return False

    def _revive(self, record: Inflight, block: int) -> None:
        if self._known(record.tx_hash):
            return
        try:
            self.chain.w3.eth.send_raw_transaction(Web3.to_bytes(hexstr=record.raw))
            record.sent_block = block
        except Exception as exc:
            text = str(exc).lower()
            if "nonce" in text and "low" in text:
                del self.inflight[record.intent]
                self.nonce = None
        self._save()

    def sign(self, fn, gas: int, fee_overrides: dict | None = None, value: int = 0, nonce: int | None = None):
        """Signs `fn` at `nonce`, by default the next one, without sending it or reserving the nonce."""
        if nonce is None:
            nonce = self._next_nonce()
        if self._chain_id is None:
            self._chain_id = self.chain.w3.eth.chain_id
        params = {"from": self.key.address, "nonce": nonce, "gas": gas, "value": value, "chainId": self._chain_id}
        params.update(self.fees() if self.fees is not None else {"gasPrice": self.chain.w3.eth.gas_price})
        if fee_overrides:
            params.update(fee_overrides)
        return nonce, self.chain.w3.eth.account.sign_transaction(fn.build_transaction(params), self.key.private_key)

    def send_signed(self, intent: str, nonce: int, signed, sent_block: int = 0, via=None) -> str:
        """Sends a transaction from `sign`, journalled like any other intent; `via` is another web3 to send it through."""
        with self.lock:
            return self._send_signed(intent, nonce, signed, sent_block, via)

    def _send_signed(self, intent: str, nonce: int, signed, sent_block: int, via=None) -> str:
        tx_hash = "0x" + bytes(signed.hash).hex()
        self.inflight[intent] = Inflight(intent, tx_hash, nonce, "0x" + bytes(signed.raw_transaction).hex(), sent_block)
        self.nonce = nonce + 1
        self._save()
        try:
            (via or self.chain.w3).eth.send_raw_transaction(signed.raw_transaction)
        except Exception:
            if not self._known(tx_hash):
                del self.inflight[intent]
                self.nonce = None
                self._save()
                raise
        kind = intent.split(":")[0]
        self.counts[kind] = self.counts.get(kind, 0) + 1
        return tx_hash

    def reap(self, block: int | None = None) -> list[Resolved]:
        with self.lock:
            return self._reap(block)

    def _reap(self, block: int | None) -> list[Resolved]:
        done: list[Resolved] = []
        for intent, record in list(self.inflight.items()):
            receipt = self.chain.receipt(record.tx_hash)
            if receipt is None:
                if self.stale_blocks is not None and block is not None and block - record.sent_block > self.stale_blocks:
                    self._revive(record, block)
                continue
            resolved = Resolved(intent, record.tx_hash, int(receipt["status"]), int(receipt["blockNumber"]), int(receipt["gasUsed"]))
            if resolved.status == 0:
                resolved.revert_name = self._revert_name(record, resolved.block)
            done.append(resolved)
            del self.inflight[intent]
            if self.recorder is not None:
                self.recorder.add(
                    {
                        "block": resolved.block,
                        "role": self.key.role,
                        "intent": intent,
                        "hash": record.tx_hash,
                        "status": resolved.status,
                        "gas": resolved.gas_used,
                        "revert": resolved.revert_name,
                    }
                )
            if self.on_resolved is not None:
                self.on_resolved(self.key.role, resolved)
        if done:
            self._save()
        return done

    def _revert_name(self, record: Inflight, block: int) -> str:
        tx = self.chain.w3.eth.get_transaction(record.tx_hash)
        try:
            self.chain.w3.eth.call(
                {"from": tx["from"], "to": tx["to"], "data": tx["input"], "value": tx["value"], "gas": tx["gas"]},
                block_identifier=block - 1,
            )
        except Exception as exc:
            return decode_exception(exc, self.chain.errors).name
        return "unknown"

