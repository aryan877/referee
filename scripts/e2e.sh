#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [ ! -x bots/.venv/bin/python ]; then
  python3 -m venv bots/.venv
  bots/.venv/bin/pip install -q -r bots/requirements.txt
fi
exec bots/.venv/bin/python bots/tests/e2e_run.py "$@"
