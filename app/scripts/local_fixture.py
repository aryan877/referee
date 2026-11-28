"""Builds a local Anvil chain for the web app: deploys Referee, runs the repo's bots until a reckless curator is fired,
leaves its fire() for the page to press, adds an idle vault with room for deposits, and writes the app's deployment file."""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

APP = Path(__file__).resolve().parents[1]
ROOT = APP.parent
sys.path.insert(0, str(ROOT / "bots"))

from referee_bots.bootstrap import SEED, bootstrap, launch_extra_vault, pool_id  # noqa: E402
from referee_bots.chain import ANVIL_KEYS, Chain, Key  # noqa: E402
from referee_bots.poker import Poker  # noqa: E402
from referee_bots.runner import load_config, make_bots  # noqa: E402
from referee_bots.tape import Tape  # noqa: E402
from web3 import Web3  # noqa: E402

TAPE = ROOT / "evidence" / "tape" / "ethusdc_2026-06_2026-10.bin"
LABELS = ["fast", "honest", "lazy", "scenario", "reckless"]
MULTICALL3 = "0xcA11bde05977b3631167028862bE2a173976CA11"
IDLE_VAULT = ("idle", 3700, 60, 600, 150, 2400, "idle")
DEPLOYER = "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266"


def log(message: str) -> None:
    print(f"[fixture] {message}", flush=True)


def deploy(rpc: str, forge: list[str], log_path: Path) -> None:
    with log_path.open("w") as f:
        code = subprocess.call(
            forge
            + ["script", "script/Deploy.s.sol", "--rpc-url", rpc, "--broadcast", "--slow", "--private-key", ANVIL_KEYS["deployer"], "--sender", DEPLOYER],
            cwd=ROOT,
            stdout=f,
            stderr=subprocess.STDOUT,
            env={**__import__("os").environ, "SEED_LIQUIDITY": str(SEED)},
        )
    if code != 0:
        raise SystemExit(f"deploy failed, see {log_path}")


def hold_fire_for_the_page() -> None:
    original = Poker._poke

    def poke(self, label, client, view):
        if label == "reckless" and client.fired():
            return
        return original(self, label, client, view)

    Poker._poke = poke


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--rpc", default="http://127.0.0.1:8645")
    parser.add_argument("--work", default=str(APP / ".local"))
    parser.add_argument("--forge", default="forge")
    parser.add_argument("--max-blocks", type=int, default=6000)
    parser.add_argument("--warp", type=int, default=300)
    args = parser.parse_args()

    work = Path(args.work)
    work.mkdir(parents=True, exist_ok=True)
    chain = Chain(args.rpc)
    chain.rpc("anvil_setCode", [MULTICALL3, (APP / "scripts" / "multicall3.hex").read_text().strip()])
    log("deploying contracts")
    deploy(args.rpc, args.forge.split(), work / "deploy.log")
    log("bootstrapping vaults, depth and the outside NFT owner")
    config = bootstrap(chain, work / "deploy.log", work / "config.json", work / "web-config.json", str(TAPE), args.warp, scenario=True)

    curator = Key("curator", ANVIL_KEYS["curator"])
    idle_addr = launch_extra_vault(chain, config["addresses"]["factory"], curator, config["addresses"], IDLE_VAULT)
    name, fee, spacing, horizon, mark, width, strategy = IDLE_VAULT
    key = (config["addresses"]["token0"], config["addresses"]["token1"], fee, spacing, config["addresses"]["hook"])
    pid = pool_id(key)
    idle_entry = {
        "label": name,
        "vault": idle_addr,
        "pool_id": "0x" + pid.hex(),
        "slot0": "0x" + Web3.keccak(pid + (6).to_bytes(32, "big")).hex(),
        "fee": fee,
        "spacing": spacing,
        "horizon": horizon,
        "mark_window": mark,
        "max_width": width,
        "strategy": strategy,
        "display": "Idle, 10-minute races (never moves)",
    }
    log(f"idle vault {idle_addr}")

    hold_fire_for_the_page()
    cfg = load_config(work / "config.json")
    tape = Tape.load(TAPE, start_day=0, days=20)
    state = work / f"state-{int(time.time())}"
    chain.set_automine(False)
    bots = make_bots(cfg, state, tape, pace=0, chain=chain, echo=False, labels=LABELS, pin_draws=True)
    reckless = bots.clients["reckless"]
    fast = bots.clients["fast"]
    began = time.time()
    fired_at = None
    for n in range(args.max_blocks):
        bots.conductor.tick()
        if n % 25 == 0:
            block, _ = chain.latest_block()
            reckless.refresh(block)
            if fired_at is None and reckless.fired():
                fired_at = block
                log(f"reckless curator fired at block {block}, {n} blocks in, {time.time() - began:.0f}s")
            if n % 250 == 0:
                log(f"{n} blocks, {time.time() - began:.0f}s")
        if fired_at is not None:
            block, _ = chain.latest_block()
            fast.refresh(block)
            if fast.race().open:
                break
    for sender in bots.conductor.senders:
        sender.reap()
    chain.set_automine(True)
    chain.rpc("evm_mine", [])
    if fired_at is None:
        raise SystemExit("the reckless curator was not fired within --max-blocks")

    web = json.loads((work / "web-config.json").read_text())
    dep = {
        "network": "Local Anvil",
        "chain_id": 31337,
        "rpc": args.rpc,
        "warp": args.warp,
        "deploy_block": web["deploy_block"],
        "addresses": {**web["addresses"], "multicall3": MULTICALL3},
        "pools": [*web["pools"], idle_entry],
        "outside": web["outside"],
    }
    (APP / "public").mkdir(exist_ok=True)
    (APP / "public" / "local-deployment.json").write_text(json.dumps(dep, indent=2))
    snapshot = chain.rpc("evm_snapshot", [])
    (work / "snapshot.json").write_text(json.dumps({"id": snapshot, "rpc": args.rpc}))
    block, ts = chain.latest_block()
    log(f"ready at block {block}, snapshot {snapshot}, {time.time() - began:.0f}s of bots")


if __name__ == "__main__":
    main()
