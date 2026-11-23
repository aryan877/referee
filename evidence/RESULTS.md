# Positive control

Real ETH/USDC swaps (Uniswap v4 pool `0xdce63943...f78d`, 0.3%, 2026-06-01 to 2026-10-31,
21,221 merged legs) replayed through the current contracts with independent LPs. Reproduce with
`evidence/run.sh`; raw per-run files go to `evidence/results/`.

## Independent liquidity 2x the vault

| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | Depositor vs do-nothing $ | Attacker net $ |
|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|
| Do nothing | 1 | 0.0 | 0.0 / 0.0 / 0.0 | 0.0 | 0.0, 0.0 | 0.00 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | +0 | 0 |
| Honest re-centre | 8 | 21.4 | 11.8 / 7.1 / 2.5 | 0.6 | 3.8, 1.0 | -0.58 | 0.0804 | 0.0607 | 198 (0 to 546) | 35,645 | -131,946 | 0 |
| Lazy, commits and abandons | 1 | 150.0 | 77.0 / 73.0 / 0.0 | 150.0 | 1.0, 1.0 | -56.16 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | +0 | 0 |
| Lazy, moves every 2 days | 8 | 75.0 | 35.0 / 33.0 / 7.0 | 0.0 | 8.0, 1.0 | -0.83 | 0.0585 | 0.0585 | 0 (0 to 0) | 37,563 | -109,548 | 0 |
| Wash, second wallet | 8 | 21.1 | 12.8 / 7.9 / 0.5 | 0.6 | 3.9, 1.0 | -0.75 | 0.0423 | 0.0359 | 66 (0 to 294) | 41,025 | -108,356 | -152,565 |
| Flash deposit, own LP, wash | 8 | 21.1 | 12.9 / 7.8 / 0.5 | 0.6 | 3.9, 1.0 | -0.67 | 0.0592 | 0.0478 | 117 (0 to 462) | 30,889 | -109,076 | -150,495 |
| Griefer, flash LP in the twin | 8 | 21.0 | 5.6 / 13.9 / 1.5 | 0.6 | 13.5, 1.0 | -2.40 | 0.0000 | 0.0000 | 0 (0 to 0) | 55,119 | -44,416 | -318,341 |
| Foresight, tightest range | 8 | 151.0 | 67.6 / 71.2 / 12.1 | 0.0 | 57.4, 1.6 | -9.10 | 0.1007 | 0.1007 | 0 (0 to 0) | 107,998 | +45,183 | 0 |
| Foresight, same width | 8 | 12.8 | 9.6 / 2.4 / 0.8 | 0.1 | 1.1, 2.2 | -0.18 | 0.0886 | 0.0300 | 641 (125 to 1,415) | 35,615 | -50,067 | 0 |

Do-nothing depositor ends at $1,122,052.
The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an
ordinary vault charging 20% of fees would have taken, whatever its moves did.

## Independent liquidity 10x the vault

| Curator | Runs | Races | W / L / no-call | Lapses | Thin steps, mark flag | Series % | Minted % | Clawed % | Net pay $ (range) | A flat 20% of fees $ | Depositor vs do-nothing $ | Attacker net $ |
|---|---:|---:|---|---:|---|---:|---:|---:|---|---:|---:|---:|
| Do nothing | 1 | 0.0 | 0.0 / 0.0 / 0.0 | 0.0 | 0.0, 0.0 | 0.00 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | +0 | 0 |
| Honest re-centre | 8 | 21.4 | 12.8 / 7.2 / 1.4 | 0.6 | 1.0, 1.0 | -0.41 | 0.1051 | 0.0700 | 352 (0 to 901) | 35,640 | -132,098 | 0 |
| Lazy, commits and abandons | 1 | 150.0 | 77.0 / 73.0 / 0.0 | 150.0 | 0.0, 1.0 | -56.16 | 0.0000 | 0.0000 | 0 (0 to 0) | 12,084 | +0 | 0 |
| Lazy, moves every 2 days | 8 | 75.0 | 36.0 / 38.0 / 1.0 | 0.0 | 0.0, 1.0 | -0.45 | 0.0598 | 0.0598 | 0 (0 to 0) | 37,563 | -109,548 | 0 |
| Wash, second wallet | 8 | 21.1 | 13.2 / 6.5 / 1.4 | 0.6 | 0.6, 1.0 | -0.46 | 0.0797 | 0.0509 | 295 (0 to 952) | 41,016 | -108,583 | -663,052 |
| Flash deposit, own LP, wash | 8 | 21.1 | 14.1 / 6.5 / 0.5 | 0.6 | 0.6, 1.0 | -0.48 | 0.0819 | 0.0544 | 282 (0 to 912) | 30,883 | -109,240 | -655,483 |
| Griefer, flash LP in the twin | 8 | 21.0 | 7.9 / 12.0 / 1.1 | 0.6 | 0.9, 1.0 | -1.47 | 0.0041 | 0.0040 | 1 (0 to 4) | 55,119 | -44,417 | -1,228,428 |
| Foresight, tightest range | 8 | 151.0 | 79.5 / 62.8 / 8.8 | 0.0 | 8.0, 1.6 | 4.76 | 2.7450 | 1.7863 | 11,193 (8,521 to 13,976) | 106,973 | +34,101 | 0 |
| Foresight, same width | 8 | 12.8 | 9.6 / 2.4 / 0.8 | 0.1 | 0.1, 2.2 | -0.08 | 0.0921 | 0.0295 | 685 (147 to 1,434) | 35,614 | -50,110 | 0 |

Do-nothing depositor ends at $1,122,052.
The flat-fee column is a fifth of the LP fees the depositor's share earned in the same runs: what an
ordinary vault charging 20% of fees would have taken, whatever its moves did.

