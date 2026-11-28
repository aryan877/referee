from __future__ import annotations

import argparse
import asyncio
import json
import os
import re
import signal
import threading
import time
from dataclasses import asdict
from pathlib import Path

from web3 import Web3

from .book import BookLP
from .bootstrap import (
    BOOK_HALF_SPACINGS,
    BOOK_LABEL,
    LV,
    MAX_UINT,
    SEED,
    _usable,
    _with_tolerance,
    deploy_block,
    parse_deploy,
    pool_id,
)
from .chain import GAS, ROOT, Chain, Key, NamedRevert, artifact
from .client import PoolConfig, VaultClient
from .conductor import Logger
from .flow import FlowBot, FlowPool
from .keeper import Keeper, View
from .poker import Poker
from .prices import PriceGate, TapePrice
from .report import VERDICTS
from .runner import pool_cfg
from .client import F_LAPSE
from .scenario import (
    NEVER_RACED,
    P_DUE,
    REST_SQRT,
    FiredExit,
    OwnTick,
    RecklessFlow,
    RecklessStrategy,
    ScenarioFlow,
    commit_id,
    sqrt_of,
)
from .strategies import Market, Move
from .sender import Recorder, Sender
from .strategies import build as build_strategy
from .tape import Q96, Tape, TapeClock

ROLES = ("deployer", "curator", "lp", "keeper")
DEFAULT_TAPE = ROOT / "evidence" / "tape" / "ethusdc_2026-06_2026-10.bin"
SOLMATE_TOKEN = ROOT / "out" / "mocks" / "MockERC20.sol" / "MockERC20.json"
STATE = ROOT / ".demo" / "live"
TOKENS_EACH = 10**24
DEPTH_MULTIPLE = 10
PRIORITY_WEI = 1_000
PUSH_PRIORITY_WEI = 1_000_000
DRAW_MIN = 10
DRAW_MAX = 200
WINDOW = 30
LAPSE = DRAW_MAX + WINDOW + 1

SCRIPT_VAULTS = {600: ("fast", "honest"), 86400: ("foresight", "foresight"), 604800: ("slow", "honest")}
TEN_MINUTES = 600
EXTRA_VAULTS = [
    ("scenario", 3500, 60, TEN_MINUTES, 150, 2400, "scenario"),
    ("reckless", 3600, 60, TEN_MINUTES, 150, 2400, "reckless"),
    ("lazy", 3200, 60, TEN_MINUTES, 150, 2400, "lazy-abandon"),
]
LIVE_LABELS = {
    "fast": "Honest, 10-minute races",
    "foresight": "Perfect foresight, 1-day races",
    "slow": "Honest, 7-day races",
    "scenario": "Scripted rounds, 10-minute races",
    "reckless": "Reckless, 10-minute races",
    "lazy": "Lazy, 10-minute races (commits, never moves)",
    "open": "Open to deposits, honest 10-minute races",
}
SCENARIO_SETTLE_BEFORE_END = 240
SCENARIO_SEASON_MARGIN = 60
RECKLESS_RISE = 170
RECKLESS_DROP = 400
RECKLESS_HOLD_AFTER = 60
RECKLESS_HEARTBEAT = 300
BOOK_POOL = "fast"


def load_keys(path: Path) -> dict[str, Key]:
    entries = json.loads(Path(path).read_text())
    return {role: Key(role, entry["private_key"]) for role, entry in zip(ROLES, entries)}


class Fees:
    """EIP-1559 fees from the latest base fee, read at most once per `ttl` seconds."""

    def __init__(self, chain: Chain, priority: int = PRIORITY_WEI, ttl: float = 5.0):
        self.chain = chain
        self.priority = priority
        self.ttl = ttl
        self._base = 0
        self._at = 0.0

    def base(self) -> int:
        if time.time() - self._at > self.ttl:
            self._base = int(self.chain.w3.eth.get_block("latest")["baseFeePerGas"])
            self._at = time.time()
        return self._base

    def __call__(self, priority: int | None = None) -> dict:
        tip = self.priority if priority is None else priority
        return {"maxFeePerGas": 2 * self.base() + tip, "maxPriorityFeePerGas": tip}


def send(chain: Chain, key: Key, fn, gas: int, fees: Fees, value: int = 0, timeout: int = 90):
    tx = fn.build_transaction(
        {
            "from": key.address,
            "nonce": chain.w3.eth.get_transaction_count(key.address, "pending"),
            "gas": gas,
            "value": value,
            "chainId": chain.w3.eth.chain_id,
            **fees(),
        }
    )
    signed = chain.w3.eth.account.sign_transaction(tx, key.private_key)
    tx_hash = chain.w3.eth.send_raw_transaction(signed.raw_transaction)
    receipt = chain.w3.eth.wait_for_transaction_receipt(tx_hash, timeout=timeout, poll_latency=0.5)
    if receipt["status"] != 1:
        raise RuntimeError(f"transaction reverted: 0x{bytes(tx_hash).hex()}")
    return receipt


def send_value(chain: Chain, key: Key, to: str, value: int, fees: Fees):
    tx = {
        "from": key.address,
        "to": Web3.to_checksum_address(to),
        "value": value,
        "nonce": chain.w3.eth.get_transaction_count(key.address, "pending"),
        "gas": 21_000,
        "chainId": chain.w3.eth.chain_id,
        **fees(),
    }
    signed = chain.w3.eth.account.sign_transaction(tx, key.private_key)
    tx_hash = chain.w3.eth.send_raw_transaction(signed.raw_transaction)
    return chain.w3.eth.wait_for_transaction_receipt(tx_hash, timeout=90, poll_latency=0.5)


def _int(value) -> int:
    if isinstance(value, str):
        return int(value, 16) if value.startswith("0x") else int(value)
    return int(value or 0)


class Ledger:
    """Every setup and bootstrap transaction, appended as it is mined."""

    def __init__(self, path: Path):
        self.path = path
        path.parent.mkdir(parents=True, exist_ok=True)

    def add(self, step: str, receipt) -> None:
        row = {
            "step": step,
            "hash": "0x" + bytes(receipt["transactionHash"]).hex(),
            "block": int(receipt["blockNumber"]),
            "gas": int(receipt["gasUsed"]),
            "price": int(receipt.get("effectiveGasPrice", 0)),
            "l1Fee": _int(receipt.get("l1Fee", 0)),
        }
        with self.path.open("a") as f:
            f.write(json.dumps(row) + "\n")


def cmd_setup(args) -> None:
    """Deploys the two demo tokens, mints them to the four wallets and sends each of the other three its gas."""
    chain = Chain(args.rpc)
    keys = load_keys(args.wallets)
    fees = Fees(chain)
    state = Path(args.state)
    state.mkdir(parents=True, exist_ok=True)
    ledger = Ledger(state / "setup.jsonl")
    tokens_path = state / "tokens.json"
    deployer = keys["deployer"]
    built = json.loads(SOLMATE_TOKEN.read_text())
    if tokens_path.exists():
        tokens = json.loads(tokens_path.read_text())
    else:
        partial = state / "tokens_partial.json"
        made = json.loads(partial.read_text()) if partial.exists() else {}
        for name, symbol in (("Referee Demo A", "RDA"), ("Referee Demo B", "RDB")):
            if symbol in made:
                continue
            factory = chain.w3.eth.contract(abi=built["abi"], bytecode=built["bytecode"]["object"])
            receipt = send(chain, deployer, factory.constructor(name, symbol, 18), 1_500_000, fees)
            made[symbol] = receipt["contractAddress"]
            partial.write_text(json.dumps(made))
            ledger.add(f"deploy {symbol}", receipt)
        made = list(made.values())
        token0, token1 = sorted(made, key=lambda a: int(a, 16))
        tokens = {"token0": token0, "token1": token1}
        tokens_path.write_text(json.dumps(tokens, indent=2))
    for role in ROLES:
        who = keys[role].address
        for name in ("token0", "token1"):
            token = chain.w3.eth.contract(address=tokens[name], abi=built["abi"])
            if int(token.functions.balanceOf(who).call(block_identifier="pending")) >= TOKENS_EACH // 2:
                continue
            ledger.add(f"mint {name} to {role}", send(chain, deployer, token.functions.mint(who, TOKENS_EACH), 120_000, fees))
    for role, wei in (("curator", args.fund_curator), ("lp", args.fund_lp), ("keeper", args.fund_keeper)):
        if wei <= 0:
            continue
        ledger.add(f"fund {role}", send_value(chain, deployer, keys[role].address, wei, fees))
    print(json.dumps({**tokens, **{r: keys[r].address for r in ROLES}}, indent=2))


def cmd_pusher(args) -> None:
    """Deploys the probe's DrawPusher from the LP wallet and mints it both demo tokens."""
    state = Path(args.state)
    config = json.loads((state / "config.json").read_text())
    chain = Chain(args.rpc or config["rpc"])
    keys = load_keys(args.wallets)
    fees = Fees(chain)
    ledger = Ledger(state / "bootstrap.jsonl")
    saved = state / "pusher.json"
    if saved.exists():
        print(saved.read_text())
        return
    a = config["addresses"]
    built = artifact("DrawPusher")
    factory = chain.w3.eth.contract(abi=built["abi"], bytecode=built["bytecode"]["object"])
    receipt = send(chain, keys["lp"], factory.constructor(a["router"], a["planner"], a["token0"], a["token1"]), 1_500_000, fees)
    ledger.add("deploy DrawPusher (probe)", receipt)
    pusher = receipt["contractAddress"]
    token_abi = json.loads(SOLMATE_TOKEN.read_text())["abi"]
    for name in ("token0", "token1"):
        token = chain.w3.eth.contract(address=a[name], abi=token_abi)
        ledger.add(f"mint {name} to DrawPusher", send(chain, keys["lp"], token.functions.mint(pusher, TOKENS_EACH), 120_000, fees))
    saved.write_text(json.dumps({"pusher": pusher}))
    print(pusher)


def cmd_fund(args) -> None:
    chain = Chain(args.rpc)
    keys = load_keys(args.wallets)
    ledger = Ledger(Path(args.state) / "setup.jsonl")
    receipt = send_value(chain, keys["deployer"], keys[args.role].address, args.wei, Fees(chain))
    ledger.add(f"fund {args.role}", receipt)
    print("0x" + bytes(receipt["transactionHash"]).hex())


def _launch(chain: Chain, curator: Key, addresses: dict, cfg: tuple, fees: Fees, ledger: Ledger, seed: int = SEED) -> str:
    name, fee, spacing, horizon, mark, width, _ = cfg
    hook = addresses["hook"]
    params = (hook, addresses["token0"], addresses["token1"], fee, spacing, horizon, mark, width, Q96, -20 * spacing, 20 * spacing, seed)
    factory = chain.contract("VaultFactory", addresses["factory"])
    code = bytes.fromhex(artifact("ScoredVault")["bytecode"]["object"].removeprefix("0x"))
    predicted = chain.call(factory.functions.predict(curator.address, code, params), block="latest")
    if chain.w3.eth.get_code(predicted):
        return predicted
    ledger.add(f"create {name}", send(chain, curator, factory.functions.create(code, params), GAS["create"], fees))
    return predicted


def _book(chain: Chain, owner: Key, addresses: dict, entry: dict, fees: Fees, ledger: Ledger, state: Path) -> dict:
    """The LP wallet, a third party to every vault, mints one PositionManager NFT in the 10-minute pool through an
    operator it approves, subscribes it to the PositionAdapter and enrols. The NFT stays its own and is never paid."""
    saved = state / "book.json"
    if saved.exists():
        return json.loads(saved.read_text())
    key = tuple(entry["pool_key"])
    posm = chain.contract("PositionManager", addresses["posm"])
    built = artifact("PositionLP")
    factory = chain.w3.eth.contract(abi=built["abi"], bytecode=built["bytecode"]["object"])
    receipt = send(chain, owner, factory.constructor(addresses["manager"], addresses["posm"], addresses["positions"], owner.address), GAS["deploy"], fees)
    ledger.add("deploy PositionLP (book operator)", receipt)
    operator = receipt["contractAddress"]
    lp = chain.contract("PositionLP", operator)
    for name in ("token0", "token1"):
        token = chain.contract("MockERC20", addresses[name])
        ledger.add(f"book approves operator {name}", send(chain, owner, token.functions.approve(operator, MAX_UINT), GAS["approve"], fees))
    ledger.add("book approves operator on PositionManager", send(chain, owner, posm.functions.setApprovalForAll(operator, True), GAS["approve"], fees))
    manager = chain.contract("PoolManager", addresses["manager"])
    _, tick = chain.slot0(manager, bytes.fromhex(entry["pool_id"].removeprefix("0x")))
    spacing = entry["spacing"]
    centre = (tick // spacing) * spacing
    half = BOOK_HALF_SPACINGS * spacing
    liquidity = LV // 2
    ledger.add("book mints its NFT", send(chain, owner, lp.functions.mint(key, centre - half, centre + half, liquidity), GAS["book"], fees))
    ledger.add("book enrols", send(chain, owner, lp.functions.enrol(addresses["hook"], key), GAS["enrol"], fees))
    out = {
        "label": "book",
        "display": BOOK_LABEL,
        "owner": owner.address,
        "operator": operator,
        "pool_label": entry["label"],
        "pool_display": entry["display"],
        "pool_id": entry["pool_id"],
        "pool_key": list(key),
        "spacing": spacing,
        "half": half,
        "liquidity": liquidity,
        "horizon": entry["horizon"],
    }
    saved.write_text(json.dumps(out, indent=2))
    return out


def cmd_bootstrap(args) -> None:
    """After the forge script: launches the three extra 10-minute vaults, fills every vault to its cap from the
    depositor, adds independent full-range depth of ten times each vault, approves the router and enrols the book."""
    chain = Chain(args.rpc)
    keys = load_keys(args.wallets)
    fees = Fees(chain)
    state = Path(args.state)
    ledger = Ledger(state / "bootstrap.jsonl")
    addresses = parse_deploy(Path(args.deploy_log).read_text())
    router = Web3.to_checksum_address(args.router)
    if chain.contract("PoolSwapTest", router).functions.manager().call().lower() != addresses["manager"].lower():
        raise SystemExit("router does not point at the PoolManager")
    addresses["router"] = router
    depositor, curator, lp, keeper = keys["deployer"], keys["curator"], keys["lp"], keys["keeper"]
    tokens = [chain.contract("MockERC20", addresses[n]) for n in ("token0", "token1")]
    for i, token in enumerate(tokens):
        if int(token.functions.allowance(keeper.address, router).call(block_identifier="pending")) < MAX_UINT // 2:
            ledger.add(f"keeper approves router token{i}", send(chain, keeper, token.functions.approve(router, MAX_UINT), GAS["approve"], fees))

    created: list[tuple[str, str, tuple]] = []
    for addr, _, horizon in addresses["vaults"]:
        label, strategy = SCRIPT_VAULTS[horizon]
        created.append((label, addr, strategy))
    for cfg in EXTRA_VAULTS:
        created.append((cfg[0], _launch(chain, curator, addresses, cfg, fees, ledger), cfg[6]))

    depth = chain.contract("DepthLP", addresses["depth"])
    pools: list[dict] = []
    for label, addr, strategy in created:
        vault = chain.contract("ScoredVault", addr)
        key = tuple(vault.functions.poolKey().call(block_identifier="pending"))
        key = (key[0], key[1], int(key[2]), int(key[3]), key[4])
        _, horizon, mark = chain.call(vault.functions.refereeConfig(), block="pending")[:3]
        fee, spacing = key[2], key[3]
        width = int(vault.functions.maxWidth().call(block_identifier="pending"))
        for i, token in enumerate(tokens):
            if int(token.functions.allowance(depositor.address, addr).call(block_identifier="pending")) < MAX_UINT // 2:
                ledger.add(f"depositor approves {label} token{i}", send(chain, depositor, token.functions.approve(addr, MAX_UINT), GAS["approve"], fees))
        supply = int(vault.functions.totalSupply().call(block_identifier="pending"))
        if supply < LV // 2:
            quote = chain.call(vault.functions.deposit(LV - SEED, MAX_UINT, MAX_UINT), sender=depositor.address, block="pending")
            ledger.add(
                f"depositor deposits into {label}",
                send(chain, depositor, vault.functions.deposit(LV - SEED, *(_with_tolerance(q) for q in quote)), GAS["deposit"], fees),
            )
            supply = int(vault.functions.totalSupply().call(block_identifier="pending"))
        pid = pool_id(key)
        lo, hi = _usable(spacing)
        target = DEPTH_MULTIPLE * supply
        existing = _depth_liquidity(chain, addresses, pid, lo, hi)
        if target > existing:
            ledger.add(f"lp adds depth to {label}", send(chain, lp, depth.functions.modify(key, lo, hi, target - existing), GAS["modify"], fees))
        entry = asdict(PoolConfig(label, addr, pid.hex(), key, fee, spacing, int(horizon), int(mark), width, strategy))
        entry["pool_id"] = "0x" + pid.hex()
        entry["display"] = LIVE_LABELS[label]
        entry["slot0"] = "0x" + Web3.keccak(pid + (6).to_bytes(32, "big")).hex()
        pools.append(entry)

    book_entry = next(p for p in pools if p["label"] == BOOK_POOL)
    outside = [_book(chain, lp, addresses, book_entry, fees, ledger, state)]
    config = {
        "rpc": args.rpc,
        "chain_id": int(chain.w3.eth.chain_id),
        "network": args.network,
        "explorer": args.explorer,
        "warp": 0,
        "deploy_block": args.deploy_block or deploy_block(chain, addresses["hook"]),
        "tape": str(args.tape),
        "addresses": {k: v for k, v in addresses.items() if k != "vaults"},
        "pools": pools,
        "outside": outside,
        "keys": {
            "deployer": depositor.address,
            "curator": curator.address,
            "depositor": depositor.address,
            "flow": keeper.address,
            "lp": lp.address,
            "poker": keeper.address,
            "wash": keeper.address,
            "book": lp.address,
        },
    }
    (state / "config.json").write_text(json.dumps(config, indent=2))
    write_web_config(config, Path(args.web_config))
    print(json.dumps({"pools": [p["label"] for p in pools], "deploy_block": config["deploy_block"]}))


def cmd_launch(args) -> None:
    """One more vault after the bootstrap, curated like the rest, with no deposit of ours so others have room under
    its cap, and independent full-range depth of `depth` times its supply."""
    state = Path(args.state)
    config = json.loads((state / "config.json").read_text())
    if any(p["label"] == args.label for p in config["pools"]):
        raise SystemExit(f"{args.label} is already in the config")
    chain = Chain(args.rpc or config["rpc"])
    keys = load_keys(args.wallets)
    fees = Fees(chain)
    ledger = Ledger(state / "bootstrap.jsonl")
    addresses = config["addresses"]
    cfg = (args.label, args.fee, args.spacing, args.horizon, args.mark, args.width, args.strategy)
    addr = _launch(chain, keys["curator"], addresses, cfg, fees, ledger, seed=args.seed)
    vault = chain.contract("ScoredVault", addr)
    key = tuple(vault.functions.poolKey().call(block_identifier="pending"))
    key = (key[0], key[1], int(key[2]), int(key[3]), key[4])
    supply = int(vault.functions.totalSupply().call(block_identifier="pending"))
    pid = pool_id(key)
    lo, hi = _usable(args.spacing)
    target = args.depth * supply
    existing = _depth_liquidity(chain, addresses, pid, lo, hi)
    if target > existing:
        depth = chain.contract("DepthLP", addresses["depth"])
        ledger.add(f"lp adds depth to {args.label}", send(chain, keys["lp"], depth.functions.modify(key, lo, hi, target - existing), GAS["modify"], fees))
    entry = asdict(PoolConfig(args.label, addr, pid.hex(), key, args.fee, args.spacing, args.horizon, args.mark, args.width, args.strategy))
    entry["pool_id"] = "0x" + pid.hex()
    entry["display"] = args.display
    entry["slot0"] = "0x" + Web3.keccak(pid + (6).to_bytes(32, "big")).hex()
    config["pools"].append(entry)
    (state / "config.json").write_text(json.dumps(config, indent=2))
    write_web_config(config, Path(args.web_config))
    print(json.dumps({k: entry[k] for k in ("label", "vault", "pool_id", "slot0", "fee", "spacing", "horizon", "mark_window", "max_width", "strategy", "display")}, indent=2))


def _depth_liquidity(chain: Chain, addresses: dict, pid: bytes, lo: int, hi: int) -> int:
    position = Web3.keccak(
        Web3.to_bytes(hexstr=addresses["depth"])
        + lo.to_bytes(3, "big", signed=True)
        + hi.to_bytes(3, "big", signed=True)
        + bytes(32)
    )
    slot = int.from_bytes(Web3.keccak(pid + (6).to_bytes(32, "big")), "big") + 6
    key = Web3.keccak(position + slot.to_bytes(32, "big"))
    manager = chain.contract("PoolManager", addresses["manager"])
    word = manager.get_function_by_signature("extsload(bytes32)")(key).call(block_identifier="pending")
    return int.from_bytes(word, "big") & ((1 << 128) - 1)


def write_web_config(config: dict, path: Path) -> None:
    web = {
        "rpc": config["rpc"],
        "chain_id": config.get("chain_id"),
        "network": config.get("network"),
        "explorer": config.get("explorer"),
        "warp": 0,
        "deploy_block": config["deploy_block"],
        "addresses": config["addresses"],
        "keys": config["keys"],
        "pools": [
            {k: p[k] for k in ("label", "vault", "pool_id", "slot0", "fee", "spacing", "horizon", "mark_window", "max_width", "strategy", "display")}
            for p in config["pools"]
        ],
        "outside": [{k: o[k] for k in ("label", "display", "owner", "pool_id", "pool_display", "horizon")} for o in config.get("outside", [])],
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(web, indent=2) + "\n")


WIN_RANGE = (-240, 240)
WIDE_RANGE = (-1140, 1260)
LOSS_RANGE = (-1200, 1200)
WIN_SWINGS, WIN_AMPLITUDE = 16, 200
LOSS_SWINGS, LOSS_AMPLITUDE = 8, 180


class ScriptedRounds:
    """The live scenario's plan, read from the chain: narrow wins after a wide range until a win is paid, then one wide
    loss after the narrow range, which claws pay back; then nothing. A move back to the wide range runs with no swings,
    and so does a lapse race. Rounds follow pay, not the card count, so a lapse cannot skip a round."""

    def __init__(self, client: VaultClient, path: Path):
        self.client = client
        self.path = path
        self.extra = lambda: False
        saved = json.loads(path.read_text()) if path.exists() else {}
        self.paid_max = saved.get("paid_max", 0)
        self.clawed = saved.get("clawed", False)

    def phase(self) -> str:
        kept = int(self.client.chain.call(self.client.vault.functions.payKept(), block="latest"))
        changed = False
        if kept > self.paid_max:
            self.paid_max, changed = kept, True
        if self.paid_max and kept < self.paid_max and not self.clawed:
            self.clawed, changed = True, True
        if changed:
            self.path.write_text(json.dumps({"paid_max": self.paid_max, "clawed": self.clawed}))
        return "done" if self.clawed else "paid" if self.paid_max else "unpaid"

    def next_move(self, width: int) -> tuple[int, int] | None:
        phase = self.phase()
        wide = width > 1200
        if phase == "unpaid":
            return WIN_RANGE if wide else WIDE_RANGE
        if phase == "paid":
            return LOSS_RANGE if not wide else WIN_RANGE
        if self.extra():
            lo, hi, _ = self.client.position(0)
            return LOSS_RANGE if (lo, hi) != LOSS_RANGE else WIDE_RANGE
        return None

    def swing(self, race, width: int, elapsed: int, horizon: int, settle_before_end: int) -> int:
        if race.flags & F_LAPSE:
            return 0
        phase = self.phase()
        if width <= 1200:
            swings, amplitude = WIN_SWINGS, WIN_AMPLITUDE
        elif phase in ("paid", "done") and not self.clawed_before(race):
            swings, amplitude = LOSS_SWINGS, LOSS_AMPLITUDE
        else:
            return 0
        slot = (horizon - settle_before_end) // (swings + 1)
        index = elapsed // slot
        if index >= swings:
            return 0
        return amplitude if index % 2 == 0 else -amplitude

    def clawed_before(self, race) -> bool:
        return self.clawed and self.path.stat().st_mtime < race.start


class LiveScenarioStrategy:
    name = "scenario"
    executes = True

    def __init__(self, client: VaultClient, rounds: ScriptedRounds, season_margin: int):
        self.client = client
        self.rounds = rounds
        self.season_margin = season_margin

    def decide(self, market: Market, last_commit_ts: int) -> Move | None:
        held = self.client.held_since()
        if held != NEVER_RACED and market.chain_ts < held + market.horizon + self.season_margin:
            return None
        move = self.rounds.next_move(market.pos_upper - market.pos_lower)
        return None if move is None else Move(*move)


class LiveScenarioFlow(ScenarioFlow):
    def __init__(self, *args, rounds: ScriptedRounds, **kwargs):
        super().__init__(*args, **kwargs)
        self.rounds = rounds

    def step(self, view: View) -> None:
        self.client.refresh(view.block)
        race = self.client.race()
        current, _ = self.client.slot0()
        if race.open:
            lo, hi, _ = self.client.position(0)
            tick = self.rounds.swing(race, hi - lo, view.next_ts - race.start, self.client.cfg.horizon, self.settle_before_end)
            target = sqrt_of(tick) if tick != 0 else REST_SQRT
        else:
            if view.ts < self.sender.counts.get(self.beat_key, 0):
                return
            self.sender.counts[self.beat_key] = view.ts + self.heartbeat
            target = REST_SQRT + 1 if current == REST_SQRT else REST_SQRT
        if target != current:
            self._swap(view, target, current)


class QuietLogger(Logger):
    """Writes a repeated revert or refusal for the same vault at most once a minute."""

    REPEATS = {"revert", "refused", "gate-skip"}

    def __init__(self, path: Path, every: float = 60.0):
        super().__init__(path, echo=False)
        self.every = every
        self.last: dict[tuple, float] = {}
        self.lock = threading.Lock()

    def __call__(self, event: str, **fields) -> None:
        with self.lock:
            if event in self.REPEATS:
                key = (event, fields.get("vault"), fields.get("action"), fields.get("name"), fields.get("reason"))
                now = time.time()
                if now - self.last.get(key, 0) < self.every:
                    return
                self.last[key] = now
            super().__call__(event, **fields)


class Budget:
    """Stops the bots once the four wallets together hold `floor` wei or less, and tops a wallet up from the deployer
    when it falls under its own low-water mark."""

    def __init__(self, chain: Chain, keys: dict[str, Key], floor: int, lows: dict[str, int], tops: dict[str, int], log, every: float = 30.0):
        self.chain = chain
        self.keys = keys
        self.floor = floor
        self.lows = lows
        self.tops = tops
        self.log = log
        self.every = every
        self._at = 0.0
        self.balances: dict[str, int] = {}

    def check(self, deployer_sender: Sender | None, block: int) -> bool:
        if time.time() - self._at < self.every:
            return True
        self._at = time.time()
        self.balances = {r: int(self.chain.w3.eth.get_balance(k.address)) for r, k in self.keys.items()}
        total = sum(self.balances.values())
        if total <= self.floor:
            self.log("budget", total=total, floor=self.floor, then="stop")
            return False
        for role, low in self.lows.items():
            if self.balances[role] >= low or deployer_sender is None or deployer_sender.busy(f"topup:{role}"):
                continue
            give = min(self.tops[role], self.balances["deployer"] - self.lows.get("deployer", 0))
            if give <= 0:
                continue
            deployer_sender.submit(f"topup:{role}:{block}", _Transfer(self.keys[role].address, give), 21_000, value=give, sent_block=block)
            self.log("topup", role=role, wei=give, total=total)
        return True


class _Transfer:
    def __init__(self, to: str, value: int):
        self.to = Web3.to_checksum_address(to)
        self.value = value

    def build_transaction(self, params: dict) -> dict:
        tx = {k: v for k, v in params.items() if k != "from"}
        tx["to"] = self.to
        return tx


class Paused:
    """Runs a flow role only while the probe leaves its pool alone."""

    def __init__(self, role, label: str, probe: "RedrawProbe | None"):
        self.role = role
        self.label = label
        self.probe = probe

    def step(self, view: View) -> None:
        if self.probe is not None and self.probe.pauses(self.label):
            return
        self.role.step(view)


BASE_NUMBER = re.compile(rb'"block_number"\s*:\s*"(0x[0-9a-fA-F]+)"')
BASE_PARENT = re.compile(rb'"parent_hash"\s*:\s*"0x([0-9a-fA-F]{64})"')


class FlashStream:
    """The newest block's number and parent hash from a flashblocks websocket, as soon as its first flashblock is out;
    `on_base` runs in the stream's thread for each one."""

    def __init__(self, url: str, log, on_base=None):
        self.url = url
        self.log = log
        self.on_base = on_base
        self.number = 0
        self.parent = b""
        self.at = 0.0
        self.stop = False

    def run(self) -> None:
        asyncio.run(self._loop())

    async def _loop(self) -> None:
        import brotli
        import websockets

        while not self.stop:
            try:
                async with websockets.connect(self.url, open_timeout=10, max_size=2**24, ping_interval=20) as ws:
                    async for msg in ws:
                        if self.stop:
                            return
                        raw = msg.encode() if isinstance(msg, str) else msg
                        if not raw.startswith(b"{"):
                            raw = brotli.decompress(raw)
                        if b'"base"' not in raw:
                            continue
                        number, parent = BASE_NUMBER.search(raw), BASE_PARENT.search(raw)
                        if number is None or parent is None:
                            continue
                        self.number, self.parent, self.at = int(number.group(1), 16), bytes.fromhex(parent.group(1).decode()), time.time()
                        if self.on_base is not None:
                            try:
                                self.on_base(self.number, self.parent)
                            except Exception as exc:
                                self.log("error", role="FlashStream", where="on_base", error=f"{type(exc).__name__}: {str(exc)[:200]}")
            except Exception as exc:
                self.log("error", role="FlashStream", error=f"{type(exc).__name__}: {str(exc)[:200]}")
                await asyncio.sleep(3)

    @property
    def fresh(self) -> bool:
        return time.time() - self.at < 3


class RedrawProbe:
    """A second wallet's disclosed push against one drawn window, to show a refused window re-drawn and then moved.

    It runs in its own thread. When the curator commits on a target vault, the probe stops that pool's flow and reads
    every pending block: the pending block's parent hash says whether it is the drawn block. If so it sends, alone in
    the pool, a swap that moves the price just past the execute guards from the block's opening price, and the curator
    holds its execute for that block. No later block of the window can then open inside the guards, so the window is
    refused; the keeper re-draws from the window's last block, the probe swaps the price back and the re-drawn commit
    moves. A push that misses the drawn block is swapped back at once and the keeper moves as usual."""

    FAST_STATES = ("arming", "watching", "pushed")

    def __init__(self, chain: Chain, sender: Sender, curator: Sender, router, clients: dict[str, VaultClient], pools: dict[str, FlowPool], targets: list[str], log, fees: Fees, back_price, state_path: Path):
        self.chain = chain
        self.sender = sender
        self.curator = curator
        self.router = chain.contract("PoolSwapTest", router.address)
        self.manager = chain.contract("PoolManager", router.functions.manager().call())
        self.vaults = {label: chain.contract("ScoredVault", c.cfg.vault) for label, c in clients.items()}
        self.clients = clients
        self.pools = pools
        self.targets = [t for t in targets if t in clients]
        self.eligible = lambda label: True
        self.log = log
        self.fees = fees
        self.back_price = back_price
        self.state_path = state_path
        saved = json.loads(state_path.read_text()) if state_path.exists() else {}
        self.state = saved.get("state", "idle")
        if self.state in self.FAST_STATES:
            self.state = "idle"
        self.label = saved.get("label") if self.state != "idle" else None
        self.commit_at = saved.get("commit_at")
        self.nonce = saved.get("nonce")
        self.commit_hash = None
        self.n_star = saved.get("n_star")
        self.ref = saved.get("ref")
        self.push_hash = saved.get("push_hash")
        self.release_hash = saved.get("release_hash")
        self.skipped: list = saved.get("skipped", [])
        self.redrawn = saved.get("redrawn", False)
        self.hashes: dict[int, bytes] = {}
        self.signed = None
        self.seen = 0
        self.stop = False
        self.stream: FlashStream | None = None
        self.lock = threading.RLock()
        self.hold_since: float | None = None
        pusher_path = state_path.parent / "pusher.json"
        self.pusher = json.loads(pusher_path.read_text())["pusher"] if pusher_path.exists() else None

    def _save(self) -> None:
        keep = {k: getattr(self, k) for k in ("state", "label", "commit_at", "nonce", "n_star", "ref", "push_hash", "release_hash", "skipped", "redrawn")}
        self.state_path.write_text(json.dumps(keep))

    def pauses(self, label: str) -> bool:
        return self.state not in ("idle", "done") and label == self.label

    HOLD_SECONDS = 6

    def holds(self, label: str) -> bool:
        if self.state not in self.FAST_STATES or label != self.label:
            return False
        if self.hold_since is None:
            self.hold_since = time.time()
        return time.time() - self.hold_since < self.HOLD_SECONDS

    def run(self) -> None:
        while not self.stop and self.state != "done":
            try:
                if self.state in self.FAST_STATES:
                    self._fast()
                    if self.state != "watching" or self.stream is None:
                        time.sleep(0.06)
                else:
                    self._slow()
                    time.sleep(1.0)
            except Exception as exc:
                self.log("error", role="RedrawProbe", error=f"{type(exc).__name__}: {str(exc)[:300]}")
                time.sleep(2)
        if self.stream is not None:
            self.stream.stop = True

    def _slow(self) -> None:
        if self.state == "idle":
            for label in self.targets:
                if not self.eligible(label):
                    continue
                for intent, record in list(self.curator.inflight.items()):
                    parts = intent.split(":")
                    if parts[:2] == [label, "commit"] and [label, int(parts[2])] not in self.skipped:
                        self.state, self.label, self.nonce, self.commit_hash = "arming", label, int(parts[2]), record.tx_hash
                        self.hold_since = None
                        self.commit_at = self.n_star = self.ref = self.push_hash = self.release_hash = None
                        self._save()
                        self.log("probe", vault=label, state="arming", commit=record.tx_hash)
                        return
        elif self.state == "holding":
            c = self.vaults[self.label].functions.commitment().call(block_identifier="latest")
            nonce, state = int(c[1]), int(c[4])
            if state == 1 and nonce == self.nonce and self._pending()[0] < self.commit_at + LAPSE:
                return
            self.redrawn = state == 1 and nonce == self.nonce + 1
            self._release("re-drawn" if self.redrawn else "the commit ended without a re-draw")
        elif self.state == "releasing":
            receipt = self.chain.receipt(self.release_hash) if self.release_hash else {"status": 1}
            if receipt is None:
                return
            self.state = "done" if self.redrawn else "idle"
            if not self.redrawn:
                self.skipped.append([self.label, self.nonce])
                self.label = None
            self._save()
            self.log("probe", vault=self.label, state=self.state)

    def _pending(self) -> tuple[int, bytes]:
        block = self.chain.w3.eth.get_block("pending")
        number = int(block["number"])
        self.hashes[number - 1] = bytes(block["parentHash"])
        return number, bytes(block["parentHash"])

    def _hash(self, number: int) -> bytes:
        if number not in self.hashes:
            self.hashes[number] = bytes(self.chain.w3.eth.get_block(number)["hash"])
        return self.hashes[number]

    def _drawn(self, upto: int) -> int:
        cid = commit_id(self.clients[self.label].cfg.vault, self.nonce, self.commit_at)
        for n in range(self.commit_at + DRAW_MIN, min(upto, self.commit_at + DRAW_MAX - 1) + 1):
            if int.from_bytes(Web3.keccak(self._hash(n - 1) + cid), "big") < P_DUE:
                return n
        return 0

    def _presign(self) -> None:
        """Fixes the push target: just past the execute guards above the current price."""
        client = self.clients[self.label]
        spot, _ = self.sender.chain.slot0(self.sender.chain.contract("PoolManager", self.manager.address), client.cfg.pool_id, block="latest")
        fee = client.cfg.fee
        a = (2_000_000 + min(fee, 6000)) * (2_000_000 + min(fee // 4, 6000)) * (2_000_000 + 2000)
        d = 4 * 10**12 * 2_000_000
        self.ref, self.target = spot, spot * a // d + 1

    def _try(self, number: int) -> None:
        """One call of the pusher, which swaps only if the block it lands in is the drawn one."""
        pusher = self.sender.chain.contract("DrawPusher", self.pusher)
        key = self.pools[self.label].key
        fn = pusher.functions.push(key, self.clients[self.label].cfg.vault, False, self.target)
        self.sender.submit(f"probe:{self.label}:try:{number}", fn, 800_000, sent_block=number, fee_overrides=self.fees(PUSH_PRIORITY_WEI))

    def _fast(self) -> None:
        if self.state == "arming":
            receipt = self.chain.receipt(self.commit_hash)
            if receipt is None:
                return
            if int(receipt["status"]) != 1:
                self._abort("the commit reverted")
                return
            self.commit_at = int(receipt["blockNumber"])
            number, _ = self._pending()
            if number > self.commit_at + DRAW_MIN - 1:
                self._abort(f"the probe saw the commit only at pending block {number}")
                return
            self._presign()
            self.state = "watching"
            self._save()
            self.log("probe", vault=self.label, state="watching", commitBlock=self.commit_at, pending=number)
        elif self.state == "watching":
            if self.stream is not None and self.stream.fresh:
                return
            number, _ = self._pending()
            with self.lock:
                self._check(number)
        elif self.state == "pushed":
            chain = self.sender.chain
            if chain.w3.eth.block_number <= self.n_star:
                return
            manager = chain.contract("PoolManager", self.manager.address)
            pool_id = self.clients[self.label].cfg.pool_id
            before, _ = chain.slot0(manager, pool_id, block=self.n_star - 1)
            after, _ = chain.slot0(manager, pool_id, block=self.n_star)
            if after == self.target and before != self.target:
                self.state = "holding"
                self._save()
                self.log("probe", vault=self.label, state="holding", drawnBlock=self.n_star, pushBlock=self.n_star)
            else:
                self._abort(f"no pusher call landed in the drawn block {self.n_star}")

    def on_base(self, number: int, parent: bytes) -> None:
        if self.state not in self.FAST_STATES:
            return
        self.hashes[number - 1] = parent
        if self.state != "watching":
            return
        with self.lock:
            if self.state == "watching":
                self._check(number)

    def _check(self, number: int) -> None:
        """`number` is the block being built and its parent's hash is known. Until the draw is known, one pusher call
        goes out for each block; the first block whose parent hash draws it is the drawn block."""
        if self.state != "watching" or number <= self.seen:
            return
        if self.seen and number > self.seen + 1:
            self.log("probe", vault=self.label, state="watching", gap=[self.seen, number])
        self.seen = number
        n = self._drawn(number)
        if n == 0:
            if number > self.commit_at + DRAW_MAX:
                self._abort("no block drawn before the lapse block")
            elif number >= self.commit_at + DRAW_MIN - 2:
                self._try(number)
            return
        self.state, self.n_star = "pushed", n
        self._save()
        self.log("probe", vault=self.label, state="drawn", drawnBlock=n, ref=self.ref, target=self.target)

    def _abort(self, why: str) -> None:
        self.skipped.append([self.label, self.nonce])
        self.log("probe", vault=self.label, state="idle", reason=why)
        self.state, self.label = "idle", None
        self._save()

    def _release(self, why: str) -> None:
        client = self.clients[self.label]
        chain = self.sender.chain
        spot, _ = chain.slot0(chain.contract("PoolManager", self.manager.address), client.cfg.pool_id, block="latest")
        target = self.back_price(self.label) or self.ref
        self.release_hash = None
        if target and target != spot:
            fn = self.router.functions.swap(self.pools[self.label].key, (target < spot, -(10**30), target), (False, False), b"")
            self.release_hash = self.sender.submit(f"probe:{self.label}:release:{self.nonce}", fn, GAS["swap"], fee_overrides=self.fees(PUSH_PRIORITY_WEI))
        self.state = "releasing"
        self._save()
        self.log("probe", vault=self.label, state="releasing", reason=why, target=target, hash=self.release_hash)


class LiveConductor:
    """Real time on a public chain. Each group of roles (one vault's keeper, flow and poker; the tape flow; the book;
    the exits) runs in its own thread every `interval` seconds; the main thread reaps receipts and checks the budget.
    The stop file or the budget floor stops every thread cleanly."""

    SLOW = {"exits": 30.0, "book": 6.0}

    def __init__(self, chain: Chain, senders: list[Sender], groups: dict[str, list], log, interval: float, budget: Budget, deployer_sender: Sender, probe: RedrawProbe | None, stop_flag: Path):
        self.chain = chain
        self.senders = senders
        self.groups = groups
        self.log = log
        self.interval = interval
        self.budget = budget
        self.deployer_sender = deployer_sender
        self.probe = probe
        self.stop_flag = stop_flag
        self.stop = threading.Event()
        self.ticks: dict[str, int] = {}
        self.errors = 0

    def _safe(self, name: str, role, view: View) -> None:
        try:
            role.step(view)
        except NamedRevert as revert:
            self.log("revert", group=name, role=type(role).__name__, name=revert.name)
        except Exception as exc:
            self.errors += 1
            self.log("error", group=name, role=type(role).__name__, error=f"{type(exc).__name__}: {str(exc)[:300]}")

    def _group(self, name: str, roles: list) -> None:
        while not self.stop.is_set():
            began = time.time()
            try:
                block, ts = self.chain.latest_block()
                view = View(block, ts, ts + 2)
                for role in roles:
                    self._safe(name, role, view)
                self.ticks[name] = self.ticks.get(name, 0) + 1
            except Exception as exc:
                self.errors += 1
                self.log("error", group=name, where="tick", error=f"{type(exc).__name__}: {str(exc)[:300]}")
                time.sleep(3)
            self.stop.wait(max(0.2, self.SLOW.get(name, self.interval) - (time.time() - began)))

    def run(self) -> None:
        threads = [threading.Thread(target=self._group, args=(n, r), name=n, daemon=True) for n, r in self.groups.items()]
        for t in threads:
            t.start()
        reason = "stop file"
        while True:
            if self.stop_flag.exists():
                break
            try:
                block, _ = self.chain.latest_block()
                for sender in self.senders:
                    sender.reap(block)
                if not self.budget.check(self.deployer_sender, block):
                    reason = "budget floor"
                    break
            except Exception as exc:
                self.errors += 1
                self.log("error", where="main", error=f"{type(exc).__name__}: {str(exc)[:300]}")
            time.sleep(2)
        self.log("stopping", reason=reason)
        self.stop.set()
        if self.probe is not None:
            self.probe.stop = True
        for t in threads:
            t.join(timeout=60)
        for _ in range(30):
            try:
                block, _ = self.chain.latest_block()
                for sender in self.senders:
                    sender.reap(block)
            except Exception:
                pass
            if not any(s.inflight for s in self.senders):
                break
            time.sleep(2)
        self.log("stopped", ticks=self.ticks, errors=self.errors, inflight=sum(len(s.inflight) for s in self.senders))


def cmd_run(args) -> None:
    state = Path(args.state)
    config = json.loads((state / "config.json").read_text())
    keys = load_keys(args.wallets)
    chain = Chain(args.rpc or config["rpc"])
    log = QuietLogger(state / "bots.log")
    fees = Fees(chain)
    recorder = Recorder(state / "txlist.jsonl")
    stale = 60

    def sender(role: str) -> Sender:
        return Sender(chain, keys[role], state / f"journal_{role}.json", recorder, fees=fees, stale_blocks=stale)

    curator_s, keeper_s, lp_s, deployer_s = sender("curator"), sender("keeper"), sender("lp"), sender("deployer")
    addresses = config["addresses"]
    tape = Tape.load(args.tape, start_day=args.start_day)
    clock_path = state / "clock.json"
    if clock_path.exists():
        anchor = json.loads(clock_path.read_text())
    else:
        anchor = {"chain_anchor": chain.latest_block()[1] + 60, "speed": args.speed, "start_day": args.start_day}
        clock_path.write_text(json.dumps(anchor))
    clock = TapeClock(tape, anchor["chain_anchor"], anchor["speed"])
    gate = PriceGate(TapePrice(clock))
    manager = chain.contract("PoolManager", addresses["manager"])
    router = chain.contract("PoolSwapTest", addresses["router"])
    labels = [l for l in args.vaults.split(",") if l]
    flow_labels = [l for l in args.flow.split(",") if l]
    clients: dict[str, VaultClient] = {}
    pools: dict[str, FlowPool] = {}
    for entry in config["pools"]:
        if entry["label"] not in labels:
            continue
        cfg = pool_cfg(entry)
        clients[cfg.label] = VaultClient(chain, cfg, addresses, keys["curator"].address)
        pools[cfg.label] = FlowPool(cfg.label, cfg.pool_key, cfg.pool_id)
    flow = FlowBot(chain, keeper_s, manager, router, [pools[l] for l in flow_labels if l in pools], clock, log, collapse=True)

    def back_price(label: str) -> int:
        if clients[label].cfg.strategy == "scenario":
            return REST_SQRT
        if label in flow_labels:
            return clock.tape.sqrt_at(clock.tape_ts(chain.latest_block()[1]))
        return 0

    probe = None
    if args.probe:
        _approve_router(chain, lp_s, addresses, router)
        probe = RedrawProbe(Chain(args.probe_rpc), lp_s, curator_s, router, clients, pools, args.probe.split(","), log, fees, back_price, state / "probe.json")
        if args.flashblocks and probe.state != "done":
            probe.stream = FlashStream(args.flashblocks, log, on_base=probe.on_base)
            threading.Thread(target=probe.stream.run, name="flashblocks", daemon=True).start()
        threading.Thread(target=probe.run, name="probe", daemon=True).start()
    hold = probe.holds if probe is not None else None
    scripted: dict[str, ScriptedRounds] = {}
    groups: dict[str, list] = {"tape": [FlowPause(flow, probe) if probe is not None else flow]}
    for label, client in clients.items():
        cfg = client.cfg
        group: list = []
        max_cards = None
        if cfg.strategy == "scenario":
            rounds = scripted[label] = ScriptedRounds(client, state / f"rounds_{label}.json")
            if probe is not None:
                rounds.extra = lambda: probe.state != "done"
            strategy, pool_gate = LiveScenarioStrategy(client, rounds, SCENARIO_SEASON_MARGIN), PriceGate(OwnTick(client))
            group.append(Paused(LiveScenarioFlow(keeper_s, router, client, pools[label], log, settle_before_end=SCENARIO_SETTLE_BEFORE_END, rounds=rounds), label, probe))
        elif cfg.strategy == "reckless":
            strategy, pool_gate = RecklessStrategy(client), PriceGate(OwnTick(client))
            group.append(Paused(RecklessFlow(keeper_s, router, client, pools[label], log, rise=RECKLESS_RISE, drop=RECKLESS_DROP, hold_after=RECKLESS_HOLD_AFTER, heartbeat=RECKLESS_HEARTBEAT), label, probe))
        elif cfg.strategy == "lazy-abandon":
            strategy, pool_gate, max_cards = build_strategy("lazy-abandon"), PriceGate(OwnTick(client)), args.lazy_cards
        else:
            strategy = build_strategy(cfg.strategy, clock=clock) if cfg.strategy == "foresight" else build_strategy(cfg.strategy)
            pool_gate = gate if label in flow_labels else PriceGate(OwnTick(client))
        group.insert(0, Keeper(label, client, strategy, pool_gate, curator_s, log, hold=hold, max_cards=max_cards))
        group.append(Poker({label: client}, keeper_s, keys["keeper"].address, log, sync_every=None))
        groups[label] = group
    if probe is not None:
        probe.eligible = lambda label: label not in scripted or scripted[label].phase() == "done"
    exit_clients = [VaultClient(chain, c.cfg, addresses, keys["curator"].address) for c in clients.values()]
    groups["exits"] = [FiredExit(deployer_s, exit_clients, log)]
    for entry in config.get("outside", []):
        if entry["pool_label"] in clients:
            groups["book"] = [Capped(BookLP(chain, lp_s, entry, addresses, log), chain, addresses, entry, args.book_cards, probe)]
    budget = Budget(
        chain,
        keys,
        floor=args.floor,
        lows={"curator": args.low, "keeper": args.low, "lp": args.low // 2},
        tops={"curator": args.top, "keeper": args.top, "lp": args.top // 2},
        log=log,
    )
    budget.lows["deployer"] = 0
    stop_file = state / "stop"
    stop_file.unlink(missing_ok=True)
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: stop_file.touch())
    log("start", vaults=labels, flow=flow_labels, speed=clock.speed, anchor=clock.chain_anchor, probe=args.probe, pid=os.getpid())
    LiveConductor(chain, [curator_s, keeper_s, lp_s, deployer_s], groups, log, args.interval, budget, deployer_s, probe, stop_file).run()


def _approve_router(chain: Chain, sender: Sender, addresses: dict, router) -> None:
    for name in ("token0", "token1"):
        token = chain.contract("MockERC20", addresses[name])
        if int(token.functions.allowance(sender.key.address, router.address).call()) < MAX_UINT // 2:
            sender.submit(f"approve:router:{name}", token.functions.approve(router.address, MAX_UINT), GAS["approve"])


class FlowPause:
    def __init__(self, flow: FlowBot, probe: RedrawProbe):
        self.flow = flow
        self.probe = probe

    def step(self, view: View) -> None:
        self.flow.paused = {p.label for p in self.flow.pools if self.probe.pauses(p.label)}
        self.flow.step(view)


class Capped:
    """The book stops moving once its seat has `cards` closed races; it still settles a race it opened."""

    def __init__(self, book: BookLP, chain: Chain, addresses: dict, entry: dict, cards: int, probe: "RedrawProbe | None" = None):
        self.probe = probe
        self.book = book
        self.chain = chain
        self.lens = chain.contract("RefereeLens", addresses["lens"])
        self.owner = entry["owner"]
        self.cards = cards

    def step(self, view: View) -> None:
        if self.probe is not None and self.probe.state in RedrawProbe.FAST_STATES:
            return
        count = int(self.chain.call(self.lens.functions.cards(self.owner), block="latest"))
        if count >= self.cards:
            race = self._race()
            if race is None or not (int(race[3]) & 1):
                return
        self.book.step(view)

    def _race(self):
        found = self.book._seat()
        if found is None:
            return None
        return self.chain.call(self.lens.functions.race(self.book.pool_id, found[0]), block="latest")


def cmd_evidence(args) -> None:
    state = Path(args.state)
    config = json.loads((state / "config.json").read_text())
    chain = Chain(args.rpc or config["rpc"])
    events = event_index(chain, config)
    txlist = [json.loads(line) for line in (state / "txlist.jsonl").read_text().splitlines() if line.strip()]
    rows = outcome_rows(config, events, txlist, _drawn_block(state))
    out = {"chain_id": config.get("chain_id"), "deploy_block": config["deploy_block"], "outcomes": [{"outcome": o, "vault": v, "steps": s} for o, v, s in rows], "summary": live_summary(chain, config, events), "events": events}
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(out, indent=1, default=str) + "\n")
    print(json.dumps(sorted({o for o, _, _ in rows}), indent=1))


def _raw_logs(chain: Chain, addresses: list[str], start: int, end: int, step: int = 1000) -> list:
    rows = []
    lo = start
    while lo <= end:
        hi = min(lo + step - 1, end)
        rows.extend(chain.w3.eth.get_logs({"address": [Web3.to_checksum_address(a) for a in addresses], "fromBlock": lo, "toBlock": hi}))
        lo = hi + 1
    return rows


def _decoder(contract) -> dict:
    out = {}
    for item in contract.abi:
        if item.get("type") == "event":
            sig = f"{item['name']}({','.join(i['type'] if not i['type'].startswith('tuple') else _tuple_type(i) for i in item['inputs'])})"
            out[Web3.keccak(text=sig)] = getattr(contract.events, item["name"])()
    return out


def _tuple_type(item: dict) -> str:
    inner = ",".join(c["type"] if not c["type"].startswith("tuple") else _tuple_type(c) for c in item["components"])
    return f"({inner})" + item["type"][len("tuple"):]


def event_index(chain: Chain, config: dict) -> dict:
    start = int(config["deploy_block"])
    end = int(chain.w3.eth.block_number)
    hook_address = config["addresses"]["hook"]
    hook = chain.contract("RefereeHook", hook_address)
    vaults = {p["vault"].lower(): (p["label"], chain.contract("ScoredVault", p["vault"])) for p in config["pools"]}
    owners = {v: label for v, (label, _) in vaults.items()}
    owners.update({o["owner"].lower(): o["label"] for o in config.get("outside", [])})
    hook_events = _decoder(hook)
    vault_events = _decoder(next(iter(vaults.values()))[1])
    out: dict = {"raceClosed": [], "raceOpened": [], "vaults": {label: {} for label, _ in vaults.values()}, "to_block": end}
    wanted = {"Committed", "Executed", "Lapsed", "Redrawn", "PayAccrued", "PayClawedBack", "CuratorFired", "Withdrawn", "Deposited"}
    for label, _ in vaults.values():
        out["vaults"][label] = {name: [] for name in sorted(wanted)}
    for log in _raw_logs(chain, [hook_address, *[p["vault"] for p in config["pools"]]], start, end):
        topic = bytes(log["topics"][0])
        tx = "0x" + bytes(log["transactionHash"]).hex()
        address = log["address"].lower()
        if address == hook_address.lower() and topic in hook_events:
            e = hook_events[topic].process_log(log)
            a = e["args"]
            if e["event"] == "RaceClosed":
                out["raceClosed"].append({
                    "owner": owners.get(a["owner"].lower(), a["owner"]), "verdict": VERDICTS.get(int(a["verdict"]), str(a["verdict"])),
                    "flags": int(a["flags"]), "trade": int(a["trade"]), "cons": int(a["cons"]), "delta": int(a["delta"]),
                    "block": log["blockNumber"], "tx": tx,
                })
            elif e["event"] == "RaceOpened":
                out["raceOpened"].append({
                    "owner": owners.get(a["owner"].lower(), a["owner"]), "flags": int(a["flags"]), "end": int(a["end"]),
                    "block": log["blockNumber"], "tx": tx,
                })
        elif address in vaults and topic in vault_events:
            e = vault_events[topic].process_log(log)
            if e["event"] in wanted:
                args = {k: (v.hex() if isinstance(v, bytes) else v) for k, v in dict(e["args"]).items()}
                out["vaults"][vaults[address][0]][e["event"]].append({"block": log["blockNumber"], "tx": tx, "args": args})
    return out


def live_summary(chain: Chain, config: dict, events: dict) -> dict:
    lens = chain.contract("RefereeLens", config["addresses"]["lens"])
    out = {"vaults": {}, "outside": {}}
    for p in config["pools"]:
        vault = chain.contract("ScoredVault", p["vault"])
        cards = [lens.functions.card(p["vault"], i).call() for i in range(int(lens.functions.cards(p["vault"]).call()))]
        out["vaults"][p["label"]] = {
            "cards": [{"index": i, "verdict": VERDICTS.get(int(c[3]), str(c[3])), "flags": int(c[4]), "trade": int(c[10]), "cons": int(c[11])} for i, c in enumerate(cards)],
            "drawdown": int(vault.functions.drawdown().call()),
            "parked": bool(vault.functions.parked().call()),
            "fired": bool(vault.functions.fired().call()),
        }
    for o in config.get("outside", []):
        cards = [lens.functions.card(o["owner"], i).call() for i in range(int(lens.functions.cards(o["owner"]).call()))]
        out["outside"][o["label"]] = {"cards": [{"index": i, "verdict": VERDICTS.get(int(c[3]), str(c[3])), "flags": int(c[4]), "trade": int(c[10]), "cons": int(c[11])} for i, c in enumerate(cards)]}
    return out


F_LAPSE_FLAG = 32768
F_UNPAID_FLAG = 8192


def outcome_rows(config: dict, events: dict, txlist: list[dict], drawn: int = 0) -> list[tuple[str, str, list[tuple[str, str]]]]:
    """(outcome, vault, [(what, tx hash)]) for each outcome the run produced, earliest first."""
    rows = []
    closed = events["raceClosed"]
    vaults = events["vaults"]

    def closes(owner, verdict=None, lapse=None, unpaid=None):
        out = [c for c in closed if c["owner"] == owner]
        if verdict is not None:
            out = [c for c in out if c["verdict"] == verdict]
        if lapse is not None:
            out = [c for c in out if bool(c["flags"] & F_LAPSE_FLAG) == lapse]
        if unpaid is not None:
            out = [c for c in out if bool(c["flags"] & F_UNPAID_FLAG) == unpaid]
        return out

    def first_before(items, block):
        before = [i for i in items if i["block"] <= block]
        return before[-1] if before else None

    for label, ev in vaults.items():
        for paid in ev["PayAccrued"][:1]:
            win = first_before(closes(label, "win", lapse=False), paid["block"])
            steps = [("race closed, a win", win["tx"])] if win else []
            rows.append(("Paid win", label, steps + [(f"PayAccrued, {paid['args']['fraction'] / 1e16:.4f}% of the vault", paid["tx"])]))
        for claw in ev["PayClawedBack"][:1]:
            loss = first_before(closes(label, "loss", lapse=False), claw["block"])
            steps = [("race closed, a loss", loss["tx"])] if loss else []
            rows.append(("Loss with claw-back", label, steps + [(f"PayClawedBack, {claw['args']['fraction'] / 1e16:.4f}% of the vault", claw["tx"])]))
        for nc in closes(label, "no call", lapse=False)[:1]:
            rows.append(("No call", label, [("race closed, no call", nc["tx"])]))
        lazy = any(p["strategy"] == "lazy-abandon" and vaults[p["label"]]["Lapsed"] for p in config["pools"])
        strategy = next(p["strategy"] for p in config["pools"] if p["label"] == label)
        for lapsed in ev["Lapsed"][:1] if not lazy or strategy == "lazy-abandon" else []:
            card = [c for c in closes(label, lapse=True) if c["block"] >= lapsed["block"]][:1]
            rows.append(("Lapse", label, [("vault.lapse(), Lapsed", lapsed["tx"])] + [("lapse race closed, flagged LAPSE so no gain counts", c["tx"]) for c in card]))
        for redrawn in ev["Redrawn"][:1]:
            push = [r for r in txlist if r["intent"].startswith(f"probe:{label}:try:") and r["status"] == 1 and r["block"] == drawn]
            moved = [e for e in ev["Executed"] if e["block"] > redrawn["block"]][:1]
            steps = [(f"the LP wallet's DrawPusher swaps in the drawn block {drawn}", push[0]["hash"])] if push else []
            steps.append(("vault.redraw(), Redrawn", redrawn["tx"]))
            back = [r for r in txlist if r["intent"].startswith(f"probe:{label}:release") and r["status"] == 1 and r["block"] >= redrawn["block"]][:1]
            steps += [("the LP wallet swaps the price back", r["hash"]) for r in back]
            steps += [("the re-drawn commit moves, Executed", m["tx"]) for m in moved]
            rows.append(("Window refused, re-drawn, then moved", label, steps))
        for fired in ev["CuratorFired"][:1]:
            losses = [c for c in closes(label, "loss", lapse=False) if c["block"] <= fired["block"]]
            exits = [w for w in ev["Withdrawn"] if w["block"] >= fired["block"]][:1]
            steps = [(f"loss {i + 1}, race closed", c["tx"]) for i, c in enumerate(losses)]
            steps.append(("anyone's fire(), CuratorFired", fired["tx"]))
            steps += [("the depositor exits, Withdrawn", w["tx"]) for w in exits]
            rows.append(("Reckless curator fired, depositor exits", label, steps))
    for o in config.get("outside", []):
        cards = closes(o["label"], unpaid=True)
        if cards:
            rows.append(("Outside LP NFT scored, unpaid", o["label"], [(f"race closed, {c['verdict']}, F_UNPAID", c["tx"]) for c in cards[:3]]))
    return rows


def _drawn_block(state: Path) -> int:
    path = state / "probe.json"
    probe = json.loads(path.read_text()) if path.exists() else {}
    return int(probe.get("n_star") or 0) if probe.get("state") == "done" else 0


def cmd_table(args) -> None:
    state = Path(args.state)
    config = json.loads((state / "config.json").read_text())
    data = json.loads(Path(args.outcomes).read_text())
    txlist = [json.loads(line) for line in (state / "txlist.jsonl").read_text().splitlines() if line.strip()]
    explorer = config.get("explorer", "").rstrip("/")
    print("| Outcome | Vault | Transactions |")
    print("|---|---|---|")
    for outcome, label, steps in outcome_rows(config, data["events"], txlist, _drawn_block(state)):
        links = "<br>".join(f"{what}: [`{tx[:10]}…`]({explorer}/tx/{tx})" for what, tx in steps)
        print(f"| {outcome} | `{label}` | {links} |")


def main() -> None:
    parser = argparse.ArgumentParser(prog="referee_bots.live")
    sub = parser.add_subparsers(dest="command", required=True)

    def common(p, rpc=True):
        if rpc:
            p.add_argument("--rpc", required=True)
        p.add_argument("--wallets", required=True)
        p.add_argument("--state", default=str(STATE))

    s = sub.add_parser("setup")
    common(s)
    s.add_argument("--fund-curator", type=int, default=0)
    s.add_argument("--fund-lp", type=int, default=0)
    s.add_argument("--fund-keeper", type=int, default=0)
    s.set_defaults(func=cmd_setup)

    pu = sub.add_parser("pusher")
    common(pu, rpc=False)
    pu.add_argument("--rpc", default="")
    pu.set_defaults(func=cmd_pusher)

    la = sub.add_parser("launch")
    common(la, rpc=False)
    la.add_argument("--rpc", default="")
    la.add_argument("--label", required=True)
    la.add_argument("--display", required=True)
    la.add_argument("--fee", type=int, required=True)
    la.add_argument("--spacing", type=int, default=60)
    la.add_argument("--horizon", type=int, default=TEN_MINUTES)
    la.add_argument("--mark", type=int, default=150)
    la.add_argument("--width", type=int, default=2400)
    la.add_argument("--strategy", default="honest")
    la.add_argument("--seed", type=int, required=True)
    la.add_argument("--depth", type=int, default=DEPTH_MULTIPLE)
    la.add_argument("--web-config", default=str(ROOT / "web" / "config.json"))
    la.set_defaults(func=cmd_launch)

    f = sub.add_parser("fund")
    common(f)
    f.add_argument("--role", required=True, choices=ROLES[1:])
    f.add_argument("--wei", type=int, required=True)
    f.set_defaults(func=cmd_fund)

    b = sub.add_parser("bootstrap")
    common(b)
    b.add_argument("--deploy-log", required=True)
    b.add_argument("--router", required=True)
    b.add_argument("--web-config", default=str(ROOT / "web" / "config.json"))
    b.add_argument("--tape", default=str(DEFAULT_TAPE))
    b.add_argument("--deploy-block", type=int, default=0)
    b.add_argument("--network", default="Unichain Sepolia")
    b.add_argument("--explorer", default="https://unichain-sepolia.blockscout.com")
    b.set_defaults(func=cmd_bootstrap)

    r = sub.add_parser("run")
    common(r, rpc=False)
    r.add_argument("--rpc", default="", help="RPC for reads and sends; defaults to the config's")
    r.add_argument("--probe-rpc", default="https://sepolia.unichain.org", help="RPC with flashblock pending blocks")
    r.add_argument("--flashblocks", default="wss://sepolia-flashblocks.unichain.org/ws", help="flashblocks websocket; empty to poll pending blocks only")
    r.add_argument("--tape", default=str(DEFAULT_TAPE))
    r.add_argument("--start-day", type=float, default=0)
    r.add_argument("--speed", type=float, default=4)
    r.add_argument("--interval", type=float, default=3)
    r.add_argument("--vaults", default="fast,foresight,scenario,reckless,lazy")
    r.add_argument("--flow", default="fast,foresight")
    r.add_argument("--probe", default="scenario,fast")
    r.add_argument("--lazy-cards", type=int, default=1)
    r.add_argument("--book-cards", type=int, default=3)
    r.add_argument("--floor", type=int, required=True)
    r.add_argument("--low", type=int, default=150_000_000_000_000)
    r.add_argument("--top", type=int, default=300_000_000_000_000)
    r.set_defaults(func=cmd_run)

    e = sub.add_parser("evidence")
    e.add_argument("--state", default=str(STATE))
    e.add_argument("--rpc", default="")
    e.add_argument("--out", default=str(ROOT / "evidence" / "live" / "outcomes.json"))
    e.set_defaults(func=cmd_evidence)

    t = sub.add_parser("table")
    t.add_argument("--state", default=str(STATE))
    t.add_argument("--outcomes", default=str(ROOT / "evidence" / "live" / "outcomes.json"))
    t.set_defaults(func=cmd_table)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
