# Testing

## Layout

| Directory | What is there |
|---|---|
| `test/unit` | Pure logic: credit bounds, the score, range math, sizes; a tail's piece against the replayed steps inside it (`TailPieces`) |
| `test/hook` | The hook's swaps, races, flags, enrolment and gas; fee growth inside against the PoolManager's own, and the real arm against what a poke of the position pays (`FeeGrowthInside`); outside owners' PositionManager NFTs scored against a locally deployed PositionManager (`OpenScoring`, `PositionAdapter`) |
| `test/vault` | The vault: deposits and exits, the draw window, the queued fresh draw for a window the price refused (`QueuedDraw`), pay, deployment |
| `test/attack` | One file per named attack: the free mark, the held and boundary pushes, the alternating drain, the empty-pool push, the gain veto, a push across the race's end (`HorizonPush`), dust that turns swaps into tails (`DustTail`), a bad launch range, forced lapses and re-draws, flash flows, deposits and exits held around a move (`HeldFlows`), a deposit sandwiched in its own block (`DepositSandwich`), the 88-config attack grid |
| `test/differential` | The twin against a real LP in a hookless mirror pool, wei for wei; the real arm against the vault's net asset value; a shadow fixture |
| `test/invariant` | Ten named invariants over a stateful handler, which also moves, transfers and enrols an outside owner's NFTs and pushes a window to re-draw it; an armed lapse block always follows the commit |
| `test/fork` | The hook reading a live Arrakis module on a pinned mainnet fork |
| `test/symbolic` | Halmos proofs on the deployed libraries |
| `test/mutants` | The planted-mutant table and its runner |

## Commands

```sh
forge build
forge test
```

A cold via-IR build is heavy. Every test file at once needs more than 6 GB of memory, and so does one of the larger test directories on its own. The largest single test file needs about 4.9 GB. On a small machine build one file at a time, which took about 45 minutes on a laptop, and `forge test` then runs from the cache:

```sh
for f in test/*/*.t.sol; do forge build "$f"; done
```

The fork suite needs `ETH_RPC_URL`:

```sh
forge test --match-path 'test/fork/*' --fork-url "$ETH_RPC_URL" --fork-block-number 26300541
```

Deeper fuzz and invariant campaigns run under the `deep` profile:

```sh
FOUNDRY_PROFILE=deep forge test --match-path 'test/invariant/*'
```

Halmos runs the symbolic proofs (the widths are bounded, see the specs). Needs zsh, Halmos, cvc5 and bitwuzla.

```sh
test/symbolic/run.sh
```

Planted mutants change one critical line of `src/`, run its named test and restore the file:

```sh
python3 -I test/mutants/run.py
```

The keeper and the bots have unit tests of their own (`scripts/demo.sh` or `scripts/e2e.sh` creates `bots/.venv` on first run):

```sh
bots/.venv/bin/python -m unittest discover -s bots/tests -p 'test_*.py'
```

## Results on the final code

| Check | Result |
|---|---|
| Whole run, via-IR | 702 pass, 0 fail (646 unit, 46 fuzz, 10 invariant), every non-fork test file compiled and run on its own; fork suite run separately |
| Fuzz, default | 64 runs per property; `deep` profile about 2,050 runs per property, all pass |
| Invariants | 10 named properties: default 64 runs x 64 calls; `deep` 256 runs x 128 calls, all pass |
| Fork, block 26,300,541 | 7 of 7 pass |
| Halmos | 6 of 6 proofs pass, bounded widths (see the specs) |
| Planted mutants | 283 of 283 killed. The cons floor in the fast path and the replay (`credit.cons < real - credit.excess`) has no row: with every step scored at the vault's size at the move and no other liquidity at the step, the stricter credit is already at least the real fee less the excess, so removing the floor changes nothing |
| Bot unit tests | 58 pass |
| End-to-end, 14 days | 7 of 7 pass on the final code (seeds 0 to 5, seed 0 twice with the same digest), each with one window refused, re-drawn and then moved, and the outside NFT owner scored (`outside_scored`); `evidence/e2e/RESULTS.md` |

## Gas (via-IR, overhead over an identical hookless swap, gas measured inside the test)

| Swap | Overhead |
|---|---:|
| A pool with no owner position, first swap of a block | 18,899 |
| Up to three one-range races, up to 4 crossings | 234,861 worst in that test |
| Up to three two-range races, up to 4 crossings | 376,118 worst in that test |
| Three two-range races, latches, three scaled seats, 4 crossings | 451,029 |
| Exact replay of 8 steps x 3 owners x 2 twin ranges | 500,753 |
| Past the replay cap: the same one-offs, `F_APPROX` on 3 seats | 604,512 |
| A lapse, the checkpoint, 4 latches, three scaled seats, `F_APPROX` | 606,333 |
| A lapse, the checkpoint, 4 latches, 8 replayed steps x 3 owners and a tail (the worst under 650,000) | 622,699 |
| A tail through 10 / 20 / 30 ticks of dust, three two-range races | 601,580 / 673,659 / 788,507 |
| A tail that cuts a piece at each of 10 / 20 / 30 ticks, three two-range races (24 cuts at most) | 841,064 / 1,341,650 / 1,689,152 |
| One outside NFT owner racing, over the same swap with it idle or not enrolled | 31,125 (idle: 0) |

The published bound in `RefereeLens.maxSwapOverhead` is 650,000, plus `RefereeLens.tailTickOverhead`, 60,000, for each
initialized tick a swap crosses. `test_gasCap_everySwapFitsPublishedBound` and the `..._runsAtTheBound` tests run each
worst case at hookless + 650,000, and `test_gas_aLongTail_growsWithTheTicksItCrosses` holds the long tails to the bound
with their ticks. The short-window latch of `F_MARK` adds about 2,000 gas to a swap that runs due events.

Against 89cc043: every swap with a racing seat reads each of its ranges' two boundary ticks' fee growth outside, cold,
so a swap that crosses nothing costs 3,616 more with one one-range race, 9,896 with three, 6,119 with one two-range
race and 17,407 with three; a swap with no racing seat costs the same. A swap that crosses ticks also reads them again
after the swap for the exact real fee: 27,431 more at worst with three one-range races, 42,564 with three two-range
races, 43,146 over eight exact steps. A tail is now walked tick by tick and credited piece by piece instead of over at
most nine price intervals: the tail swaps above cost 58,082 to 150,326 more, and a tail grows with the ticks it walks.

Other calls: `execute` opening a race 438,259, `commit` 45,845, `deposit` 192,338 (19,907 more than before: it reads the block's opening price from the ring), `deposit` mid-race 274,915, `withdraw` 51,376, `redraw` reading a full ring 92,291, a pool launch 1,757,189.

## Runtime sizes (bytes, EIP-170 limit 24,576)

| Contract | Bytes |
|---|---:|
| `RefereeHook` | 22,061 |
| `ScoredVault` | 20,015 |
| `VaultPlanner` | 13,162 |
| `RaceLib` | 12,145 |
| `RefereeReplay` | 14,755 |
| `RefereeReader` | 8,175 |
| `ScoreLib` | 5,673 |
| `RefereeLens` | 4,754 |
| `VaultFactory` | 3,405 |
| `PositionAdapter` | 2,985 |
| `ArrakisAdapter` | 2,613 |

## End-to-end run

`scripts/e2e.sh --seeds "0 1 2 3" --days 14 --jobs 4` starts one Anvil per seed, deploys, launches the vaults, runs the keeper and the flow bot, restarts the keeper halfway and asserts at least one win paid, one loss clawed back, one no-call, one lapse, a gate skip on a pushed price, a window the price refused, re-drawn by the keeper and then moved (a probe pushes the first drawn window it can reach past the guards, before the keeper's move in the drawn block, holds it there to the window's last block and swaps back after the re-draw), and an outside owner's PositionManager NFTs scored, unpaid, over at least one seasoned race (a third-party LP bot re-centres them about every other day through an operator contract). Each result carries a digest of every transaction's block, status and gas and every card's verdict, flags and scores; `evidence/e2e/RESULTS.md` holds the runs.

A seed fixes the whole run:

- the tape window and the genesis timestamp come from the seed;
- deployment blocks are 12 seconds apart and sent in order (`anvil_setBlockTimestampInterval`, `forge script --slow`);
- at most one commit lands per block, so no block needs two draws;
- Anvil puts a fresh random value in every block header, so a block hash cannot be fixed by inputs alone: the harness re-mines the empty block at the commit block + 9 until its hash draws the commit, so every execute window opens at the commit block + 10.

The four outcomes do not depend on what the tape does. A separate pool, `scenario`, gets its own scripted swaps and three rounds, in order: a commit one spacing up with swings of 300 ticks (a no-call: the real arm lands between the twin's trade and conservative credit), a commit to a narrow range with swings of 180 ticks (a win, paid), a commit back to the wide range with the same swings (a loss, clawed back). The lapse comes from the lazy keeper, which commits and never executes.

## Facts measured, not design limits

- A swap with starved gas can drop its own credit from both arms: a gas search in a one-seat world found no gas that starves the replay and lands; a full swap used 790,167 gas and the least gas it landed on was 813,667 (`test/attack/GasStarvedReplay.t.sol`).
- Pay is exact to first order: fractions add while values compound, so alternating gains and losses of x overstate later pay by about 0.2 of the sum of x squared, 0.2% of the vault over 100 pairs of +-1% races (`test_payIsExactAtFirstOrder_fractionsAddWhileValuesCompound_stated`).
- The refusal rates in `docs/SECURITY.md` are from a small simulation model, not a measurement on a real chain (`evidence/refusal_model.py`).
