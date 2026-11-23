from __future__ import annotations

import json
import os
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

    def add(self, row: dict) -> None:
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
    ):
        self.chain = chain
        self.key = key
        self.journal_path = journal_path
        self.recorder = recorder
        self.on_resolved = on_resolved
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
                    "inflight": [vars(i) for i in self.inflight.values()],
                    "counts": self.counts,
                }
            )
        )
        os.replace(tmp, self.journal_path)

    def _next_nonce(self) -> int:
        chain_nonce = self.chain.w3.eth.get_transaction_count(self.key.address, "pending")
        self.nonce = chain_nonce if self.nonce is None else max(chain_nonce, self.nonce)
        return self.nonce

    def busy(self, prefix: str = "") -> bool:
        return any(i.startswith(prefix) for i in self.inflight)

    def has_intent(self, intent: str) -> bool:
        return intent in self.inflight

    def count(self, intent_kind: str) -> int:
        return self.counts.get(intent_kind, 0)

    def submit(self, intent: str, fn, gas: int, value: int = 0, sent_block: int = 0) -> str:
        if intent in self.inflight:
            return self.inflight[intent].tx_hash
        nonce = self._next_nonce()
        tx = fn.build_transaction(
            {
                "from": self.key.address,
                "nonce": nonce,
                "gas": gas,
                "gasPrice": self.chain.w3.eth.gas_price,
                "value": value,
                "chainId": self.chain.w3.eth.chain_id,
            }
        )
        signed = self.chain.w3.eth.account.sign_transaction(tx, self.key.private_key)
        tx_hash = "0x" + bytes(signed.hash).hex()
        self.inflight[intent] = Inflight(intent, tx_hash, nonce, "0x" + bytes(signed.raw_transaction).hex(), sent_block)
        self.nonce = nonce + 1
        self._save()
        self.chain.w3.eth.send_raw_transaction(signed.raw_transaction)
        kind = intent.split(":")[0]
        self.counts[kind] = self.counts.get(kind, 0) + 1
        return tx_hash

    def reap(self) -> list[Resolved]:
        done: list[Resolved] = []
        for intent, record in list(self.inflight.items()):
            receipt = self.chain.receipt(record.tx_hash)
            if receipt is None:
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

