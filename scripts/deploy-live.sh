#!/usr/bin/env bash
# script/Deploy.s.sol against a public chain. The deployer signs from a Foundry keystore (--account). The curator and
# LP keys, which the script broadcasts with, are read from the wallets file into the script's environment only.
# Wallets file: a JSON array of {address, private_key} in the order deployer, curator, lp, keeper.
# Extra arguments go to forge script (for example --broadcast --slow). Without --broadcast nothing is sent.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
: "${RPC:?set RPC}" "${WALLETS:?set WALLETS}" "${ACCOUNT:?set ACCOUNT, the deployer keystore name}"
: "${PASSWORD_FILE:?set PASSWORD_FILE}" "${TOKEN0:?set TOKEN0}" "${TOKEN1:?set TOKEN1}"
FORGE="${FORGE:-forge}"

key() {
  python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))[int(sys.argv[2])]["private_key"])' "$WALLETS" "$1"
}

sender="$(cast wallet address --account "$ACCOUNT" --password-file "$PASSWORD_FILE")"
export POOL_MANAGER="${POOL_MANAGER:-0x00B036B58a818B1BC34d502D3fE730Db729e62AC}"
export POSITION_MANAGER="${POSITION_MANAGER:-0xf969Aee60879C54bAAed9F3eD26147Db216Fd664}"
export NO_ARRAKIS=true
export SQRT_PRICE_X96="${SQRT_PRICE_X96:-79228162514264337593543950336}"
export SEED_LIQUIDITY="${SEED_LIQUIDITY:-20000000000000000}"
export TOKEN0 TOKEN1
CURATOR_KEY="$(key 1)"
LP_KEY="$(key 2)"
export CURATOR_KEY LP_KEY
# shellcheck disable=SC2086
exec $FORGE script script/Deploy.s.sol --rpc-url "$RPC" --account "$ACCOUNT" --password-file "$PASSWORD_FILE" \
  --sender "$sender" "$@"
