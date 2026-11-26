#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [ ! -x bots/.venv/bin/python ]; then
  python3 -m venv bots/.venv
  bots/.venv/bin/pip install -q -r bots/requirements.txt
fi
mkdir -p .demo/e2e
# shellcheck disable=SC2086
${FORGE:-forge} build src script > .demo/e2e/build.log 2>&1 || { echo "forge build src script failed, see .demo/e2e/build.log" >&2; exit 1; }
exec bots/.venv/bin/python bots/tests/e2e_run.py "$@"
