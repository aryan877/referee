from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

from .book import BookLP
from .chain import ANVIL_KEYS, Chain, Key
from .client import PoolConfig, VaultClient
from .conductor import Conductor, Logger
from .flow import FlowBot, FlowPool, WashTrader
from .keeper import CommitSlot, Keeper
from .poker import Poker
from .prices import PriceGate, TapePrice
from .scenario import DrawPin, FiredExit, OwnTick, RecklessFlow, RecklessStrategy, ScenarioFlow, ScenarioStrategy
from .sender import Recorder, Sender
from .strategies import build as build_strategy
from .tape import Tape, TapeClock

LEAD_SECONDS = 3600


@dataclass
class Bots:
    conductor: Conductor
    keepers: dict[str, Keeper]
    flow: FlowBot
    poker: Poker
    wash: dict[str, WashTrader]
    books: list[BookLP]
    clock: TapeClock
    recorder: Recorder
    clients: dict[str, VaultClient]
    log: Logger


def load_config(path: Path) -> dict:
    return json.loads(path.read_text())


def pool_cfg(entry: dict) -> PoolConfig:
    return PoolConfig(
        entry["label"],
        entry["vault"],
        bytes.fromhex(entry["pool_id"].removeprefix("0x")),
        tuple(entry["pool_key"]),
        entry["fee"],
        entry["spacing"],
        entry["horizon"],
        entry["mark_window"],
        entry["max_width"],
        entry["strategy"],
    )


def tape_clock(config: dict, tape: Tape, state_dir: Path) -> TapeClock:
    state_path = state_dir / "clock.json"
    if state_path.exists():
        anchor = json.loads(state_path.read_text())["chain_anchor"]
    else:
        chain = Chain(config["rpc"])
        _, ts = chain.latest_block()
        anchor = ts + LEAD_SECONDS
        state_dir.mkdir(parents=True, exist_ok=True)
        state_path.write_text(json.dumps({"chain_anchor": anchor}))
    return TapeClock(tape, anchor)


def make_bots(
    config: dict,
    state_dir: Path,
    tape: Tape,
    pace: float = 0.0,
    chain: Chain | None = None,
    echo: bool = True,
    wash_every: int = 3 * 3600,
    labels: list[str] | None = None,
    pin_draws: bool = False,
) -> Bots:
    chain = chain or Chain(config["rpc"])
    log = Logger(state_dir / "bots.log", echo=echo)
    clock = tape_clock(config, tape, state_dir)
    recorder = Recorder(state_dir / "txlist.jsonl")
    addresses = config["addresses"]
    curator_key = Key("curator", ANVIL_KEYS["curator"])
    flow_key = Key("flow", ANVIL_KEYS["flow"])
    poker_key = Key("poker", ANVIL_KEYS["poker"])
    wash_key = Key("wash", ANVIL_KEYS["wash"])
    depositor_key = Key("depositor", ANVIL_KEYS["depositor"])
    curator_sender = Sender(chain, curator_key, state_dir / "journal_curator.json", recorder)
    flow_sender = Sender(chain, flow_key, state_dir / "journal_flow.json", recorder)
    poker_sender = Sender(chain, poker_key, state_dir / "journal_poker.json", recorder)
    wash_sender = Sender(chain, wash_key, state_dir / "journal_wash.json", recorder)
    depositor_sender = Sender(chain, depositor_key, state_dir / "journal_depositor.json", recorder)
    gate = PriceGate(TapePrice(clock))
    manager = chain.contract("PoolManager", addresses["manager"])
    router = chain.contract("PoolSwapTest", addresses["router"])
    flow_pools = []
    keepers: dict[str, Keeper] = {}
    clients: dict[str, VaultClient] = {}
    washers: dict[str, WashTrader] = {}
    scenario_flows: list = []
    selected = [e for e in config["pools"] if labels is None or e["label"] in labels]
    commit_slot = CommitSlot() if pin_draws else None
    for entry in selected:
        cfg = pool_cfg(entry)
        client = VaultClient(chain, cfg, addresses, curator_key.address)
        clients[cfg.label] = client
        if cfg.strategy == "scenario":
            strategy = ScenarioStrategy(client)
            pool_gate = PriceGate(OwnTick(client))
            scenario_flows.append(ScenarioFlow(flow_sender, router, client, FlowPool(cfg.label, cfg.pool_key, cfg.pool_id), log))
        elif cfg.strategy == "reckless":
            strategy = RecklessStrategy(client)
            pool_gate = PriceGate(OwnTick(client))
            scenario_flows.append(RecklessFlow(flow_sender, router, client, FlowPool(cfg.label, cfg.pool_key, cfg.pool_id), log))
        else:
            strategy = build_strategy(cfg.strategy, clock=clock) if cfg.strategy == "foresight" else build_strategy(cfg.strategy)
            pool_gate = gate
            flow_pools.append(FlowPool(cfg.label, cfg.pool_key, cfg.pool_id))
        keepers[cfg.label] = Keeper(cfg.label, client, strategy, pool_gate, curator_sender, log, commit_slot)
    flow = FlowBot(chain, flow_sender, manager, router, flow_pools, clock, log)
    for entry in selected:
        if entry["strategy"] == "wash":
            cfg = pool_cfg(entry)
            pool = next(p for p in flow_pools if p.label == cfg.label)
            washers[cfg.label] = WashTrader(chain, wash_sender, router, clients[cfg.label], pool, flow, log, every=wash_every)
    poker = Poker(clients, poker_sender, poker_key.address, log)
    books: list[BookLP] = []
    book_senders: list[Sender] = []
    chosen = {e["label"] for e in selected}
    for entry in config.get("outside", []):
        if entry["pool_label"] not in chosen:
            continue
        book_sender = Sender(chain, Key("book", ANVIL_KEYS["book"]), state_dir / f"journal_{entry['label']}.json", recorder)
        book_senders.append(book_sender)
        books.append(BookLP(chain, book_sender, entry, addresses, log))
    exits = FiredExit(depositor_sender, list(clients.values()), log)
    roles: list = [*keepers.values(), flow, *scenario_flows, *washers.values(), poker, exits, *books]
    wait_step = config.get("wait_step", 30)

    def waiting(block: int) -> bool:
        for keeper in keepers.values():
            if keeper.client.cfg.horizon < 86400:
                continue
            keeper.client.refresh(block)
            if keeper.client.commitment().state == 1:
                return True
        return False

    def wake_times(block: int) -> list[int]:
        wakes = []
        if flow.index < len(clock.tape.legs):
            wakes.append(clock.chain_ts(clock.tape.legs[flow.index].tape_ts))
        for client in clients.values():
            client.refresh(block)
            if client.race().open:
                wakes.append(client.race().end)
        return wakes

    conductor = Conductor(
        chain,
        [flow_sender, wash_sender, curator_sender, poker_sender, depositor_sender, *book_senders],
        roles,
        config["warp"],
        wait_step,
        pace,
        log,
        wake_times=wake_times,
        waiting=waiting,
        draw_pin=DrawPin(chain, [k.client for k in keepers.values() if k.strategy.executes]) if pin_draws else None,
    )
    return Bots(conductor, keepers, flow, poker, washers, books, clock, recorder, clients, log)
