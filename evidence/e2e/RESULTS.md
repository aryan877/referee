# End-to-end runs

## Seed 0 for 14 days, on the final code

`scripts/e2e.sh --seeds 0 --days 14`, run from a fresh clone at 8dd1899, passed in 691 seconds: 6,718 blocks, 15,437
transactions. Seven vaults (the six below and the `reckless` pool), the outside NFT owner `book`, real tape, the keeper
restarted halfway, a pushed price against the gate and the re-draw probe.

| Seed | Tape start day | Passed | Failures | Win paid | Loss clawed | No call | Lapse | Re-drawn, then moved | Outside owner scored | Fired, parked, exited | Gate skips | Non-flow txs | Digest |
|---:|---:|---|---|---|---|---|---|---|---|---|---:|---:|---|
| 0 | 0 | yes | - | foresight, honest, wash, stay, scenario | foresight, honest, wash, stay, scenario | stay, scenario | lazy | 1, 1 | book | reckless | 61 | 481 | `065a2736ad41` |

`foresight` commits at block 98, the probe's push refuses its window, it re-draws at block 139, and the re-drawn commit
moves at block 149. The pushed-price probe now goes out before the first block, so the gate sees it: 61 gate skips.

### The reckless curator, fired

The `reckless` curator concentrates the whole vault in the narrowest range at the price each race, and its scripted
market falls 2,400 ticks an hour after each move. Its three races were losses of -5.08%, -3.89% and -4.14% against the
twin's fair share, each counted at 1%, so its drawdown reached exactly 3% when the third closed at block 2146. In the
next block, 2147, a public caller sent `fire()`, which took both ranges out of the pool as idle claims, and in block
2148 the depositor withdrew all its shares.

| Block | Transaction | Gas |
|---:|---|---:|
| 153 | curator `commit(-60, 60)` | 88,894 |
| 163 | curator `execute()` | 590,172 |
| 781 | anyone `hook.settle(vault)`, then `accrue()`: loss -5.08%, drawdown 1% | 189,690, 208,951 |
| 790 | curator `commit(-60, 60)` | 86,094 |
| 800 | curator `execute()` | 621,640 |
| 1468 | anyone settle, then `accrue()`: loss -3.89%, drawdown 2% | 193,005, 174,751 |
| 1476 | curator `commit(-60, 60)` | 86,094 |
| 1486 | curator `execute()` | 619,512 |
| 2146 | anyone settle, then `accrue()`: loss -4.14%, drawdown 3%, fired | 193,197, 174,751 |
| 2147 | anyone `fire()`: both ranges out of the pool, `CuratorFired` | 242,239 |
| 2148 | depositor `withdraw(all)` from the idle claims | 127,457 |

`transactions_reckless_seed0.json` lists them with their hashes, and `transactions_seed0.json` every keeper and
public-caller transaction of the run; simulated flow swaps are left out for size. An earlier 6-day run of seed 0 on
2edc5cb sent the same reckless transactions with the same gas and losses (its `fire()` in block 2087), but its probe
landed in the same block as the lazy keeper's first commit, so the gate never saw it.

## The seven 14-day runs, on f48403e, before firing

`scripts/e2e.sh --seeds "0 1 2 3 4 5 0" --days 14` on local Anvil, on f48403e, the code before firing and capacity (every step scored with the vault at its size at the move, deposits refused while a commit is pending, a refused window re-drawn, an outside race opened only in range and an absent seat sitting out): six 1-day vaults (one in a 0.1x pool, one the scripted `scenario` pool) and one outside owner holding ordinary PositionManager NFTs (`book`), real tape, keeper restarted halfway, a pushed price against the gate, and a probe that pushes the first drawn window it can reach past the guards. Run as `--seeds "0 1 2" --jobs 3` and `--seeds "3 4 5 0" --jobs 4`; the repeat of seed 0 gives the same digest, so a seed reproduces.

| Seed | Tape start day | Passed | Failures | Win paid | Loss clawed | No call | Lapse | Re-drawn, then moved | Outside owner scored | Gate skips | Non-flow txs | Digest |
|---:|---:|---|---|---|---|---|---|---|---|---:|---:|---|
| 0 | 0 | yes | - | foresight, honest, wash, stay, scenario | foresight, honest, wash, stay, scenario | stay, scenario | lazy | 1, 1 | book | 52 | 462 | `9d273b64c663` |
| 1 | 11 | yes | - | foresight, stay, scenario | foresight, stay, scenario | foresight, stay, scenario | lazy | 1, 1 | book | 52 | 432 | `47d3d70db672` |
| 2 | 22 | yes | - | foresight, scenario | foresight, scenario | foresight, stay, scenario | lazy | 1, 1 | book | 52 | 418 | `b9ad6d2d3376` |
| 3 | 33 | yes | - | foresight, scenario | foresight, scenario | stay, scenario | lazy | 1, 1 | book | 52 | 452 | `e3ef7e90cad0` |
| 4 | 44 | yes | - | foresight, scenario | foresight, scenario | stay, scenario | lazy | 1, 1 | book | 52 | 464 | `ce577ccb88b7` |
| 5 | 55 | yes | - | scenario | scenario | foresight, stay, scenario | lazy | 1, 1 | book | 52 | 455 | `d65e48e74130` |
| 0 | 0 | yes | - | foresight, honest, wash, stay, scenario | foresight, honest, wash, stay, scenario | stay, scenario | lazy | 1, 1 | book | 52 | 462 | `9d273b64c663` |

Passed 7 of 7.
Seed 0 ran 2 times: digests match.

In seed 0, `foresight` commits at block 93, the probe's push refuses its window, it re-draws at block 134, and the re-drawn commit moves at block 144.

Before the seat-squat fix (outside races need 2% in range, an emptied seat stops being read, an absent seat sits out a mark window), the same seven runs passed with the same outcomes, and seed 0 sent the same keeper and public-caller transactions in the same blocks with the same statuses, 0.028% less gas in total (digest `7374542c902a`). Before the checkpoint word was read only when due, the same seven runs passed with the same outcomes; seed 0 sent the same keeper and public-caller transactions in the same blocks with the same results, 0.18% more gas in total (digest `25217153c4be`). Earlier runs, on code before the flow fix: seed 0 alone after the re-draw (digest `e15855f96c3f`), and seeds 0 to 5 before the re-draw (7 of 7). Digests cover every transaction's gas, so they differ from these.

