from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

from .chain import Chain
from .client import F_LAPSE

WIN, LOSS, NO_CALL = 1, 2, 3
VERDICTS = {WIN: "win", LOSS: "loss", NO_CALL: "no call"}

F_THIN = 32
F_CLIPPED = 64
F_APPROX = 128
F_BLIND = 256
F_SELF = 512
F_MARK = 1024
F_UNSEASONED = 2048
F_UNPAID = 8192
F_LEFT_OUT = 1 << 19
F_HELD = 1 << 22
F_VOID = 1 << 23

GAIN_BLOCK = F_BLIND | F_SELF | F_MARK | F_UNSEASONED | F_LAPSE | F_HELD

FLAG_NAMES = {
    F_THIN: "THIN",
    F_CLIPPED: "CLIPPED",
    F_APPROX: "APPROX",
    F_BLIND: "BLIND",
    F_SELF: "SELF",
    F_MARK: "MARK",
    F_UNSEASONED: "UNSEASONED",
    F_UNPAID: "UNPAID",
    F_LAPSE: "LAPSE",
    F_HELD: "HELD",
    F_VOID: "VOID",
}


@dataclass
class CardRow:
    index: int
    start: int
    end: int
    horizon: int
    verdict: int
    flags: int
    trade: int
    cons: int
    real_value: int

    @property
    def lapse(self) -> bool:
        return bool(self.flags & F_LAPSE)

    def flag_names(self) -> list[str]:
        return [name for bit, name in FLAG_NAMES.items() if self.flags & bit]


def _cards(chain: Chain, lens, vault: str) -> list[CardRow]:
    count = int(chain.call(lens.functions.cards(vault), block="latest"))
    rows = []
    for i in range(count):
        c = chain.call(lens.functions.card(vault, i), block="latest")
        rows.append(CardRow(i, int(c[0]), int(c[1]), int(c[2]), int(c[3]), int(c[4]), int(c[10]), int(c[11]), int(c[12])))
    return rows


def _logs(chain: Chain, contract, event_name: str, from_block: int = 0) -> list[dict]:
    event = getattr(contract.events, event_name)
    return [dict(e) for e in event().get_logs(from_block=from_block, to_block="latest")]


def summarize(chain: Chain, config: dict) -> dict:
    addresses = config["addresses"]
    lens = chain.contract("RefereeLens", addresses["lens"])
    out: dict = {"vaults": {}}
    for entry in config["pools"]:
        vault = entry["vault"]
        contract = chain.contract("ScoredVault", vault)
        cards = _cards(chain, lens, vault)
        accrued = _logs(chain, contract, "PayAccrued")
        clawed = _logs(chain, contract, "PayClawedBack")
        series, mark = chain.call(lens.functions.series(vault), block="latest")
        fired = _logs(chain, contract, "CuratorFired")
        fire_block = fired[0]["blockNumber"] if fired else None
        exits = [e for e in _logs(chain, contract, "Withdrawn") if fire_block is not None and e["blockNumber"] > fire_block]
        out["vaults"][entry["label"]] = {
            "cards": [
                {
                    "index": c.index,
                    "verdict": VERDICTS.get(c.verdict, str(c.verdict)),
                    "flags": c.flag_names(),
                    "lapse": c.lapse,
                    "gainBlocked": bool(c.flags & GAIN_BLOCK),
                    "trade": c.trade,
                    "cons": c.cons,
                }
                for c in cards
            ],
            "payAccrued": [{"fraction": int(e["args"]["fraction"]), "shares": int(e["args"]["shares"]), "block": e["blockNumber"]} for e in accrued],
            "clawedBack": [{"fraction": int(e["args"]["fraction"]), "shares": int(e["args"]["shares"]), "block": e["blockNumber"]} for e in clawed],
            "series": int(series),
            "mark": int(mark),
            "drawdown": int(chain.call(contract.functions.drawdown(), block="latest")),
            "fired": [{"drawdown": int(e["args"]["drawdown"]), "block": e["blockNumber"]} for e in fired],
            "exitsAfterFire": [
                {"owner": e["args"]["owner"], "shares": int(e["args"]["shares"]), "block": e["blockNumber"]} for e in exits
            ],
            "parked": bool(chain.call(contract.functions.parked(), block="latest")),
        }
    out["outside"] = {}
    for entry in config.get("outside", []):
        owner = entry["owner"]
        cards = _cards(chain, lens, owner)
        series, mark = chain.call(lens.functions.series(owner), block="latest")
        out["outside"][entry["label"]] = {
            "owner": owner,
            "cards": [
                {
                    "index": c.index,
                    "verdict": VERDICTS.get(c.verdict, str(c.verdict)),
                    "flags": c.flag_names(),
                    "unpaid": bool(c.flags & F_UNPAID),
                    "gainBlocked": bool(c.flags & GAIN_BLOCK),
                    "trade": c.trade,
                    "cons": c.cons,
                }
                for c in cards
            ],
            "series": int(series),
            "mark": int(mark),
        }
    return out


def outcomes(chain: Chain, config: dict) -> dict:
    summary = summarize(chain, config)
    found = {"win_paid": [], "loss_clawed": [], "no_call": [], "lapse": [], "outside_scored": [], "fired": []}
    for label, data in summary["vaults"].items():
        has_win_paid = any(c["verdict"] == "win" and not c["gainBlocked"] and not c["lapse"] for c in data["cards"]) and bool(data["payAccrued"])
        if has_win_paid:
            found["win_paid"].append(label)
        if data["clawedBack"] and any(c["verdict"] == "loss" for c in data["cards"]):
            found["loss_clawed"].append(label)
        if any(c["verdict"] == "no call" for c in data["cards"]):
            found["no_call"].append(label)
        if any(c["lapse"] for c in data["cards"]):
            found["lapse"].append(label)
        losses = [c for c in data["cards"] if c["verdict"] == "loss" and not c["lapse"]]
        if data["fired"] and data["parked"] and data["exitsAfterFire"] and len(losses) >= 3:
            found["fired"].append(label)
    for label, data in summary["outside"].items():
        cards = data["cards"]
        seasoned = [c for c in cards if "UNSEASONED" not in c["flags"]]
        if len(cards) >= 2 and seasoned and all(c["unpaid"] for c in cards):
            found["outside_scored"].append(label)
    return {"found": found, "summary": summary}


def write_report(bots, state_dir: Path) -> Path:
    path = state_dir / "summary.json"
    path.write_text(json.dumps({"txs": len(bots.recorder.rows)}, indent=2))
    return path
