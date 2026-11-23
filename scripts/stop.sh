#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PIDS="$ROOT/.demo/pids"
[ -e "$PIDS" ] || { echo "No demo recorded"; exit 0; }

tree() {
  local pid="$1"
  echo "$pid"
  for child in $(pgrep -P "$pid" 2>/dev/null); do
    tree "$child"
  done
}

while read -r pid; do
  [ -n "$pid" ] || continue
  for p in $(tree "$pid"); do
    kill "$p" 2>/dev/null
  done
done < "$PIDS"
mv "$PIDS" "$ROOT/.demo/pids.stopped-$(date +%s)"
echo "Stopped."
