# End-to-end runs

`scripts/e2e.sh --seeds "0 1 2 3 4 5 0" --days 14` on local Anvil, on the final code (every step scored with the vault at its size at the move, deposits refused while a commit is pending, a refused window re-drawn, an outside race opened only in range and an absent seat sitting out): six 1-day vaults (one in a 0.1x pool, one the scripted `scenario` pool) and one outside owner holding ordinary PositionManager NFTs (`book`), real tape, keeper restarted halfway, a pushed price against the gate, and a probe that pushes the first drawn window it can reach past the guards. Run as `--seeds "0 1 2" --jobs 3` and `--seeds "3 4 5 0" --jobs 4`; the repeat of seed 0 gives the same digest, so a seed reproduces.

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

`transactions_seed0.json` lists the keeper and public-caller transactions of seed 0. Simulated flow swaps are left out of it for size.
