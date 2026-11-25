# Positive control

Real ETH/USDC swaps (Uniswap v4 pool `0xdce63943...f78d`, 0.3%, 2026-06-01 to 2026-10-31,
21,221 merged legs) replayed through the current contracts with independent LPs. Reproduce every
table, the par columns included, with `evidence/run.sh`; raw per-run files go to `evidence/results/`, and
`python3 evidence/table.py evidence/results > evidence/RESULTS.md` rebuilds this file from them.

## Independent liquidity 2x the vault

| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | 20% of fees above full-range par $ | Depositor vs do-nothing $ | Attacker net $ |
|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|---:|
| Do nothing | 1 | 0.0 | 0.0 / 0.0 / 0.0 | 0.0 | 0.0, 0.0 | 0.00 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 |
| Honest re-centre | 8 | 21.4 | 11.6 / 7.2 / 2.5 | 0.6 | 3.5, 1.0 | -0.49 | 0.0617 | 0.0465 | 153 (0 to 494) | 35,931 | 33,023 | -130,129 | 0 |
| Lazy, commits and abandons | 1 | 150.0 | 77.0 / 73.0 / 0.0 | 150.0 | 1.0, 1.0 | -56.16 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 |
| Lazy, moves every 2 days | 8 | 75.0 | 35.0 / 33.0 / 7.0 | 0.0 | 8.0, 1.0 | -0.83 | 0.0586 | 0.0586 | 0 (0 to 0) | 37,577 | 34,669 | -109,649 | 0 |
| Wash, second wallet | 8 | 21.1 | 12.6 / 8.0 / 0.5 | 0.6 | 3.8, 1.0 | -0.75 | 0.0340 | 0.0286 | 55 (0 to 294) | 41,265 | 37,633 | -107,496 | -150,514 |
| Flash deposit, own LP, wash | 8 | 21.1 | 13.2 / 6.9 / 1.0 | 0.6 | 3.8, 1.0 | -0.67 | 0.0390 | 0.0301 | 91 (0 to 516) | 39,319 | 35,954 | -116,153 | -95,052 |
| Griefer, flash LP in the twin | 8 | 21.0 | 5.6 / 14.0 / 1.4 | 0.6 | 13.2, 1.0 | -2.41 | 0.0000 | 0.0000 | 0 (0 to 0) | 55,382 | 51,024 | -43,462 | -318,172 |
| Foresight, tightest range | 8 | 151.0 | 67.2 / 71.4 / 12.4 | 0.0 | 56.8, 1.6 | -9.24 | 0.1007 | 0.1007 | 0 (0 to 0) | 108,072 | 105,163 | +44,681 | 0 |
| Foresight, same width | 8 | 13.0 | 9.8 / 2.5 / 0.8 | 0.0 | 1.2, 2.0 | 0.10 | 0.0907 | 0.0374 | 576 (434 to 627) | 34,893 | 31,984 | -57,025 | 0 |

Do-nothing depositor ends at $1,122,052.
The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an
ordinary vault charging 20% of fees would have taken, whatever its moves did. The par column is a fifth
of those fees above what a passive full-range LP of the same capital earned (next table).

### Three ways to pay the same curators, 2x

| Curator | Depositor vs do-nothing $ | Fees the depositor's share earned $ | Full-range LP of the same capital earned $ | A flat 20% of fees $ | 20% of fees above full-range par $ | 20% of value above full-range par $ | Referee net pay $ |
|---|---:|---:|---:|---:|---:|---:|---:|
| Do nothing | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Honest re-centre | -130,129 | 179,655 | 14,542 | 35,931 | 33,023 | 0 | 153 |
| Lazy, commits and abandons | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Lazy, moves every 2 days | -109,649 | 187,887 | 14,542 | 37,577 | 34,669 | 0 | 0 |
| Wash, second wallet | -107,496 | 206,327 | 18,160 | 41,265 | 37,633 | 0 | 55 |
| Flash deposit, own LP, wash | -116,153 | 196,593 | 16,823 | 39,319 | 35,954 | 0 | 91 |
| Griefer, flash LP in the twin | -43,462 | 276,908 | 21,790 | 55,382 | 51,024 | 0 | 0 |
| Foresight, tightest range | +44,681 | 540,358 | 14,542 | 108,072 | 105,163 | 11,310 | 0 |
| Foresight, same width | -57,025 | 174,464 | 14,542 | 34,893 | 31,984 | 0 | 576 |

Every column comes from the same runs. The full-range LP holds the depositor's deposit value at the opening
price in one full-range position and is credited with the pool's fee growth from start to end, read from the
pool, without diluting anyone, the way the twin is credited. Fees above par: a fifth of the depositor's fees
minus the full-range LP's, floored at zero. Value above par: a fifth of the depositor's value before any pay
minus the full-range LP's value at the end price (its tokens plus its fees), floored at zero. Both settle once
over the whole run; settling per period, with or without a high-water mark, pays at least as much, because a
sum of positive parts is never below the positive part of the sum. Each column is a mean over the row's runs.

## Independent liquidity 10x the vault

| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | 20% of fees above full-range par $ | Depositor vs do-nothing $ | Attacker net $ |
|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|---:|
| Do nothing | 1 | 0.0 | 0.0 / 0.0 / 0.0 | 0.0 | 0.0, 0.0 | 0.00 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 |
| Honest re-centre | 8 | 21.4 | 12.6 / 7.5 / 1.2 | 0.6 | 1.0, 1.0 | -0.32 | 0.0868 | 0.0580 | 288 (3 to 849) | 35,929 | 33,021 | -130,262 | 0 |
| Lazy, commits and abandons | 1 | 150.0 | 77.0 / 73.0 / 0.0 | 150.0 | 0.0, 1.0 | -56.16 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | 9,175 | +0 | 0 |
| Lazy, moves every 2 days | 8 | 75.0 | 36.0 / 38.0 / 1.0 | 0.0 | 0.0, 1.0 | -0.45 | 0.0598 | 0.0598 | 0 (0 to 0) | 37,577 | 34,669 | -109,649 | 0 |
| Wash, second wallet | 8 | 21.1 | 13.1 / 6.6 / 1.4 | 0.6 | 0.5, 1.0 | -0.45 | 0.0661 | 0.0422 | 245 (0 to 952) | 41,262 | 37,630 | -107,683 | -652,719 |
| Flash deposit, own LP, wash | 8 | 21.1 | 14.5 / 6.6 / 0.0 | 0.6 | 0.6, 1.0 | -0.49 | 0.0622 | 0.0396 | 230 (0 to 949) | 39,317 | 35,952 | -116,291 | -411,678 |
| Griefer, flash LP in the twin | 8 | 21.0 | 7.9 / 12.0 / 1.1 | 0.6 | 0.8, 1.0 | -1.48 | 0.0041 | 0.0040 | 1 (0 to 4) | 55,382 | 51,024 | -43,463 | -1,227,175 |
| Foresight, tightest range | 8 | 151.0 | 78.9 / 63.2 / 8.9 | 0.0 | 8.4, 1.6 | 4.68 | 2.7361 | 1.7951 | 10,986 (9,365 to 13,358) | 107,548 | 104,640 | +33,805 | 0 |
| Foresight, same width | 8 | 13.0 | 9.8 / 2.5 / 0.8 | 0.0 | 0.2, 2.0 | 0.20 | 0.0957 | 0.0373 | 629 (516 to 671) | 34,891 | 31,983 | -57,078 | 0 |

Do-nothing depositor ends at $1,122,052.
The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an
ordinary vault charging 20% of fees would have taken, whatever its moves did. The par column is a fifth
of those fees above what a passive full-range LP of the same capital earned (next table).

### Three ways to pay the same curators, 10x

| Curator | Depositor vs do-nothing $ | Fees the depositor's share earned $ | Full-range LP of the same capital earned $ | A flat 20% of fees $ | 20% of fees above full-range par $ | 20% of value above full-range par $ | Referee net pay $ |
|---|---:|---:|---:|---:|---:|---:|---:|
| Do nothing | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Honest re-centre | -130,262 | 179,646 | 14,542 | 35,929 | 33,021 | 0 | 288 |
| Lazy, commits and abandons | +0 | 60,418 | 14,542 | 12,084 | 9,175 | 2,374 | 0 |
| Lazy, moves every 2 days | -109,649 | 187,887 | 14,542 | 37,577 | 34,669 | 0 | 0 |
| Wash, second wallet | -107,683 | 206,312 | 18,160 | 41,262 | 37,630 | 0 | 245 |
| Flash deposit, own LP, wash | -116,291 | 196,584 | 16,823 | 39,317 | 35,952 | 0 | 230 |
| Griefer, flash LP in the twin | -43,463 | 276,908 | 21,790 | 55,382 | 51,024 | 0 | 1 |
| Foresight, tightest range | +33,805 | 537,739 | 14,542 | 107,548 | 104,640 | 11,310 | 10,986 |
| Foresight, same width | -57,078 | 174,457 | 14,542 | 34,891 | 31,983 | 0 | 629 |

Every column comes from the same runs. The full-range LP holds the depositor's deposit value at the opening
price in one full-range position and is credited with the pool's fee growth from start to end, read from the
pool, without diluting anyone, the way the twin is credited. Fees above par: a fifth of the depositor's fees
minus the full-range LP's, floored at zero. Value above par: a fifth of the depositor's value before any pay
minus the full-range LP's value at the end price (its tokens plus its fees), floored at zero. Both settle once
over the whole run; settling per period, with or without a high-water mark, pays at least as much, because a
sum of positive parts is never below the positive part of the sum. Each column is a mean over the row's runs.

