# Positive control

Real ETH/USDC swaps (Uniswap v4 pool `0xdce63943...f78d`, 0.3%, 2026-06-01 to 2026-10-31,
21,221 merged legs) replayed through the current contracts with independent LPs. Reproduce every
table, the par columns included, with `evidence/run.sh`; raw per-run files go to `evidence/results/`, and
`python3 evidence/table.py evidence/results > evidence/RESULTS.md` rebuilds this file from them.

## Independent liquidity 2x the vault

| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | 20% of fees above full-range par $ | Depositor vs do-nothing $ | Attacker net $ | Fired |
|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|---:|---|
| Do nothing | 1 | 0.0 | 0.0 / 0.0 / 0.0 | 0.0 | 0.0, 0.0 | 0.00 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 | - |
| Honest re-centre | 8 | 21.0 | 11.6 / 7.2 / 2.1 | 0.2 | 3.5, 1.0 | -0.20 | 0.1316 | 0.0906 | 412 (0 to 550) | 35,939 | 33,030 | -128,880 | 0 | - |
| Lazy, commits and abandons | 1 | 150.0 | 77.0 / 73.0 / 0.0 | 150.0 | 1.0, 1.0 | -56.16 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 | - |
| Lazy, moves every 2 days | 8 | 75.0 | 35.0 / 33.0 / 7.0 | 0.0 | 8.0, 1.0 | -0.83 | 0.0585 | 0.0585 | 0 (0 to 0) | 37,577 | 34,669 | -109,649 | 0 | - |
| Wash, second wallet | 8 | 20.9 | 12.6 / 8.1 / 0.1 | 0.2 | 3.8, 1.0 | -0.39 | 0.0702 | 0.0605 | 99 (0 to 351) | 41,286 | 37,623 | -104,961 | -155,535 | - |
| Flash deposit, own LP, wash | 8 | 20.9 | 12.9 / 7.0 / 1.0 | 0.2 | 3.8, 1.0 | -0.30 | 0.0797 | 0.0596 | 205 (0 to 573) | 39,356 | 35,973 | -113,657 | -98,030 | - |
| Griefer, flash LP in the twin | 8 | 20.6 | 5.6 / 13.6 / 1.4 | 0.2 | 13.4, 1.0 | -1.92 | 0.0000 | 0.0000 | 0 (0 to 0) | 55,134 | 50,803 | -41,984 | -312,898 | - |
| Foresight, tightest range | 8 | 51.6 | 24.5 / 22.1 / 5.0 | 0.1 | 18.4, 0.6 | -3.96 | 0.1007 | 0.1007 | 0 (0 to 0) | 46,776 | 43,868 | +1,853 | 0 | 8 of 8, races 51 to 55 |
| Foresight, same width | 8 | 11.0 | 8.0 / 2.0 / 1.0 | 0.0 | 0.0, 2.0 | 0.20 | 0.0834 | 0.0271 | 625 (610 to 643) | 37,119 | 34,211 | -22,744 | 0 | - |

Do-nothing depositor ends at $1,122,052.
The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an
ordinary vault charging 20% of fees would have taken, whatever its moves did. The par column is a fifth
of those fees above what a passive full-range LP of the same capital earned (next table).
Fired: runs whose curator the vault fired, three races' worth of losses below its record's best, and the
race at which it was fired; a keeper then parks the ranges as idle claims for the rest of the run.
The harness lifts the deposit cap, since its depositor puts in 99 times the curator's seed: these runs
measure the score, pay and firing, not the cap.

### Three ways to pay the same curators, 2x

| Curator | Depositor vs do-nothing $ | Fees the depositor's share earned $ | Full-range LP of the same capital earned $ | A flat 20% of fees $ | 20% of fees above full-range par $ | 20% of value above full-range par $ | Referee net pay $ |
|---|---:|---:|---:|---:|---:|---:|---:|
| Do nothing | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Honest re-centre | -128,880 | 179,694 | 14,542 | 35,939 | 33,030 | 0 | 412 |
| Lazy, commits and abandons | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Lazy, moves every 2 days | -109,649 | 187,887 | 14,542 | 37,577 | 34,669 | 0 | 0 |
| Wash, second wallet | -104,961 | 206,428 | 18,310 | 41,286 | 37,623 | 0 | 99 |
| Flash deposit, own LP, wash | -113,657 | 196,778 | 16,912 | 39,356 | 35,973 | 0 | 205 |
| Griefer, flash LP in the twin | -41,984 | 275,668 | 21,652 | 55,134 | 50,803 | 0 | 0 |
| Foresight, tightest range | +1,853 | 233,879 | 14,542 | 46,776 | 43,868 | 3,400 | 0 |
| Foresight, same width | -22,744 | 185,595 | 14,542 | 37,119 | 34,211 | 0 | 625 |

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
| Honest re-centre | 8 | 21.0 | 12.6 / 7.5 / 0.9 | 0.2 | 1.0, 1.0 | -0.02 | 0.1653 | 0.0933 | 723 (0 to 917) | 35,935 | 33,027 | -129,188 | 0 | - |
| Lazy, commits and abandons | 1 | 150.0 | 77.0 / 73.0 / 0.0 | 150.0 | 0.0, 1.0 | -56.16 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 | - |
| Lazy, moves every 2 days | 8 | 75.0 | 36.0 / 38.0 / 1.0 | 0.0 | 0.0, 1.0 | -0.45 | 0.0597 | 0.0597 | 0 (0 to 0) | 37,577 | 34,669 | -109,649 | 0 | - |
| Wash, second wallet | 8 | 20.9 | 12.9 / 6.9 / 1.1 | 0.2 | 0.6, 1.0 | -0.08 | 0.1327 | 0.0746 | 597 (0 to 1,012) | 41,280 | 37,618 | -105,454 | -678,562 | - |
| Flash deposit, own LP, wash | 8 | 20.9 | 14.0 / 6.9 / 0.0 | 0.2 | 0.6, 1.0 | -0.11 | 0.1207 | 0.0682 | 535 (0 to 1,008) | 39,352 | 35,970 | -113,983 | -426,998 | - |
| Griefer, flash LP in the twin | 8 | 20.6 | 7.8 / 11.6 / 1.2 | 0.2 | 0.8, 1.0 | -0.97 | 0.0127 | 0.0125 | 2 (0 to 5) | 55,133 | 50,803 | -41,986 | -1,206,230 | - |
| Foresight, tightest range | 8 | 151.0 | 79.6 / 62.8 / 8.6 | 0.1 | 8.6, 1.6 | 4.73 | 2.7384 | 1.7868 | 11,112 (9,864 to 13,877) | 107,535 | 104,627 | +34,093 | 0 | - |
| Foresight, same width | 8 | 11.0 | 8.0 / 2.0 / 1.0 | 0.0 | 0.0, 2.0 | 0.29 | 0.0862 | 0.0259 | 669 (654 to 687) | 37,118 | 34,210 | -22,787 | 0 | - |

Do-nothing depositor ends at $1,122,052.
The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an
ordinary vault charging 20% of fees would have taken, whatever its moves did. The par column is a fifth
of those fees above what a passive full-range LP of the same capital earned (next table).
Fired: runs whose curator the vault fired, three races' worth of losses below its record's best, and the
race at which it was fired; a keeper then parks the ranges as idle claims for the rest of the run.
The harness lifts the deposit cap, since its depositor puts in 99 times the curator's seed: these runs
measure the score, pay and firing, not the cap.

### Three ways to pay the same curators, 10x

| Curator | Depositor vs do-nothing $ | Fees the depositor's share earned $ | Full-range LP of the same capital earned $ | A flat 20% of fees $ | 20% of fees above full-range par $ | 20% of value above full-range par $ | Referee net pay $ |
|---|---:|---:|---:|---:|---:|---:|---:|
| Do nothing | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Honest re-centre | -129,188 | 179,675 | 14,542 | 35,935 | 33,027 | 0 | 723 |
| Lazy, commits and abandons | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Lazy, moves every 2 days | -109,649 | 187,887 | 14,542 | 37,577 | 34,669 | 0 | 0 |
| Wash, second wallet | -105,454 | 206,399 | 18,310 | 41,280 | 37,618 | 0 | 597 |
| Flash deposit, own LP, wash | -113,983 | 196,762 | 16,912 | 39,352 | 35,970 | 0 | 535 |
| Griefer, flash LP in the twin | -41,986 | 275,666 | 21,652 | 55,133 | 50,803 | 0 | 2 |
| Foresight, tightest range | +34,093 | 537,677 | 14,542 | 107,535 | 104,627 | 11,392 | 11,112 |
| Foresight, same width | -22,787 | 185,589 | 14,542 | 37,118 | 34,210 | 0 | 669 |

Every column comes from the same runs. The full-range LP holds the depositor's deposit value at the opening
price in one full-range position and is credited with the pool's fee growth from start to end, read from the
pool, without diluting anyone, the way the twin is credited. Fees above par: a fifth of the depositor's fees
minus the full-range LP's, floored at zero. Value above par: a fifth of the depositor's value before any pay
minus the full-range LP's value at the end price (its tokens plus its fees), floored at zero. Both settle once
over the whole run; settling per period, with or without a high-water mark, pays at least as much, because a
sum of positive parts is never below the positive part of the sum. Each column is a mean over the row's runs.

