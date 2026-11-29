# Testing

## Layout

| Directory | What is there |
|---|---|
| `test/unit` | Pure logic: credit bounds, the score, range math, sizes; a tail's piece against the replayed steps inside it (`TailPieces`) |
| `test/hook` | The hook's swaps, races, flags, enrolment and gas; fee growth inside against the PoolManager's own, and the real arm against what a poke of the position pays (`FeeGrowthInside`); outside owners' PositionManager NFTs scored against a locally deployed PositionManager (`OpenScoring`, `PositionAdapter`) |
| `test/vault` | The vault: deposits and exits, the draw window, the queued fresh draw for a window the price refused (`QueuedDraw`), pay, firing (`RecordCapital`), deployment |
| `test/attack` | One file per named attack: the free mark, the held and boundary pushes, the alternating drain, the empty-pool push, the gain veto, a push across the race's end (`HorizonPush`), dust that turns swaps into tails (`DustTail`), a bad launch range, forced lapses and re-draws, flash flows, deposits and exits held around a move (`HeldFlows`), a deposit sandwiched in its own block (`DepositSandwich`), an outside seat held by liquidity that leaves or never trades (`SeatSquat`), who can and cannot get a curator fired, the price held through a mark window among them (`RecordAttacks`), the 88-config attack grid |
| `test/differential` | The twin against a real LP in a hookless mirror pool, wei for wei; the real arm against the vault's net asset value; a shadow fixture |
| `test/invariant` | Ten named invariants over a stateful handler, which also moves, transfers and enrols an outside owner's NFTs and pushes a window to re-draw it; an armed lapse block always follows the commit. A second handler drives reckless races, deposits, exits and `fire` against the firing rules (`RecordInvariant`) |
| `test/fork` | The hook reading a live Arrakis module on a pinned mainnet fork |
| `test/symbolic` | Halmos proofs on the deployed libraries |
| `test/mutants` | The planted-mutant table and its runner |

## Commands

`foundry.toml` turns on sparse mode, so `forge test --match-path` compiles only the files the matched tests need:

```sh
forge test --match-path test/vault/Vault.t.sol
```

A cold via-IR build of the whole repo is heavy: every test file at once needs more than 14.8 GB of memory. Build one
directory at a time with 16 GB or more, or one file at a time with less; `forge test` then runs everything from the
cache in under a minute:

```sh
for d in unit differential invariant fork hook vault attack; do forge build "test/$d"; done
for f in test/*/*.t.sol; do forge build "$f"; done    # the same, with less memory
forge test
```

Measured from a cold cache on an M4 Pro laptop, each directory on its own, at `FOUNDRY_THREADS=2`:

| Directory | Tests | One file at a time: peak, build | Whole directory: peak, build |
|---|---:|---|---|
| `test/unit` | 32 | 1.3 GB, 87 s | 2.1 GB, 54 s |
| `test/differential` | 12 | 5.3 GB, 228 s | 5.4 GB, 195 s |
| `test/invariant` | 16 | 2.0 GB, 77 s | 2.4 GB, 60 s |
| `test/fork` | 7 | 1.3 GB, 24 s | 1.3 GB, 23 s |
| `test/hook` | 269 | 5.7 GB, 892 s | 10.9 GB, 494 s |
| `test/vault` | 257 | 5.5 GB, 1,211 s | 11.8 GB, 655 s |
| `test/attack` | 174 | 5.8 GB, 970 s | 12.0 GB, 521 s |
| Total | 767 | 5.8 GB, 58 minutes | 12.0 GB, 33 minutes |

CI (`.github/workflows/ci.yml`) runs one job per test directory on GitHub's standard runner (4 vCPUs, 16 GB), with
`FOUNDRY_THREADS=2`. Each job builds its directory one file at a time, so no compile needs more than about 6 GB, then
runs its tests from the cache; the hook job also runs the gas tests with `--isolate`, and the unit and vault jobs print
the size and gas lines. A check job runs `forge fmt --check`, the forbidden-opcode grep and `forge build src script
--sizes`. Every command was run locally exactly as written, with the numbers in the table. The fork job reads block
26,300,541 through the keyless public RPC `https://eth.drpc.org` and is allowed to fail on a rate limit without failing
the run; locally, with no RPC cache, it passed 7 of 7 in 116 seconds.

The fork suite needs an Ethereum mainnet RPC that serves old state in `ETH_RPC_URL`; the keyless public one works:

```sh
export ETH_RPC_URL=https://eth.drpc.org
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
| Whole run, via-IR | 760 pass, 0 fail, 7 skipped (693 unit, 51 fuzz, 16 invariant; the skipped 7 are the fork tests without an RPC), from a fresh clone on ca323d6, built one directory at a time |
| Fuzz, default | 64 runs per property; `deep` profile about 2,050 runs per property, all pass |
| Invariants | 16 named properties: default 64 runs x 64 calls; `deep` 256 runs x 128 calls, all pass |
| Fork, block 26,300,541 | 7 of 7 pass, through the keyless `https://eth.drpc.org` |
| Halmos | 6 of 6 proofs pass, bounded widths (see the specs) |
| Planted mutants | 342 of 342 killed. The 256 rows in the seven `src` files changed since the last complete run on 5bf0fa6 were run again on f6d8f25: 252 killed, and the 4 that survived (M130, M131, M402, M431) were killed on 5a207d4 by new tests. The 86 rows in files unchanged since 5bf0fa6 keep their result from that run; `docs/MUTANTS.md` gives each row's commit. The cons floor in the fast path and the replay (`credit.cons < real - credit.excess`) has no row: with every step scored at the vault's size at the move and no other liquidity at the step, the stricter credit is already at least the real fee less the excess, so removing the floor changes nothing |
| Bot unit tests | 62 pass |
| Web app | 7 Playwright tests on the local Anvil fixture and 11 read-only ones on Unichain Sepolia pass, headless, against the production build (`app/`, `npm run test:e2e:local` and `npm run test:e2e:live`) |
| End-to-end | On the final code, seed 0 for 14 days from a fresh clone passed in 691 seconds: a win paid, a loss clawed back, a no call, a lapse, 61 gate skips, one window refused, re-drawn and then moved, the outside NFT owner scored (`outside_scored`), and the reckless curator fired after three losses, parked by a public `fire()` at block 2147 and exited (`fired`). Earlier, on 67a3e99 before firing, 7 of 7 passed for 14 days, seeds 0 to 5 and seed 0 twice with the same digest; `evidence/e2e/RESULTS.md` |

## Gas (via-IR, overhead over an identical hookless swap)

Two ways to measure. In one test transaction (`forge test`), storage an earlier swap touched stays warm, so later swaps
read it for 100 gas instead of 2,100. With `--isolate` every swap is its own transaction and starts cold, as on chain.
The published bound is set on the second. Before is 69af16a, after is the current code.

| Swap | One transaction, before | after | Each swap its own transaction, before | after |
|---|---:|---:|---:|---:|
| No owner position, first swap of a block | 18,899 | 18,874 | 22,106 | 20,414 |
| No owner position, a later swap in the block | 5,679 | 5,692 | 10,086 | 10,099 |
| One one-range race, first swap of a block | 38,399 | 38,210 | 68,606 | 66,417 |
| Three one-range races, first swap of a block | 63,492 | 63,015 | 141,799 | 139,322 |
| Three two-range races, first swap of a block | 93,457 | 92,401 | 203,697 | 200,641 |
| Three one-range races, up to 4 crossings, worst | 234,861 | 235,258 | 310,601 | 308,998 |
| Three two-range races, up to 4 crossings, worst | 376,118 | 376,233 | 484,258 | 482,373 |
| Exact replay of 8 steps x 3 owners x 2 twin ranges | 500,753 | 506,826 | 560,293 | 572,366 |
| A lapse, the checkpoint, 4 latches, 8 replayed steps x 3 owners | 622,699 | 623,834 | 730,139 | 731,274 |
| Past the replay cap: the same one-offs, `F_APPROX` on 3 seats | 604,512 | 807,762 | 916,556 | 918,102 |
| A lapse, the checkpoint, 4 latches, three scaled seats, `F_APPROX` | 606,333 | 781,293 | 897,188 | 898,733 |
| A tail through 30 ticks of dust, three two-range races | 788,696 | 795,562 | 872,636 | 879,502 |
| A tail that cuts a piece at each of 30 ticks, three two-range races | 1,687,406 | 1,694,268 | 1,771,346 | 1,778,208 |

A tail adds about 9,300 gas a tick of dust and about 42,300 a tick while every tick cuts a piece (24 cuts at most).
One outside NFT owner racing adds 31,142 to a swap in one transaction; an idle or unenrolled one adds nothing
(`test_gas_anIdleBookAddsNothing_aRacingBookAddsItsSeat`). An outside seat whose liquidity falls under half its size at
the move is read by the one swap that finds it, 6,542 gas more in one transaction and 30,642 with that swap its own
transaction, and by no swap after (`test_gas_aGhostSeatCostsTheSwapThatSeesIt_thenNothing`).

The seat-squat fix adds a comparison when a racing outside seat's liquidity has changed since its move: 360 gas on the
three rows above with three scaled seats, each swap its own transaction, and nothing on the others. In this run the
one-transaction figures of the two `F_APPROX` rows, 807,762 and 781,293, are well above the previous table's 604,502
and 606,321, while their isolated figures, on which the bound is set, moved by 360 gas; the previous one-transaction
cells for those two rows did not reproduce.

`RefereeLens.maxSwapOverhead` publishes 1,000,000, and `RefereeLens.tailTickOverhead` 60,000 more for each initialized
tick a swap crosses. Until 8442c0b the bound was 650,000, set on one-transaction gas: with every swap cold, the five
`..._runsAtTheBound` cases ran out of gas at it, on 69af16a too. CI now runs the gas tests with `--isolate`, where
`test_gasCap_everySwapFitsPublishedBound` and the `..._runsAtTheBound` tests run each worst case at hookless + 1,000,000
and `test_gas_aLongTail_growsWithTheTicksItCrosses` holds the long tails to the bound with their ticks.

What changed since 69af16a: the first swap of a block reads the 15-minute checkpoint word only when the header says
it is due, which saves one cold read (about 1,700 to 3,000 gas as measured cold) on most first swaps; the swap that
finds the checkpoint due also runs each open race's event check, about 12,000 more once every 15 minutes with three
races open. The rest is within a few hundred gas of before, from the v4-core library reads.

Other calls, in one transaction: `execute` opening a race 429,964, `commit` 42,078, `deposit` 194,903, `deposit`
mid-race 273,404, `withdraw` 51,472, `fire` parking a fired vault 119,019, `redraw` reading a full ring 84,066, a pool launch 1,757,235.

## Runtime sizes (bytes, EIP-170 limit 24,576)

| Contract | Bytes |
|---|---:|
| `RefereeHook` | 22,302 |
| `ScoredVault` | 21,417 |
| `RefereeReplay` | 14,667 |
| `VaultPlanner` | 13,131 |
| `RaceLib` | 12,574 |
| `RefereeReader` | 8,126 |
| `ScoreLib` | 5,671 |
| `RefereeLens` | 4,520 |
| `VaultFactory` | 3,278 |
| `PositionAdapter` | 2,985 |
| `ArrakisAdapter` | 2,613 |

## End-to-end run

`scripts/e2e.sh --seeds 0 --days 14` (about 12 minutes; `--seeds "0 1 2 3" --jobs 4` runs four at once) builds `src` and `script`, starts one Anvil per seed, deploys, launches the vaults, runs the keeper and the flow bot, restarts the keeper halfway and asserts at least one win paid, one loss clawed back, one no-call, one lapse, a gate skip on a pushed price, a window the price refused, re-drawn by the keeper and then moved (a probe pushes the first drawn window it can reach past the guards, before the keeper's move in the drawn block, holds it there to the window's last block and swaps back after the re-draw), and an outside owner's PositionManager NFTs scored, unpaid, over at least one seasoned race (a third-party LP bot re-centres them about every other day through an operator contract). Each result carries a digest of every transaction's block, status and gas and every card's verdict, flags and scores; `evidence/e2e/RESULTS.md` holds the runs.

A seed fixes the whole run:

- the tape window and the genesis timestamp come from the seed;
- deployment blocks are 12 seconds apart and sent in order (`anvil_setBlockTimestampInterval`, `forge script --slow`);
- at most one commit lands per block, so no block needs two draws;
- Anvil puts a fresh random value in every block header, so a block hash cannot be fixed by inputs alone: the harness re-mines the empty block at the commit block + 9 until its hash draws the commit, so every execute window opens at the commit block + 10.

The four outcomes do not depend on what the tape does. A separate pool, `scenario`, gets its own scripted swaps and three rounds, in order: a commit one spacing up with swings of 300 ticks (a no-call: the real arm lands between the twin's trade and conservative credit), a commit to a narrow range with swings of 180 ticks (a win, paid), a commit back to the wide range with the same swings (a loss, clawed back). The lapse comes from the lazy keeper, which commits and never executes.

A seventh pool, `reckless`, has its own scripted market too. Its curator concentrates the whole vault in the narrowest
range at the price, one spacing each side, every race. Between races the price rests 420 ticks higher each time, inside
one step of the last range, so each move leaves a twin lower down; an hour after each move the price falls 2,400 ticks
and stays there to the close. The narrow range turns all its token1 into token0 at the top of the fall and the twin lower
down, so each race is a loss of over 1% against the twin's fair share and the curator is fired after its third. A public
caller then sends `fire()`, which parks both ranges as idle claims, and the depositor withdraws all its shares. The run
asserts all of it (`fired`): three losses, `CuratorFired`, the vault parked, and a `Withdrawn` after the firing block. The
same roles pointed at a public deployment give the firing transactions in order: three commits, executes and settles,
`fire()`, and the exit.

## Facts measured, not design limits

- A swap with starved gas can drop its own credit from both arms: a gas search in a one-seat world found no gas that starves the replay and lands; a full swap used 790,167 gas and the least gas it landed on was 813,667 (`test/attack/GasStarvedReplay.t.sol`).
- Pay is exact to first order: fractions add while values compound, so alternating gains and losses of x overstate later pay by about 0.2 of the sum of x squared, 0.2% of the vault over 100 pairs of +-1% races (`test_payIsExactAtFirstOrder_fractionsAddWhileValuesCompound_stated`).
- The refusal rates in `docs/SECURITY.md` are from a small simulation model, not a measurement on a real chain (`evidence/refusal_model.py`).
