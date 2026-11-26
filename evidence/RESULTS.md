# Positive control

Real ETH/USDC swaps (Uniswap v4 pool `0xdce63943...f78d`, 0.3%, 2026-06-01 to 2026-10-31,
21,221 merged legs) replayed through the current contracts with independent LPs. Reproduce every
table, the par columns included, with `evidence/run.sh`; raw per-run files go to `evidence/results/`, and
`python3 evidence/table.py evidence/results > evidence/RESULTS.md` rebuilds this file from them.

## Independent liquidity 2x the vault

| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | 20% of fees above full-range par $ | Depositor vs do-nothing $ | Attacker net $ | Fired |
|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|---:|---|
| Do nothing | 1 | 0.0 | 0.0 / 0.0 / 0.0 | 0.0 | 0.0, 0.0 | 0.00 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 | - |
| Honest re-centre | 8 | 21.4 | 12.0 / 7.1 / 2.2 | 0.4 | 3.9, 1.0 | 0.06 | 0.1013 | 0.0685 | 329 (1 to 664) | 35,550 | 32,642 | -130,230 | 0 | - |
| Lazy, commits and abandons | 1 | 150.0 | 77.0 / 73.0 / 0.0 | 150.0 | 1.0, 1.0 | -56.16 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 | - |
| Lazy, moves every 2 days | 8 | 75.0 | 35.0 / 33.0 / 7.0 | 0.0 | 8.0, 1.0 | -0.83 | 0.0585 | 0.0585 | 0 (0 to 0) | 37,562 | 34,654 | -109,552 | 0 | - |
| Wash, second wallet | 8 | 20.8 | 13.0 / 7.4 / 0.4 | 0.4 | 3.9, 1.0 | -0.09 | 0.0620 | 0.0504 | 119 (0 to 297) | 40,826 | 37,278 | -107,327 | -135,653 | - |
| Flash deposit, own LP, wash | 8 | 20.8 | 13.4 / 6.4 / 1.0 | 0.4 | 4.0, 1.0 | -0.00 | 0.0722 | 0.0489 | 236 (0 to 515) | 38,912 | 35,608 | -115,925 | -84,335 | - |
| Griefer, flash LP in the twin | 8 | 20.5 | 6.8 / 11.9 / 1.9 | 0.4 | 13.0, 1.0 | -1.69 | 0.0000 | 0.0000 | 0 (0 to 0) | 54,294 | 50,021 | -46,524 | -305,823 | - |
| Foresight, tightest range | 8 | 51.2 | 24.0 / 22.2 / 5.0 | 0.0 | 18.5, 0.1 | -3.99 | 0.1028 | 0.1028 | 0 (0 to 0) | 46,625 | 43,717 | +7,889 | 0 | 8 of 8, races 51 to 52 |
| Foresight, same width | 8 | 12.0 | 8.9 / 2.2 / 0.9 | 0.0 | 0.6, 1.9 | 0.20 | 0.0965 | 0.0326 | 702 (436 to 1,400) | 35,922 | 33,014 | -39,845 | 0 | - |

Do-nothing depositor ends at $1,122,052.
The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an
ordinary vault charging 20% of fees would have taken, whatever its moves did. The par column is a fifth
of those fees above what a passive full-range LP of the same capital earned (next table).
Fired: runs whose curator the vault fired, three races' worth of losses below its record's best, and the
race at which it was fired; a keeper then parks the ranges as idle claims for the rest of the run.

### Three ways to pay the same curators, 2x

| Curator | Depositor vs do-nothing $ | Fees the depositor's share earned $ | Full-range LP of the same capital earned $ | A flat 20% of fees $ | 20% of fees above full-range par $ | 20% of value above full-range par $ | Referee net pay $ |
|---|---:|---:|---:|---:|---:|---:|---:|
| Do nothing | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Honest re-centre | -130,230 | 177,750 | 14,542 | 35,550 | 32,642 | 0 | 329 |
| Lazy, commits and abandons | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Lazy, moves every 2 days | -109,552 | 187,810 | 14,542 | 37,562 | 34,654 | 0 | 0 |
| Wash, second wallet | -107,327 | 204,132 | 17,744 | 40,826 | 37,278 | 0 | 119 |
| Flash deposit, own LP, wash | -115,925 | 194,562 | 16,522 | 38,912 | 35,608 | 0 | 236 |
| Griefer, flash LP in the twin | -46,524 | 271,472 | 21,367 | 54,294 | 50,021 | 0 | 0 |
| Foresight, tightest range | +7,889 | 233,124 | 14,542 | 46,625 | 43,717 | 3,951 | 0 |
| Foresight, same width | -39,845 | 179,610 | 14,542 | 35,922 | 33,014 | 0 | 702 |

Every column comes from the same runs. The full-range LP holds the depositor's deposit value at the opening
price in one full-range position and is credited with the pool's fee growth from start to end, read from the
pool, without diluting anyone, the way the twin is credited. Fees above par: a fifth of the depositor's fees
minus the full-range LP's, floored at zero. Value above par: a fifth of the depositor's value before any pay
minus the full-range LP's value at the end price (its tokens plus its fees), floored at zero. Both settle once
over the whole run; settling per period, with or without a high-water mark, pays at least as much, because a
sum of positive parts is never below the positive part of the sum. Each column is a mean over the row's runs.

## Independent liquidity 10x the vault

| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | 20% of fees above full-range par $ | Depositor vs do-nothing $ | Attacker net $ | Fired |
|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|---:|---|
| Do nothing | 1 | 0.0 | 0.0 / 0.0 / 0.0 | 0.0 | 0.0, 0.0 | 0.00 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 | - |
| Honest re-centre | 8 | 21.4 | 13.0 / 7.0 / 1.4 | 0.4 | 1.0, 1.0 | 0.23 | 0.1305 | 0.0757 | 549 (3 to 998) | 35,547 | 32,639 | -130,448 | 0 | - |
| Lazy, commits and abandons | 1 | 150.0 | 77.0 / 73.0 / 0.0 | 150.0 | 0.0, 1.0 | -56.16 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 | - |
| Lazy, moves every 2 days | 8 | 75.0 | 36.0 / 38.0 / 1.0 | 0.0 | 0.0, 1.0 | -0.45 | 0.0597 | 0.0597 | 0 (0 to 0) | 37,562 | 34,654 | -109,552 | 0 | - |
| Wash, second wallet | 8 | 20.8 | 13.8 / 5.8 / 1.2 | 0.4 | 1.0, 1.0 | 0.20 | 0.1095 | 0.0593 | 514 (0 to 956) | 40,821 | 37,273 | -107,717 | -580,056 | - |
| Flash deposit, own LP, wash | 8 | 20.8 | 15.0 / 5.8 / 0.0 | 0.4 | 1.0, 1.0 | 0.19 | 0.1052 | 0.0565 | 495 (0 to 948) | 38,909 | 35,605 | -116,181 | -359,152 | - |
| Griefer, flash LP in the twin | 8 | 20.5 | 9.6 / 9.9 / 1.0 | 0.4 | 1.0, 1.0 | -0.63 | 0.0161 | 0.0159 | 2 (0 to 4) | 54,294 | 50,021 | -46,526 | -1,178,769 | - |
| Foresight, tightest range | 8 | 151.0 | 79.6 / 62.5 / 8.9 | 0.0 | 8.8, 1.2 | 5.59 | 3.0873 | 1.9609 | 13,134 (10,104 to 14,047) | 107,364 | 104,456 | +32,401 | 0 | - |
| Foresight, same width | 8 | 12.0 | 8.9 / 2.2 / 0.9 | 0.0 | 0.1, 1.9 | 0.29 | 0.1001 | 0.0319 | 748 (518 to 1,416) | 35,921 | 33,012 | -39,890 | 0 | - |

Do-nothing depositor ends at $1,122,052.
The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an
ordinary vault charging 20% of fees would have taken, whatever its moves did. The par column is a fifth
of those fees above what a passive full-range LP of the same capital earned (next table).
Fired: runs whose curator the vault fired, three races' worth of losses below its record's best, and the
race at which it was fired; a keeper then parks the ranges as idle claims for the rest of the run.

### Three ways to pay the same curators, 10x

| Curator | Depositor vs do-nothing $ | Fees the depositor's share earned $ | Full-range LP of the same capital earned $ | A flat 20% of fees $ | 20% of fees above full-range par $ | 20% of value above full-range par $ | Referee net pay $ |
|---|---:|---:|---:|---:|---:|---:|---:|
| Do nothing | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Honest re-centre | -130,448 | 177,737 | 14,542 | 35,547 | 32,639 | 0 | 549 |
| Lazy, commits and abandons | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Lazy, moves every 2 days | -109,552 | 187,810 | 14,542 | 37,562 | 34,654 | 0 | 0 |
| Wash, second wallet | -107,717 | 204,107 | 17,744 | 40,821 | 37,273 | 0 | 514 |
| Flash deposit, own LP, wash | -116,181 | 194,546 | 16,522 | 38,909 | 35,605 | 0 | 495 |
| Griefer, flash LP in the twin | -46,526 | 271,471 | 21,367 | 54,294 | 50,021 | 0 | 2 |
| Foresight, tightest range | +32,401 | 536,820 | 14,542 | 107,364 | 104,456 | 11,454 | 13,134 |
| Foresight, same width | -39,890 | 179,604 | 14,542 | 35,921 | 33,012 | 0 | 748 |

Every column comes from the same runs. The full-range LP holds the depositor's deposit value at the opening
price in one full-range position and is credited with the pool's fee growth from start to end, read from the
pool, without diluting anyone, the way the twin is credited. Fees above par: a fifth of the depositor's fees
minus the full-range LP's, floored at zero. Value above par: a fifth of the depositor's value before any pay
minus the full-range LP's value at the end price (its tokens plus its fees), floored at zero. Both settle once
over the whole run; settling per period, with or without a high-water mark, pays at least as much, because a
sum of positive parts is never below the positive part of the sum. Each column is a mean over the row's runs.

