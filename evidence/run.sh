#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TAPE=./evidence/tape/ethusdc_2026-06_2026-10.bin
RDIR=./evidence/results
SEEDS="${SEEDS:-0 1 2 3 4 5 6 7}"
DEPTHS="${DEPTHS:-2 10}"
FORGE="${FORGE:-forge}"
mkdir -p "$RDIR"

run() {
  local kind="$1" depth="$2" seed="$3"
  KIND=$kind DEPTH=$depth SEED=$seed BS=1 W=1200 BAND=480 \
  LABEL="k${kind}_d${depth}_s${seed}" RDIR=$RDIR TAPE=$TAPE FOUNDRY_PROFILE=evidence \
  FOUNDRY_GAS_LIMIT=20000000000 $FORGE test --match-path evidence/harness/PositiveControl.t.sol \
    --match-test test_run > /dev/null
}

for depth in $DEPTHS; do
  for kind in 0 2; do run "$kind" "$depth" 0; done
  for kind in 1 3 4 5 6 7 8; do
    for seed in $SEEDS; do run "$kind" "$depth" "$seed"; done
  done
done

python3 evidence/table.py "$RDIR" > evidence/RESULTS.md
