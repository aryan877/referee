from __future__ import annotations

import argparse
import json
from pathlib import Path

from .bootstrap import bootstrap
from .chain import Chain, ROOT
from .report import summarize, write_report
from .runner import load_config, make_bots
from .tape import Tape

DEFAULT_TAPE = ROOT / "evidence" / "tape" / "ethusdc_2026-06_2026-10.bin"
DEMO_DIR = ROOT / ".demo"


def _tape(args) -> Tape:
    return Tape.load(args.tape, start_day=args.start_day, days=args.days)


def cmd_bootstrap(args) -> None:
    chain = Chain(args.rpc)
    config = bootstrap(chain, Path(args.deploy_log), Path(args.config), Path(args.web_config), str(args.tape), args.warp)
    print(json.dumps({"pools": [p["label"] for p in config["pools"]]}))


def cmd_run(args) -> None:
    config = load_config(Path(args.config))
    chain = Chain(config["rpc"])
    chain.set_automine(False)
    bots = make_bots(config, Path(args.state), _tape(args), pace=args.pace, chain=chain)
    stop_flag = Path(args.state) / "stop"
    tail = 2 * 86400

    def stop_when(view) -> bool:
        return bots.clock.finished(view.ts - tail)

    bots.conductor.run(blocks=args.blocks, stop_flag=stop_flag, stop_when=stop_when)
    write_report(bots, Path(args.state))
    bots.log("finished", txs=len(bots.recorder.rows))


def cmd_report(args) -> None:
    config = load_config(Path(args.config))
    chain = Chain(config["rpc"])
    print(json.dumps(summarize(chain, config), indent=2, default=str))


def main() -> None:
    parser = argparse.ArgumentParser(prog="referee_bots")
    sub = parser.add_subparsers(dest="command", required=True)

    boot = sub.add_parser("bootstrap")
    boot.add_argument("--rpc", default="http://127.0.0.1:8545")
    boot.add_argument("--deploy-log", required=True)
    boot.add_argument("--config", default=str(DEMO_DIR / "config.json"))
    boot.add_argument("--web-config", default=str(DEMO_DIR / "web" / "config.json"))
    boot.add_argument("--tape", default=str(DEFAULT_TAPE))
    boot.add_argument("--warp", type=int, default=300)
    boot.set_defaults(func=cmd_bootstrap)

    run = sub.add_parser("run")
    run.add_argument("--config", default=str(DEMO_DIR / "config.json"))
    run.add_argument("--state", default=str(DEMO_DIR / "state"))
    run.add_argument("--tape", default=str(DEFAULT_TAPE))
    run.add_argument("--start-day", type=float, default=0)
    run.add_argument("--days", type=float, default=30)
    run.add_argument("--pace", type=float, default=0.5)
    run.add_argument("--blocks", type=int, default=None)
    run.set_defaults(func=cmd_run)

    rep = sub.add_parser("report")
    rep.add_argument("--config", default=str(DEMO_DIR / "config.json"))
    rep.set_defaults(func=cmd_report)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
