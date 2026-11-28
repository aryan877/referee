#!/usr/bin/env bash
# Local Anvil for the web app: deploys Referee, runs the repo's bots until a reckless curator is fired, and writes
# public/local-deployment.json. Never touches web/config.json. Stop it with: npm run chain:stop
set -euo pipefail
APP="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$APP/.." && pwd)"
WORK="$APP/.local"
PORT="${LOCAL_PORT:-8645}"
RPC="http://127.0.0.1:$PORT"
PY="$ROOT/bots/.venv/bin/python"
mkdir -p "$WORK"

stop() {
  if [ -e "$WORK/anvil.pid" ]; then
    kill "$(cat "$WORK/anvil.pid")" 2>/dev/null || true
    rm -f "$WORK/anvil.pid" "$WORK/snapshot.json" "$APP/public/local-deployment.json"
    echo "Local chain stopped."
  else
    echo "No local chain recorded."
  fi
}

if [ "${1:-}" = "stop" ]; then
  stop
  exit 0
fi

if [ -e "$WORK/anvil.pid" ] && kill -0 "$(cat "$WORK/anvil.pid")" 2>/dev/null; then
  echo "A local chain is already running at $RPC (pid $(cat "$WORK/anvil.pid")). npm run chain:stop first." >&2
  exit 1
fi

if [ ! -x "$PY" ]; then
  python3 -m venv "$ROOT/bots/.venv"
  "$ROOT/bots/.venv/bin/pip" install -q -r "$ROOT/bots/requirements.txt"
fi

nohup anvil --port "$PORT" --host 127.0.0.1 --gas-limit 60000000 --hardfork cancun --silent > "$WORK/anvil.log" 2>&1 &
echo "$!" > "$WORK/anvil.pid"
for _ in $(seq 1 50); do
  if cast chain-id --rpc-url "$RPC" > /dev/null 2>&1; then break; fi
  sleep 0.2
done

"$PY" "$APP/scripts/local_fixture.py" --rpc "$RPC" --work "$WORK" --forge "${FORGE:-forge}"
echo "Local chain ready at $RPC. Run: npm run dev:local"
