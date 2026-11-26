# Architecture

Referee is a Uniswap v4 hook that scores a liquidity manager's moves. Each move starts a **race** between the holding the
manager just left, kept as a **twin**, and the holding it moved to. Both are credited on the same swaps until the race ends
at its horizon H. `ScoredVault` is a reference client that pays its curator from that score.

## Contracts

The code is in three folders. `src/core` is what runs inside a swap and writes a score: the hook, its two read-only
helpers and their libraries. `src/vault` is the reference client that pays from the score. `src/periphery` only reads:
the lens and the two adapters for outside owners. Core imports nothing from the other two.

| Contract | Job | Why it is separate |
|---|---|---|
| `RefereeHook` | The hook (`afterInitialize`, `beforeSwap`, `afterSwap`, `beforeDonate`): watches up to three owners per pool (the vault, and two outside owners read through an adapter), credits each race on the swap's fast path, freezes a race at H, closes it on demand | The single contract the pool calls |
| `RaceLib` | Opening, closing and writing a race and a card | EIP-170 |
| `ScoreLib` | The verdict and each result as a fraction of the larger arm | EIP-170 |
| `CreditMath` | How one pool step's fee splits between the real arm and the twin; shared by the fast path and the replay | One copy of the math; proofs and planted mutants act on the deployed code |
| `RangeMath` | Position amounts, packed ticks, value at a price | Shared |
| `PayMath` | Pay and claw-back arithmetic | Proofs act on the deployed code |
| `DrawLib` | The drawn execution block | Shared by the vault and the planner |
| `Layout` | Storage slots, packed bit offsets, shared constants and the storage helpers | One copy |
| `Transient` | Transient storage by slot number | Solidity 0.8.26, pinned by v4-core, has no `transient` variables |
| `RefereeReplay` | Read-only replay of a crossing swap's steps | EIP-170, and so that a failing replay cannot revert a swap |
| `RefereeReader` | Reads an owner's positions and plans an enrol | EIP-170 |
| `RefereeLens` | Read interface over the packed storage | Keeps views out of the hook |
| `ScoredVault` | Reference vault: one curator, in-kind deposits and exits, commit and drawn window, pay in shares, firing and a deposit cap | The client; its guards and schedules live in `VaultPlanner` |
| `VaultPlanner` | The vault's guards, ranges, vesting and claw-back schedules, and the loss each new card adds to the drawdown; read-only | EIP-170 |
| `VaultFactory` | Deploys vaults from pinned creation code and launches each pool in the same call | Only factory vaults can initialize a pool |
| `ArrakisAdapter` | Lets the hook read an Arrakis module as an outside owner, read-only | Keeps protocol-specific code out of the hook |
| `PositionAdapter` | Lets the hook read an owner's PositionManager NFTs (at most two, one pool) as an outside owner; a PositionManager subscriber that keeps each owner's book | Same |

`RaceLib`, `ScoreLib`, `RefereeReplay`, `RefereeReader` and `VaultPlanner` exist because of EIP-170: the hook and the
vault are close to the 24,576 byte limit without them.

## A race

1. A curator **commits** a range. The vault arms a lapse for a fixed later block, and refuses deposits until the move or
   the lapse block (exits stay open).
2. A **draw** from parent block hashes picks the execution block, 1 in 24 per block, from the commit block + 10 to + 199, which makes the move hard for a curator to time. The window is that block and the next 30 blocks.
3. The curator **executes** inside the window, after several price guards pass. The vault burns everything, mints the committed range, puts the remainder in a side range and calls the hook. The hook opens a race against the holding just left, the twin, value-matched at the move's reference price.
4. Each swap credits the real arm and the twin per opening unit of the holding, with the vault at its size at the move: in
   each step's denominators the vault's live liquidity is replaced by its liquidity at the move, and the step's fee is
   scaled to that pool. Along the same prices a deposit or an exit after the move moves credits, flags and results only
   by rounding: a step whose fee is a few wei can round its THIN test the other way once scaled to the opening size.
   Since deposits are refused from the commit to the move, that size is the capital in the vault at the commit, less
   what left before the move. A lapse is scored at the size of the vault's last move.
5. At H the race **closes** on demand. Both arms are marked at the average price over the race's mark window; the result is a fraction of the larger arm.
6. The vault pays 20% of a gain and claws pay back on a loss. A gain counts only on a win with no blocking flag, and only up to five times the fees the vault really earned in the race less twenty times the twin's credit on its thin steps, valued at the move's centre. A loss counts whole. So pay on a race is at most the fees the vault earned in that race. A twin counts as seasoned only if it was the real arm of a race for a whole horizon: the launch holding never was, so the first move after launch counts no gain.

A commit that is not executed in its window **lapses**: the hook scores a race against the committed range at the 30-minute average price.
The one exception is a window the price refused. A commit queues a fresh draw instead of lapsing only when, from the last
block of its drawn window until its lapse block, the referee's ring of block-open prices shows its reference within 120
ticks of the commit tick and every block of the window after the drawn one opening too far from that reference for the
execute guards to pass at any price in that block; any other commit lapses exactly as today. Anyone may call `redraw()`:
the same offsets and commit tick get a fresh draw from that block, and the hook moves the armed lapse block with it
(`VaultPlanner.refused`, `RefereeHook.rearm`). `ScoredVault.commitPending` is true from the commit, across any fresh draw,
until the move or the lapse block, and deposits are refused while it is true.

## Firing

The vault keeps one number for its curator, `drawdown`: how far the record sits below its best, counted on the vault's
own moves. It is read from the card that moved the series each time the vault accrues.

- A race called a loss adds its loss against the twin's fair share, the card's `trade`, at most 1% of the holding.
- A counted gain takes it back down, never below zero, so wins bank nothing against later losses.
- A lapse and a no call add nothing: a lapse never moves the vault, and a no call is no evidence of a loss.

At 3% the curator is fired, for good. `commit`, `commitFullRange` and `deposit` revert `Fired`; anyone may call `fire()`,
which settles, accrues, then burns both ranges and keeps everything as ERC-6909 claims that no move places again. Every
holder exits with its share of the claims, and unvested pay keeps vesting on its schedule. `withdraw` never reads the
drawdown. The hook is not told and needs no change: every race needs a commit and every commit accrues first, so once
the floor is crossed no race opens again, `sync(vault)` only closes and `settle(vault)` reverts `NotDue`.

## Capacity

A vault takes deposits until its supply reaches its capacity: ten times its launch shares, dead shares included, plus a
hundred for each pay share the curator has earned and kept. `payKept` rises by each pay mint and falls by each claw-back
burn; vesting moves pay from escrow to the curator and leaves it alone. A deposit past the capacity reverts `OverCap`,
exactly at it passes. Nothing else reads it: `withdraw`, `commit`, `execute`, `accrue`, `releasePay` and `fire` are
unchanged by the cap.

## The replay limit and the tail

Every swap credits the real position and the twin. A swap that crosses ticks is replayed step by step by `RefereeReplay`, up to 4 crossings or 8 steps. That is the replay limit. Past it the race is flagged `F_APPROX`, and the rest of that swap, the tail, is walked tick by tick: the replay reads the pool's liquidity at every initialized tick the tail crosses and cuts it into pieces at each racing range's edges and wherever that liquidity moves by more than 2^-16 of its least, a bound that doubles with each such cut. Each piece is credited as a replayed step would be, at its thinnest liquidity where the real position holds at least the twin's and at its deepest where the twin holds more, so a piece never scores the real position above the steps it stands for. On every swap that crosses a tick, the real position's fee is its exact fee, from its ranges' fee growth inside before and after the swap: what a poke of the position would pay, to the wei. So dust liquidity on every tick changes nothing: in the test worlds a paid win keeps its pay and a no call of -0.091% stays a no call, to a hundred-millionth of the holding (`test/attack/DustTail.t.sol`). The flag alone does not block a gain. Dust still costs swappers gas, a few thousand per tick a tail walks ([`docs/SECURITY.md`](docs/SECURITY.md)).

## Outside owners

Seats 1 and 2 of a pool watch outside owners. Each seat records which adapter reads it in one bit of its seat word, so a
swap reads an outside owner's positions under the right PoolManager owner (the owner itself for an Arrakis module, the
PositionManager for NFTs) with no extra storage read.

- Enrolment: `enrol` for an Arrakis module the adapter accepts, `enrolPositions` for an owner's NFTs, called by the owner
  or an operator it approved for all its PositionManager tokens. The owner builds its book by subscribing its NFTs to
  `PositionAdapter`, which only the token's owner or an approved address can do; a transfer unsubscribes, a burn notifies.
- A holding needs 2% of the pool's active liquidity in range at the block's opening tick to enrol, and its new holding
  needs the same 2% in range there to open a race, so a range no swap reaches never races. The NFT adapter
  refuses an owner whose NFTs changed in the current block, so an NFT book cannot meet either with liquidity added and
  removed inside one transaction. The Arrakis adapter has no such check: liquidity added to a module and taken out again
  around `enrol` meets the enrol share (`test_anArrakisModule_meetsTheEnrolShareWithLiquidityAddedThisBlock_stated`).
- A race opens when anyone's `sync` sees the owner's positions changed. The first race after enrolment counts no gain,
  as the first move after launch for a vault. Wins, losses and no calls are written to the owner's card and series with
  `F_UNPAID`; nothing reads them but views.
- A race keeps its seat only while its liquidity stays: the first swap that finds either of its ranges under half its
  size at the move marks the race `F_ABSENT` and `F_HELD`, and no later swap reads that seat. A race closes `F_ABSENT`
  too when under half the liquidity it had in range at the move is in range at its mark. After an `F_ABSENT` race the
  seat opens no race until a mark window past that race's end, whoever holds the seat by then; a `sync` meanwhile
  records the owner's new holding, so the seat is measured on what it holds. The vault's seat is never `F_ABSENT`.
- Seat 0 is the vault's: enrolment offers seats 1 and 2 only, `evict` refuses seat 0, and a larger outside owner displaces
  only the smallest race-free outside seat. An outside seat whose positions hold no liquidity can be evicted once its
  race has closed.

## The price rules

There are four checks on price, each on its own clock:

| Check | Clock | Band | Stops |
|---|---|---|---|
| Spot to the block's opening price | one block | a quarter of the fee | A sandwich inside the execute's or a deposit's block |
| Spot to the window's opening price | the drawn block | the fee, capped at 0.6% | The curator picking its moment inside the window |
| Window's opening price to the commit tick | the wait | 120 ticks | Drift during the wait |
| Commit tick to the 30-minute average price | 15 to 30 minutes | 60 ticks | A push at the commit |

A refused commit is free, so its band is narrow. A reference past its band costs a scored lapse, so that band is wider; a
window the spot guards refuse in every block costs only a fresh draw. Pool fees are capped at 60 bp at create, so the
guard's 0.6% cap never sits inside the no-arbitrage band.
Only the first check holds in a pool with no arbitrage at all.

## Names used in the code

| Word | Meaning |
|---|---|
| Race | A move's comparison against its twin, from the move to the horizon H |
| Twin | The holding the owner left, value-matched at the move and credited on the same swaps |
| Mark | The average tick over a race's mark window, the last `markWindow` seconds of the race |
| 30-minute average price | The time-weighted tick mean over the two checkpoints of the last 15 to 30 minutes (`anchor` in the code) |
| Lapse | A committed move that was not executed in its window, scored against the committed range at the average price |
| Re-draw | A fresh draw for the same commit after a window in which no block let the execute guards pass, with the reference inside its band |
| Step | A move's distance limit from the span of the last holding; a vault that is further from the market places only a one-sided bid |
| Unpaid | `F_UNPAID`, on every race of an outside owner: scored, never paid |
| Absent | `F_ABSENT`, on an outside race whose liquidity fell under half its size at the move, or was mostly out of range at its mark; its seat sits out a mark window |
| THIN | A step where the twin's share computed on the pool, with the vault at its size at the move, is over 1.5 times its share among the twin and the other LPs; the twin's credit is capped at 1.5 times, and twenty times its fair share there comes off the fees the race's gain cap is taken on |
| Clip | A step where the real arm's liquidity at its size at the move is above 1.5 times the twin's plus half the other LPs'; the fees above that share are excluded from the real arm |

THIN and the clip are mirror images of the same comparison, with different treatment. THIN lowers the gain cap because the twin was short-changed; the clip only trims what the real arm counted.

## Why these numbers

| Constant | Value | Reason |
|---|---|---|
| Commit band | 60 ticks | About 2.3 standard deviations of a 60%-volatility pool's distance to its 30-minute mean; the same 0.6% as the guard's cap |
| Execute reference band | 120 ticks | A reference past it costs a scored lapse |
| Fee cap | 60 bp | The execute guard's 0.6% cap never sits inside the pool's no-arbitrage band |
| Mark band | 200 ticks | About 2.7 standard deviations at 60% volatility over 4 hours |
| Short window | A sixth of the mark window, at least 1 minute | MARK compares the mark with the mean tick over the race's last short window, so a price held across one block boundary at H cannot set it alone |
| Draw odds | 1 in 24 | The chance of no hit over 190 candidate blocks is 0.03% |
| Window | 31 blocks | A retry count, not a time; about 31 s on 1 s blocks and about 6 minutes on 12 s blocks |
| `maxStep` | 40 ticks to 1,000 ticks by horizon | The deploy values are about 1.5 standard deviations at 60% volatility over the horizon |
| Span share | 1/8 | Dust that does not widen the span |
| Per-race pay cap | 1% of supply | A guardrail, not a pay model; an honest curator never reaches it; per race, not per unit of time |
| Firing drawdown | 3% of the holding | 2.7 times the most any honest, washing, flash-washing, griefed or lazy curator reached below its best over the five months of the evidence tape, 1.10% |
| Capacity per launch share | 10 | An unproven curator manages at most ten times its own seed |
| Capacity per pay share | 100 | Twenty shares of capacity per share of counted gain: a washed gain has paid the vault at least its size in fees, about what a rogue could take with the capacity it opens before it is fired |
| Loss counted per race | 1% of the holding | No single race, faked or real, fires a curator; on the tape the honest re-centre's worst single fair loss is 0.19%, a lazy curator's 1.31% |

## Storage

Each pool has a header word, one word of configuration, a 32-entry ring of block-open prices (the deepest read is the window's 31 blocks plus one), two price checkpoints, and for each of the three watched owners a slot of words and a race of 12 words. The race and seat words are packed to keep the swap's gas low. The packed fields have named offsets in `Layout`; fields that repeat per range or per half are indexed by their width. Slots that a swap writes keep a non-zero value between races, so that the swap's first write of a race is a warm update.

In `Layout`, a `*_WORD` constant is a word's offset inside a pool, seat or race block, and a `*_SHIFT` constant is a
field's bit offset inside a word. Gaps in the flag values are flags since removed; written cards keep the values.

The header's next-event time is the earliest of every open race's next latch or end and the next 15-minute checkpoint.
The first swap of a block reads the checkpoint word only when that time has come.
