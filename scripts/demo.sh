#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DEMO="$ROOT/.demo"
trap 'echo "Demo failed. See $DEMO/*.log, then run scripts/stop.sh" >&2' ERR
PORT="${ANVIL_PORT:-8545}"
WEB_PORT="${WEB_PORT:-8080}"
DAYS="${DEMO_DAYS:-40}"
WARP="${DEMO_WARP:-300}"
PACE="${DEMO_PACE:-0.5}"
FORGE="${FORGE:-forge}"
WRAP="${WRAP:-}"
PY="$ROOT/bots/.venv/bin/python"

mkdir -p "$DEMO"
if [ -e "$DEMO/pids" ]; then
  echo "A demo is already recorded in $DEMO/pids; run scripts/stop.sh first" >&2
  exit 1
fi
if [ ! -x "$PY" ]; then
  python3 -m venv "$ROOT/bots/.venv"
  "$ROOT/bots/.venv/bin/pip" install -q -r "$ROOT/bots/requirements.txt"
fi

STATE="$DEMO/state-$(date +%s)"
mkdir -p "$STATE"
: > "$DEMO/pids"

run_bg() {
  local name="$1"; shift
  # shellcheck disable=SC2086
  nohup $WRAP "$@" > "$DEMO/$name.log" 2>&1 &
  echo "$!" >> "$DEMO/pids"
}

run_bg anvil anvil --port "$PORT" --host 127.0.0.1 --gas-limit 60000000 --hardfork cancun --silent

for _ in $(seq 1 50); do
  if cast chain-id --rpc-url "http://127.0.0.1:$PORT" > /dev/null 2>&1; then break; fi
  sleep 0.2
done

$FORGE build --skip test > "$DEMO/build.log" 2>&1
SEED_LIQUIDITY=20000000000000000 $FORGE script script/Deploy.s.sol \
  --rpc-url "http://127.0.0.1:$PORT" --broadcast \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 \
  --sender 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266 > "$DEMO/deploy.log" 2>&1

mkdir -p "$DEMO/web"
cp "$ROOT/web/index.html" "$DEMO/web/index.html"
PYTHONPATH="$ROOT/bots" "$PY" -m referee_bots bootstrap \
  --rpc "http://127.0.0.1:$PORT" --deploy-log "$DEMO/deploy.log" --warp "$WARP" --web-config "$DEMO/web/config.json"

PYTHONPATH="$ROOT/bots" \
  run_bg bots "$PY" -m referee_bots run --state "$STATE" --days "$DAYS" --pace "$PACE"

nohup python3 -m http.server "$WEB_PORT" --bind 127.0.0.1 --directory "$DEMO/web" > "$DEMO/web.log" 2>&1 &
echo "$!" >> "$DEMO/pids"

echo "Referee demo running."
echo "Page:   http://127.0.0.1:$WEB_PORT/"
echo "Chain:  http://127.0.0.1:$PORT"
echo "Logs:   $DEMO/bots.log"
echo "Stop:   scripts/stop.sh"
