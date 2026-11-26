from __future__ import annotations

import argparse
import fcntl
import hashlib
import json
import os
import shlex
import subprocess
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from referee_bots.bootstrap import bootstrap, SEED
from referee_bots.chain import ANVIL_KEYS, Chain, GAS, ROOT
from referee_bots.report import outcomes
from referee_bots.runner import load_config, make_bots
from referee_bots.tape import Tape

TAPE = ROOT / "evidence" / "tape" / "ethusdc_2026-06_2026-10.bin"
WORK = ROOT / ".demo" / "e2e"
DEPLOYER = "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266"
E2E_LABELS = ["foresight", "honest", "lazy", "wash", "stay", "scenario", "reckless"]
E2E_DEPTH = {"stay": 0.1}
BLOCKS_PER_DAY = 420
PUSH_TICKS = 300
REDRAW_LABELS = ("honest", "stay", "foresight")
DEPLOY_SPACING_SECONDS = 12
DEPLOY_LOCK = WORK / ".deploy.lock"


def wrapper(env_name: str) -> list[str]:
    value = os.environ.get(env_name, "")
    return shlex.split(value) if value else []


def run_deploy(rpc: str, log_path: Path) -> None:
    forge = wrapper("FORGE") or ["forge"]
    env = {**os.environ, "SEED_LIQUIDITY": str(SEED)}
    DEPLOY_LOCK.parent.mkdir(parents=True, exist_ok=True)
    with DEPLOY_LOCK.open("w") as lock, log_path.open("w") as f:
        fcntl.flock(lock, fcntl.LOCK_EX)
        code = subprocess.call(
            forge
            + [
                "script",
                "script/Deploy.s.sol",
                "--rpc-url",
                rpc,
                "--broadcast",
                "--slow",
                "--private-key",
                ANVIL_KEYS["deployer"],
                "--sender",
                DEPLOYER,
            ],
            cwd=ROOT,
            stdout=f,
            stderr=subprocess.STDOUT,
            env=env,
        )
    if code != 0:
        raise RuntimeError(f"deploy failed, see {log_path}")


def start_anvil(port: int, timestamp: int, log_path: Path) -> subprocess.Popen:
    cmd = wrapper("WRAP") + [
        "anvil",
        "--port",
        str(port),
        "--host",
        "127.0.0.1",
        "--gas-limit",
        "60000000",
        "--hardfork",
        "cancun",
        "--silent",
        "--timestamp",
        str(timestamp),
    ]
    with log_path.open("w") as f:
        proc = subprocess.Popen(cmd, stdout=f, stderr=subprocess.STDOUT, env=os.environ)
    url = f"http://127.0.0.1:{port}"
    for _ in range(100):
        try:
            chain = Chain(url, errors=None)
            chain.w3.eth.chain_id
            chain.rpc("anvil_setBlockTimestampInterval", [DEPLOY_SPACING_SECONDS])
            return proc
        except Exception:
            time.sleep(0.1)
    raise RuntimeError("anvil did not start")


def stop(proc: subprocess.Popen) -> None:
    children = subprocess.run(["pgrep", "-P", str(proc.pid)], capture_output=True, text=True).stdout.split()
    for child in children:
        subprocess.run(["kill", child], check=False)
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()


def redraws_moved(rows: list[dict]) -> tuple[int, int]:
    ok = [r["intent"].split(":") for r in rows if r["status"] == 1]
    moved = {(p[0], int(p[2])) for p in ok if len(p) == 3 and p[1] == "execute"}
    redrawn = [(p[0], int(p[2]) + 1) for p in ok if len(p) == 3 and p[1] == "redraw"]
    return len(redrawn), sum(1 for k in redrawn if k in moved)


def assertions(found: dict, gate_skips: int, rows: list[dict]) -> list[str]:
    failures = []
    redraws, moved = redraws_moved(rows)
    if redraws == 0:
        failures.append("no window refused by the price queued a fresh draw")
    elif moved < redraws:
        failures.append("a re-drawn commit did not move in its fresh window")
    if not found["win_paid"]:
        failures.append("no win was paid")
    if not found["loss_clawed"]:
        failures.append("no loss was clawed back")
    if not found["no_call"]:
        failures.append("no no-call")
    if not found["lapse"]:
        failures.append("no lapse")
    if not found["outside_scored"]:
        failures.append("no outside NFT position was scored, unpaid, over a seasoned race")
    if "reckless" not in found["fired"]:
        failures.append("the reckless curator was not fired after its losses, parked by anyone and exited")
    if gate_skips == 0:
        failures.append("price gate never skipped a pushed price")
    hashes = [r["hash"] for r in rows]
    if len(hashes) != len(set(hashes)):
        failures.append("duplicate transaction hash")
    intents = [r["intent"] for r in rows]
    if len(intents) != len(set(intents)):
        failures.append("an intent was mined twice")
    return failures


def push_pool(bots, label: str, ticks: int) -> None:
    wash_sender = bots.conductor.senders[1]
    router = bots.flow.router
    pool = next(p for p in bots.flow.pools if p.label == label)
    chain = bots.conductor.chain
    current, _ = chain.slot0(bots.flow.manager, pool.pool_id)
    target = int(current * 1.0001 ** (ticks / 2))
    up = target > current
    fn = router.functions.swap(pool.key, (not up, -(10**30), target), (False, False), b"")
    wash_sender.submit(f"probe:{label}:{ticks}", fn, GAS["swap"])


class RedrawProbe:
    """Holds the price of one drawn window too far from its reference for the execute guards to pass, from the drawn
    block to the window's last block, once. `first` runs before the keepers, so their pending plan sees the push in the
    drawn block, and pushes against the flow bot's next leg so that swap still clears; `step` runs last, so the push
    outlasts the block's other swaps. The keeper must then queue a fresh draw; the probe then swaps back to the reference,
    as an arbitrageur would, and the re-drawn commit must move in its fresh window."""

    def __init__(self, bots, labels: tuple[str, ...]):
        self.clients = [bots.clients[label] for label in labels if label in bots.clients]
        self.pools = {p.label: p for p in bots.flow.pools}
        self.sender = bots.conductor.senders[1]
        self.flow = bots.flow
        self.router = bots.flow.router
        self.manager = bots.flow.manager
        self.chain = bots.conductor.chain
        self.client = None
        self.commit_at = None
        self.ref = None
        self.target = None
        self.done = False
        self.first = _ProbeFirst(self)

    def attach(self, roles: list) -> None:
        roles.insert(0, self.first)
        roles.append(self)

    def _engage(self, view) -> None:
        landing = view.block + 1
        for client in self.clients:
            client.refresh(view.block)
            c = client.commitment()
            if c.state == 1 and c.at + 10 == landing:
                ref, _ = self.chain.slot0(self.manager, self.pools[client.cfg.label].pool_id)
                fee = client.cfg.fee
                a = (2_000_000 + min(fee, 6000)) * (2_000_000 + min(fee // 4, 6000)) * (2_000_000 + 2000)
                d = 4 * 10**12 * 2_000_000
                self.client, self.commit_at, self.ref = client, c.at, ref
                self.target = ref * d // a if self._flow_leg(view) > ref else ref * a // d + 1
                return

    def _flow_leg(self, view) -> int:
        legs = self.flow.clock.tape.legs
        if self.flow.tape_done or self.flow.index >= len(legs):
            return 0
        leg = legs[self.flow.index]
        return leg.sqrt_price if leg.tape_ts <= self.flow.clock.tape_ts(view.next_ts) else 0

    def _live(self, view) -> bool:
        if self.done or self.client is None:
            return False
        self.client.refresh(view.block)
        c = self.client.commitment()
        return c.state == 1 and c.at == self.commit_at

    def _hold(self, view, price: int, tag: str) -> None:
        pool = self.pools[self.client.cfg.label]
        current, _ = self.chain.slot0(self.manager, pool.pool_id, block="pending")
        if current == price:
            return
        up = price > current
        fn = self.router.functions.swap(pool.key, (not up, -(10**30), price), (False, False), b"")
        self.sender.submit(f"hold:{pool.label}:{view.block + 1}{tag}", fn, GAS["swap"])

    def begin(self, view) -> None:
        if self.done:
            return
        if self.client is None:
            self._engage(view)
        if self._live(view) and view.block + 1 == self.commit_at + 10:
            self._hold(view, self.target, ":first")

    def step(self, view) -> None:
        if self.done or self.client is None:
            return
        if self._live(view):
            if view.block + 1 <= self.commit_at + 10 + 29:
                self._hold(view, self.target, "")
            return
        self._hold(view, self.ref, ":release")
        self.done = True


class _ProbeFirst:
    def __init__(self, probe: RedrawProbe):
        self.probe = probe

    def step(self, view) -> None:
        self.probe.begin(view)


def digest(rows: list[dict], summary: dict) -> str:
    cards = {label: v["cards"] for label, v in sorted(summary["vaults"].items())}
    cards.update({f"outside:{label}": v["cards"] for label, v in sorted(summary["outside"].items())})
    stable = [[r["block"], r["intent"], r["status"], r["gas"]] for r in rows]
    return hashlib.sha256(json.dumps([stable, cards], sort_keys=True, default=str).encode()).hexdigest()


def run_seed(seed: int, days: float, warp: int, port: int) -> dict:
    workdir = WORK / f"seed{seed}-{port}-{time.time_ns()}"
    state = workdir / "state"
    state.mkdir(parents=True, exist_ok=True)
    start_day = (seed * 11) % max(1, int(150 - days))
    timestamp = 1_780_000_000 + seed * 1009
    proc = start_anvil(port, timestamp, workdir / "anvil.log")
    url = f"http://127.0.0.1:{port}"
    began = time.time()
    try:
        chain = Chain(url)
        run_deploy(url, workdir / "deploy.log")
        cfg_path = workdir / "config.json"
        web_path = workdir / "web_config.json"
        bootstrap(chain, workdir / "deploy.log", cfg_path, web_path, str(TAPE), warp, depth_overrides=E2E_DEPTH, scenario=True)
        config = load_config(cfg_path)
        config["rpc"] = url
        chain.set_automine(False)
        tape = Tape.load(TAPE, start_day=start_day, days=days)
        bots = make_bots(config, state, tape, pace=0, chain=chain, echo=False, labels=E2E_LABELS, pin_draws=True)
        total_blocks = int(BLOCKS_PER_DAY * (tape.duration() / 86400 + 2))
        probe_label = "lazy"
        probe_block = 0

        def run(n: int, probe: bool) -> None:
            for _ in range(n):
                if probe and bots.conductor.blocks_run == probe_block:
                    push_pool(bots, probe_label, PUSH_TICKS)
                bots.conductor.tick()

        probe = RedrawProbe(bots, REDRAW_LABELS)
        probe.attach(bots.conductor.roles)
        first = total_blocks // 2
        run(first, probe=True)
        ran_first = bots.conductor.blocks_run
        probe_done = probe.done or probe.client is not None
        bots = make_bots(config, state, tape, pace=0, chain=chain, echo=False, labels=E2E_LABELS, pin_draws=True)
        if not probe_done:
            RedrawProbe(bots, REDRAW_LABELS).attach(bots.conductor.roles)
        run(total_blocks - first, probe=False)
        for sender in bots.conductor.senders:
            sender.reap()
        result = outcomes(chain, config)
        rows = bots.recorder.rows
        gate_skips = sum(1 for line in open(state / "bots.log") if '"gate-skip"' in line)
        redraws, redrawn_moved = redraws_moved(rows)
        failures = assertions(result["found"], gate_skips, rows)
        out_path = workdir / "txlist.json"
        out_path.write_text(json.dumps(rows, indent=1))
        non_flow = [r for r in rows if not r["intent"].startswith(("flow", "wash", "probe"))]
        (workdir / "txlist_keeper.json").write_text(json.dumps(non_flow, indent=1))
        (workdir / "summary.json").write_text(json.dumps(result["summary"], indent=1, default=str))
        return {
            "seed": seed,
            "start_day": start_day,
            "days": days,
            "blocks": ran_first + bots.conductor.blocks_run,
            "seconds": round(time.time() - began, 1),
            "found": result["found"],
            "failures": failures,
            "passed": not failures,
            "gate_skips": gate_skips,
            "redraws": redraws,
            "redrawn_moved": redrawn_moved,
            "digest": digest(rows, result["summary"]),
            "txs": len(rows),
            "non_flow_txs": len(non_flow),
            "cards": {k: len(v["cards"]) for k, v in result["summary"]["vaults"].items() if k in E2E_LABELS},
            "workdir": str(workdir),
            "summary": result["summary"],
        }
    finally:
        if not os.environ.get("E2E_KEEP"):
            stop(proc)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--seeds", default="0")
    parser.add_argument("--days", type=float, default=14)
    parser.add_argument("--warp", type=int, default=300)
    parser.add_argument("--base-port", type=int, default=8600)
    parser.add_argument("--jobs", type=int, default=1)
    parser.add_argument("--out", default=str(WORK / "results.json"))
    args = parser.parse_args()
    seeds = [int(s) for s in args.seeds.replace(",", " ").split()]
    results = []
    with ProcessPoolExecutor(max_workers=args.jobs) as pool:
        tasks = [pool.submit(run_seed, seed, args.days, args.warp, args.base_port + i) for i, seed in enumerate(seeds)]
        for task in tasks:
            result = task.result()
            results.append({k: v for k, v in result.items() if k != "summary"})
            print(json.dumps(results[-1]), flush=True)
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text(json.dumps(results, indent=1))
    passed = sum(1 for r in results if r["passed"])
    print(f"passed {passed} of {len(results)}")
    sys.exit(0 if passed == len(results) else 1)


if __name__ == "__main__":
    main()
