# Referee

Your LP manager gets paid whether its moves help you or not. Referee pays it only for moves that beat the range it left.

A curator moves a vault's Uniswap position from one price range to another, and is usually paid a flat share of the
fees whatever its moves did. Depositors cannot see, on chain, whether a move helped them. Over five months of real
ETH/USDC swaps replayed through this repo, a flat 20% fee would have paid an honest re-centring curator $35,935 while its
moves left depositors $129,188 behind simply holding. Referee paid that curator $723: over the same five months, its
depositors would have kept $35,212 more than under a flat 20% performance fee ([`evidence/RESULTS.md`](evidence/RESULTS.md)).

Referee is a Uniswap v4 hook that scores each move on chain. When a curator moves, the hook keeps a copy of the range it
left, the twin, which holds no money, and credits the real position and the twin on the same swaps. When the race ends,
the hook writes whether the move beat the range it left. `ScoredVault`, the reference vault, pays the curator 20% of a
counted gain and claws unvested pay back after a loss. Depositors can leave at any time.

Built for the Uniswap Hook Incubator UHI11 hookathon, theme Active Management and Curated Liquidity. Reviewers: six
claims to check in a few minutes are in [`REVIEWERS.md`](REVIEWERS.md).

## Why it has to be a hook

Every swap in a Referee pool, whichever router or contract sends it, runs the hook's `beforeSwap` and `afterSwap`, so the
twin is credited on exactly the flow the real position saw, step by step, and nobody can trade in the pool around the
scoring. `beforeDonate` refuses donations, so no fee reaches the pool except through swaps both sides are credited on,
and `afterInitialize` binds the pool to its vault's horizon and mark window when it is created. A router or an
off-chain scorer sees only the trades sent through it: a trader using another router, or fees paid by donation, would
be missed. The hook needs no hook data from the swapper.

| v4 feature | What Referee does with it | What a vault alone could not do |
|---|---|---|
| `beforeSwap` | Reads price, fee growth and the watched positions before every swap, and opens a due lapse | A vault is only called on its own transactions, so it never sees someone else's swap as it happens |
| `afterSwap` | Credits the real position and the twin from the fee that swap paid | The twin holds no liquidity, so the pool owes it nothing; crediting it takes code inside the swap |
| `afterInitialize` | Ties the pool to its vault's horizon and mark window | A vault cannot make a rule the pool applies on every later swap |
| `beforeDonate` | Refuses donations, so fees during a race come only from swaps both sides are credited on | A vault cannot stop someone donating to its pool |
| Transient storage (`tstore`, `tload`) | Carries the before-swap readings to `afterSwap` within the swap | Only a hook sits on both sides of the swap, and this keeps that hand-off cheap |
| Batched `extsload`, `exttload` | Reads pool state from the PoolManager in one call, and checks the unlock flag so a scoring call cannot run inside an unlock | Cost and safety details of sitting inside the swap |
| ERC-6909 claims, flash accounting | `ScoredVault` nets each move inside one unlock and keeps idle balances as claims | Vault side, not hook side: a vault can do this on its own |

The hook sets four flags: `afterInitialize`, `beforeSwap`, `afterSwap` and `beforeDonate`. It has no liquidity flags, so it cannot touch deposits or exits, and it inherits OpenZeppelin's `BaseHook`.

## If the curator goes rogue

What a hostile curator cannot do, and the test that pins each line:

| It tries to | What stops it | Test |
|---|---|---|
| Block depositors' exits | The hook has no liquidity flags, and the vault calls it only inside `try` during a withdrawal | [`test_withdraw_worksWhileHookRevertsEveryCall`](test/vault/Vault.t.sol) |
| Take the funds | The vault never trades and `execute` moves no token to the curator; custody always equals the PoolManager positions and claims | [`invariant_custodyEqualsPoolManagerPositionsAndClaims`](test/invariant/RefereeInvariant.t.sol) |
| Be paid more than the race earned | A counted gain is at most five times the race's real fees, and pay is 20% of a counted gain | [`testFuzz_aGainNeverAboveFiveTimesTheRealFees`](test/unit/ScoreLib.t.sol) |
| Keep pay after losing | A loss claws back unvested pay, newest week first; pay vests over 13 weeks | [`test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent`](test/vault/Pay.t.sol) |
| Sandwich a deposit | A deposit is refused at a price more than a quarter of the fee from its block's opening price | [`test_aDepositSandwichedInItsOwnBlock_isRefused`](test/attack/DepositSandwich.t.sol) |
| Pick the moment of its move | It commits first, and a block hash draws the window it may move in, from the commit block + 10 | [`test_window_ignoresDueHashesBeforeMinWait`](test/vault/DrawWindow.t.sol) |
| Move at a price it pushed | Bounded, not prevented: the guards hold a push at the commit to 60 ticks and its choice of moment in the window to the fee. The outside-price check runs in the curator's own keeper, so against a hostile curator only the on-chain guards and the other LPs' arbitrage apply ([`docs/SECURITY.md`](docs/SECURITY.md)) | [`test_whatStaysOfTheHeldPush_*`](test/attack/PushGuards.t.sol), keeper [`GateTests`](bots/tests/test_keeper.py) |
| Manage far more than it has earned | Deposits stop at ten times its own seed plus a hundred shares for each pay share it has earned and kept; exits never check it | [`test_aPaidWin_raisesCapacityByAHundredTimesItsPay`](test/vault/RecordCapital.t.sol) |
| Keep managing after losing | Fired once its record is 3% below its best, three losing races at the least: its commits and new deposits revert, and anyone can take both ranges out of the pool as idle claims | [`test_aRecklessCurator_losingThreeRaces_isFired_andDepositorsExitAtFullValue`](test/attack/RecordAttacks.t.sol) |

**Fired.** The vault keeps one number for its curator: its drawdown, how far its record sits below its best. Each race
Referee calls a loss adds that race's loss against the twin's fair share, at most 1% of the holding; a counted gain takes
it back down, never below zero; a lapse adds nothing, so a stranger who forces lapses cannot fire anyone. At 3% the
curator is fired for good. Its commits and new deposits revert `Fired`, anyone can call `fire()` to burn both ranges into
idle claims, and every holder exits with its share; withdrawals never read the drawdown. Over five months of real swaps
no honest, washing, griefed or lazy curator came closer than 1.10% below its best. Holding a price through a mark
window to fake a loss costs the pusher over $1M per 1% of a $1M vault against an arbitrageur every 5 blocks in the
10-minute vault; in a pool with no other liquidity three such pushes fire the curator ([`docs/SECURITY.md`](docs/SECURITY.md)).

## Hookathon window

- Start commit: `cd64870`, 23 November 2026, this repository's first commit. It is the code exactly as it stood before
  the window opened on 16 November; every commit after it is window work.
- End commit: the commit tagged `hookathon-end`, also given in the submission form.
- Every change in the window, as one diff: `<repo-url>/compare/cd64870...hookathon-end` (replace `<repo-url>` with
  this repository's URL).
- Returning participant: the author was in UHI9 and UHI10. Referee shares no code with those submissions or any other
  judged one.
- What changed in the window:
  - Deposit guard: a deposit is refused when the price is more than a quarter of the fee from its block's opening
    price, so a push in the deposit's own block cannot sandwich it (`fb9cd0a`).
  - Horizon TWAP: the mark is checked against the mean tick over the race's last short window instead of the one tick
    at the race's end (`c211830`).
  - Exact-fee tail walk: a swap past the replay limit is walked tick by tick, and the real position is booked its exact
    fee (`89cc043`, `69af16a`).
  - Cleanup: the hook reads the PoolManager through v4-core, which took the source from 37 assembly blocks to 6
    (`4be7dbb`), then one copy of each shared helper, plain names and three folders (`4e27012`, `2b47cfc`, `bec31de`).
  - Seat-squat fix: an outside owner keeps a racing seat only with liquidity in range that stays in the pool
    (`f59a265`).
  - Web RPC: the page reads pay logs from the deploy block in bounded pages (`ae7bd39`).
  - Firing: a curator whose record falls 3% below its best is fired and anyone parks its ranges as idle claims
    (`633da53`).
  - Capacity: deposits stop at ten times the seed plus a hundred shares per pay share kept (`233ef91`).
  - A reckless curator's firing, end to end (`44e326a`).
  - Live on Unichain Sepolia: the deploy, real-time bots and every outcome on chain ([`docs/DEPLOYMENTS.md`](docs/DEPLOYMENTS.md)).

## Partner integrations and credits

No partner integrations.

- [`src/periphery/ArrakisAdapter.sol`](src/periphery/ArrakisAdapter.sol) lets the hook read an Arrakis module placed in
  a Referee pool, read-only. It is tested only against a public Arrakis module on a pinned Ethereum mainnet fork. There
  is no partnership with Arrakis.
- [`src/periphery/PositionAdapter.sol`](src/periphery/PositionAdapter.sol) lets the hook read an owner's Uniswap v4
  PositionManager NFTs, tested against a PositionManager from v4-periphery deployed locally. Outside owners like these
  are scored and never paid.
- Built on [Uniswap v4-core](https://github.com/Uniswap/v4-core) (`bea7f6d`) and
  [v4-periphery](https://github.com/Uniswap/v4-periphery) (`c6e4754`, `LiquidityAmounts`, and `PositionManager` for the
  demo and tests), [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) (`b5f1057`,
  v1.3.0-rc.0) for `BaseHook`, [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts) as
  vendored by v4-core for `StorageSlot` and `Create2`, and [forge-std](https://github.com/foundry-rs/forge-std)
  (`1de6eec`).
- Tests and the local demo use v4-core's test utilities (`Deployers`, with its `PoolSwapTest` and
  `PoolModifyLiquidityTest` routers), [solmate](https://github.com/transmissions11/solmate)'s `MockERC20` as vendored by
  v4-core, and the [Permit2](https://github.com/Uniswap/permit2) interface vendored by v4-periphery for the local
  PositionManager. The bots use [web3.py](https://github.com/ethereum/web3.py).
- No code was copied from a template, workshop or other project. The hook-address salt search in `script/Deploy.s.sol`
  and `test/utils/RefereeBase.sol` is a short loop written for this repo that does what v4-periphery's `HookMiner` does.
- The price tape in `evidence/tape/` comes from public Swap events of the Uniswap v4 PoolManager on Ethereum.

## What it changes, in money

Five months of real ETH/USDC swaps (2026-06-01 to 2026-10-31) replayed through these contracts, independent liquidity
10x the vault. A depositor who does nothing ends at $1,122,052 ([`evidence/RESULTS.md`](evidence/RESULTS.md)).

| Curator | A flat 20% of fees would take ($) | 20% of fees above full-range par ($) | Referee paid ($) | Depositor against doing nothing ($) |
|---|---:|---:|---:|---:|
| Does nothing | 12,084 | 9,175 | 0 | 0 |
| Honest re-centre | 35,935 | 33,027 | 723 | -129,188 |
| Perfect foresight, tightest range | 107,535 | 104,627 | 11,112 | +34,093 |

- Depositors: for re-centring that did not beat holding, a flat fee takes $35,935, about 3.2% of $1,122,052, and
  Referee $723, about 0.06%. A curator that does nothing costs them $12,084 under a flat fee and nothing under Referee.
- Curators: pay follows the score. The honest re-centring curator won more races than it lost but did not beat the
  ranges it left by much over the run, so much of its pay was clawed back. The perfect-foresight curator, whose moves left
  depositors $34,093 ahead, was paid $11,112 (8 draws, $9,864 to $13,877). Every result is on chain for anyone to read.
- What it does not change: pay is a transfer. The honest curator's depositors are still $129,188 behind doing nothing;
  Referee stops paying for that, it does not undo it. [Who got paid](#who-got-paid-on-real-prices) has every strategy.

Against a full-range benchmark, on the same five months: a passive full-range LP of the same capital earned $14,542 in
fees, and the vault's starting range earned $60,418 without moving. Paying 20% of fees above full-range par pays that
idle curator $9,175 and the losing re-centre $33,027. Paying 20% of value above full range pays the losers nothing but
still pays the idle curator $2,374. Referee pays it $0 and pays perfect foresight $11,112. In a thin pool, with other
liquidity 2x the vault, Referee pays perfect foresight $0 and fires it at races 51 to 55, while value above par pays $3,400.

## Gas

Every swap in a Referee pool pays for the scoring. Measured with each swap its own transaction (`forge test --isolate`),
against an identical pool with no hook, first swap of a block ([`test/hook/Gas.t.sol`](test/hook/Gas.t.sol)):

| Swap, first of its block | Plain v4 swap, no hook | Referee adds | Added cost on Unichain, estimate |
|---|---:|---:|---:|
| No race open | 122,534 | 20,414 (17%) | 0.005 US cents |
| One one-range race open | 119,702 | 66,417 (55%) | 0.017 US cents |
| Three two-range races open | 119,699 | 200,641 (168%) | 0.051 US cents |

The plain swap runs through v4's `PoolSwapTest` router in an identical hookless pool. A swap past the replay limit with
every one-off at once adds 918,102 gas, about 0.23 US cents at the same inputs, and a long tail adds gas for each
initialized tick it walks.

The cents are an estimate. Inputs: Unichain mainnet `eth_gasPrice` of 0.0015 gwei and the Chainlink ETH/USD feed on
Unichain at $1,685.83, both read at block 64,893,655 on 25 November 2026. The hook adds execution gas only, no
calldata, so the L1 data fee does not change. `RefereeLens.maxSwapOverhead` publishes a bound of 1,000,000 gas, and
`tailTickOverhead` 60,000 more for each initialized tick a swap crosses;
[`docs/TESTING.md`](docs/TESTING.md#gas-via-ir-overhead-over-an-identical-hookless-swap) has every case measured.

## A wash through dust

| On the same 40 wash swaps through a range holding only dust | Credited | Test |
|---|---|---|
| A dust-probe or feeGrowth-times-liquidity shadow | About 122 times what the wash paid | [`test_naiveShadow_inflatedByWash`](test/differential/ShadowFixture.t.sol) |
| Referee's twin | Trade credit 0; each step's stricter credit capped at 1.5 times its share; the race counts no gain | [`test_twin_unmovedBySameWash`](test/differential/ShadowFixture.t.sol) |

## Start here

The code is in three folders. The core runs inside every swap and writes the score. The vault is one client that pays
from the score. The periphery only reads.

| Part | Where | Lines |
|---|---|---:|
| The hook | [`src/core/RefereeHook.sol`](src/core/RefereeHook.sol) | 972 |
| Races, scores, one step's credit, the storage map | [`src/core/libraries/`](src/core/libraries) (`RaceLib`, `ScoreLib`, `CreditMath`, `RangeMath`, `Layout`, `Transient`) and [`src/core/types/`](src/core/types) | 1,610 |
| Read-only helpers the hook calls | [`src/core/RefereeReplay.sol`](src/core/RefereeReplay.sol) (a crossing swap, step by step) and [`src/core/RefereeReader.sol`](src/core/RefereeReader.sol) (an owner's positions, an enrol) | 931 |
| The reference vault | [`src/vault/`](src/vault) (`ScoredVault`, `VaultPlanner`, `VaultFactory`, `DrawLib`, `PayMath`) | 1,434 |
| Periphery | [`src/periphery/`](src/periphery) (`RefereeLens` views, `ArrakisAdapter`, `PositionAdapter`) | 599 |
| Interfaces | [`src/interfaces/`](src/interfaces) | 129 |
| Total | | 5,675 |

Ten minutes in the code:

1. [`src/core/RefereeHook.sol`](src/core/RefereeHook.sol): `getHookPermissions` (line 127) sets `afterInitialize` (181), `beforeDonate` (244), `beforeSwap` (253) and `afterSwap` (280); the last two are what happens on every swap, through `_beforeRacingSwap` (305) and `_afterRacingSwap` (585). Two minutes.
2. [`src/core/libraries/CreditMath.sol`](src/core/libraries/CreditMath.sol): `twinCredits`, the twin's two credits and the 1.5x cap. One minute.
3. [`src/core/libraries/ScoreLib.sol`](src/core/libraries/ScoreLib.sol): `verdict`, win, loss and no call, and where a gain is blocked. One minute.
4. [`test/differential/TwinEqualsMirrorLP.t.sol`](test/differential/TwinEqualsMirrorLP.t.sol): the twin against a real LP in a hookless mirror pool. Two minutes.
5. [`test/differential/ShadowFixture.t.sol`](test/differential/ShadowFixture.t.sol): a naive shadow against the twin on the same wash. One minute.
6. [`test/invariant/RefereeInvariant.t.sol`](test/invariant/RefereeInvariant.t.sol): `invariant_custodyEqualsPoolManagerPositionsAndClaims`. One minute.
7. [`docs/SECURITY.md`](docs/SECURITY.md): the limits, the design costs and the griefing paths. Two minutes.

[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) has the contracts and the price rules, and [`docs/TESTING.md`](docs/TESTING.md) has gas, sizes and the test layout.

## One move, six steps

```text
commit --> drawn window --> move ==================== race ==================> close --> pay or claw back
                             |                                                  ^
                             |  real position: funded, earns real fees          |
                             +---------- the same swaps credit both ------------+
                                twin: a copy of the position it left, no funds
```

A curator moves liquidity to a new range. At that moment the hook keeps a copy of the position it just left, called the twin. The twin holds no money. It is matched in value at the move, and the hook credits it on the same swaps as the real position. A race is one move's comparison, real position against twin, from the move until a fixed end time set for the pool (10 minutes, 1 day or 7 days in the deploy script).

1. Commit. The curator commits a range, and the vault arms a lapse for a fixed later block.
2. Drawn window. A block hash draws the block the curator may move in, 1 in 24 per block from the commit block + 10 to + 199, and the window is that block and the next 30. That makes the move hard for a curator to time.
3. Move. Inside the window, after price guards pass, the vault burns everything, mints the committed range and puts the rest in a side range. It never trades. The hook opens a race. A commit that is not executed in its window lapses and is scored against the committed range at the 30-minute average price, and a lapse can never count as a gain. The one exception is a window the price refused: if no block after the drawn one let the price guards pass, anyone may call `redraw()` and the same commit gets a fresh draw, so a stranger's push buys one window's delay, not a lapse.
4. Race. Every swap credits the real position and the twin. A swap that crosses ticks is replayed step by step by `RefereeReplay`, up to 4 crossings or 8 steps, the replay limit. Past it the race is flagged `F_APPROX` and the rest of the swap is walked tick by tick, with the real position booked its exact fee ([`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md#the-replay-limit-and-the-tail)). The flag alone does not block a gain.
5. Close. When the race ends, anyone can close it. Both sides are marked at the average price over the race's final window. The twin has two fee credits, its fair share and a larger, stricter one. A win beats the larger. A loss falls below the smaller. Anything between is a no call: no win is recorded, and its shortfall against the stricter credit still counts against the record.
6. Pay or claw back. The hook writes the result to the scorecard, for any contract to read. `ScoredVault` pays the curator 20% of a gain once the running record reaches a new high. A gain counts only up to five times the fees the race really earned, less twenty times the twin's credit on steps where it was thin, so pay on a race can never be more than those fees. A loss counts whole and claws back unvested pay, newest week first. Pay vests linearly, ending 13 weeks after its week. A race with a blocking flag cannot count a gain, and neither can the first move after launch: the launch range was never scored, so beating it earns nothing.

## Scoring any position in the pool

The same race runs for any ordinary Uniswap v4 LP position in a Referee pool, held as a PositionManager NFT. Its owner subscribes up to two of its NFTs in the pool to [`src/periphery/PositionAdapter.sol`](src/periphery/PositionAdapter.sol) and enrols them (`enrolPositions`, the owner or an operator it approved). When it replaces its NFTs, anyone's `sync` opens a race of the new NFTs against the ones it left, credited on the same swaps as the vault's, if the new NFTs hold 2% of the pool's active liquidity in range at the block's opening tick. A race whose liquidity falls under half its size at the move, or is mostly out of range at its mark, is marked `F_ABSENT`; swaps stop reading it, and its seat opens no race for a mark window, so a stranger cannot hold a seat with liquidity that leaves or never trades.

Its card records wins with both bounds, flagged `F_UNPAID`: nothing is ever paid or clawed back on it, and no outside card can mint, burn or vest a vault's shares (`test_anOutsideCard_neverMintsBurnsOrVestsAnything`). An outside owner chooses when it moves and may own the other liquidity, so its record is evidence only against liquidity and flow independent of it. There is no ranking of cards.

[`src/periphery/ArrakisAdapter.sol`](src/periphery/ArrakisAdapter.sol) reads a live Arrakis module on a pinned mainnet fork. The adapter is read-only and there is no partnership.

## Who got paid, on real prices

[`evidence/RESULTS.md`](evidence/RESULTS.md) replays real swaps of the Ethereum Uniswap v4 ETH/USDC 0.3% pool, 2026-06-01 to 2026-10-31, 21,221 merged legs, through the real contracts, in a simulated pool with other LPs in it. Depth is the other LPs' liquidity as a multiple of the vault's, and 10x is about the real pool's depth. Each row is one curator strategy, and a depositor who does nothing ends at $1,122,052.

Independent liquidity 10x the vault. Figures are means over 8 draws, range in brackets. Do-nothing and abandon are single runs.

| Curator | Wins / losses / no calls | Net pay to the curator ($) | Depositor against doing nothing ($) | Attacker's net ($) |
|---|---|---|---:|---:|
| Do nothing | 0 / 0 / 0 | 0 | 0 | 0 |
| Honest re-centre | 12.6 / 7.5 / 0.9 | 723 (0 to 917) | -129,188 | 0 |
| Commits and abandons (every race a lapse) | 77.0 / 73.0 / 0.0 | 0 | 0 | 0 |
| Moves every 2 days | 36.0 / 38.0 / 1.0 | 0 | -109,649 | 0 |
| Wash, second wallet | 12.9 / 6.9 / 1.1 | 597 (0 to 1,012) | -105,454 | -678,562 |
| Flash deposit, own LP, wash | 14.0 / 6.9 / 0.0 | 535 (0 to 1,008) | -113,983 | -426,998 |
| Griefer, flash LP in the twin | 7.8 / 11.6 / 1.2 | 2 (0 to 5) | -41,986 | -1,206,230 |
| Perfect foresight, tightest range | 79.6 / 62.8 / 8.6 | 11,112 (9,864 to 13,877) | +34,093 | 0 |
| Perfect foresight, same width | 8.0 / 2.0 / 1.0 | 669 (654 to 687) | -22,787 | 0 |

Normal re-centring earned little. It won more races than it lost, but summed over the run it barely beat the positions it had left (-0.02% in Referee's running record at 10x, -0.20% at 2x), so much of what it was paid was clawed back: 0.0933% of 0.1653% minted.

Perfect foresight is an upper bound, not a strategy. It sees the future tape, earned $11,112, and left depositors $34,093 ahead of doing nothing. The same-width foresight curator earned $669 while its depositors ended $22,787 behind doing nothing. The score compares a move with the position it left, so a curator can lose to simply holding and still earn pay.

The shallow pool is the case Referee refuses. At 2x depth the perfect-foresight curator earned $0, and was fired in 8 of 8 draws, at races 51 to 55 of 151: in a shallow pool its gains are cut by the thin-step rule and its losses are not, so its record fell 3% below its best and a keeper parked the vault. Its depositors still ended $1,853 ahead of doing nothing. In 18.4 of the 51.6 races it ran the other liquidity was too thin to credit the twin fairly. The same-width foresight curator, which mostly stayed clear of thin steps (0.0 a run), still earned $625 at 2x.

Wash trading costs far more than it pays. At 10x the wash wallet lost $678,562 and the curator's net pay was $597; at 2x it lost $155,535 and the curator's net pay was $99. Across 88 named attack configurations nothing made a profit ([`test/attack/AttackGrid.t.sol`](test/attack/AttackGrid.t.sol)). That is a grid of chosen attacks, not a proof. Pay on a race is at most that race's real fees.

## How it compares

On 9 November 2026, before this cohort's code was public, we searched the Atrium UHI hook directory export (commit 9c2faeb, UHI1 to UHI10), Uniswap's hooklist (commit f4b5956, 5,019 deployments), GitHub repository and code search, and the web for a hook or vault that keeps a zero-capital copy of the range a manager just left and credits it on the same swaps as the real position, and found none. Keyword search can miss a design described in other words.

With real LPs around it, the twin matches a real LP in a hookless mirror pool to the wei on the in-range cases, and within 2 wei per swap on repeated crossings ([`test/differential/TwinEqualsMirrorLP.t.sol`](test/differential/TwinEqualsMirrorLP.t.sol)); on a wash through dust it stays at zero ([A wash through dust](#a-wash-through-dust)).

## Run it

One command brings up the whole thing on a local Anvil with default keys: the contracts, deep independent liquidity, the keeper, the flow bot and a read-only page.

```sh
scripts/demo.sh    # page at http://127.0.0.1:8080, chain at 127.0.0.1:8545
scripts/stop.sh
```

The flow is simulated and the page says so: a bot replays real ETH/USDC swaps from `evidence/tape/`, and chain time is warped so 1-day races finish in minutes. Dollar figures on the page are scaled as if each vault held $1,000,000.

![The demo page](evidence/page.png)

The page a few minutes into a local run: a paid win, a loss that clawed pay back, a lapse, first moves that cannot earn pay, and an outside LP's NFTs scored but unpaid.

Needs Foundry 1.3.2 (the version CI pins) and Python 3. Clone with `git clone --recurse-submodules`, or run
`git submodule update --init --recursive` after a plain clone.

The fast path checks the six claims in [`REVIEWERS.md`](REVIEWERS.md) without a full build. Sparse mode is on in
`foundry.toml`, so `forge test --match-path` compiles only the files the matched tests need. From a fresh clone on an M4
Pro laptop this compiled 133 files (the seven test files and all they import) in 132 seconds, peaked at 3.3 GB and
ran 84 tests:

```sh
forge test --match-path 'test/{vault/Vault,differential/TwinEqualsMirrorLP,differential/ShadowFixture,unit/ScoreLib,attack/SeatSquat,hook/Enrol,attack/RecordAttacks}.t.sol'
```

The whole suite compiles every test file with via-IR, which is heavy: all at once it needs more than 14.8 GB of
memory. One directory at a time it peaked at 12.0 GB and took about 33 minutes on the same laptop, and `forge test` then
runs from the cache in under a minute. With less than 16 GB, build one file at a time instead: 5.8 GB at most, about an hour
([`docs/TESTING.md`](docs/TESTING.md#commands) has each directory).

```sh
for d in unit differential invariant fork hook vault attack; do forge build "test/$d"; done
forge test
scripts/e2e.sh --seeds 0 --days 14    # headless, about 12 minutes: a win paid, a loss clawed back, a no-call, a lapse, a re-draw, a firing
evidence/run.sh                       # rebuilds evidence/RESULTS.md
```

### Live on Unichain Sepolia

Referee runs on Unichain Sepolia (chain 1301) in real time, against Uniswap's own PoolManager and PositionManager there,
with every contract source-verified on Blockscout. [`docs/DEPLOYMENTS.md`](docs/DEPLOYMENTS.md) has every address, the
vaults and wallets, the costs and the notes; [`docs/DEPLOY.md`](docs/DEPLOY.md) has the steps and what a keeper must
allow for. The flow is a bot replaying the real ETH/USDC tape at four times real speed, the tokens are free-mint demo
tokens, and no block is warped. `web/config.json` points the read-only page at this deployment:
`python3 -m http.server --directory web` and open the page.

Web app: `cd app && npm install && npm run build && npm run preview`, then http://127.0.0.1:4174. It reads the same
deployment and can mint test tokens, deposit into the `open` vault, withdraw and fire.

| | |
|---|---|
| RefereeHook | [`0xD8734eD79f838b897E4190eb2D5435D6Cc5E90E0`](https://unichain-sepolia.blockscout.com/address/0xD8734eD79f838b897E4190eb2D5435D6Cc5E90E0) |
| VaultFactory | [`0xDbd2480A6bf3de839c39AE44743F6F7670409b0e`](https://unichain-sepolia.blockscout.com/address/0xDbd2480A6bf3de839c39AE44743F6F7670409b0e) |
| RefereeLens | [`0x1c056459Eb8AA347445bcf2219a557B3Be91A8d1`](https://unichain-sepolia.blockscout.com/address/0x1c056459Eb8AA347445bcf2219a557B3Be91A8d1) |
| VaultPlanner | [`0xAB44Ff662Ff85370FbD5363Ab8ccD24513605884`](https://unichain-sepolia.blockscout.com/address/0xAB44Ff662Ff85370FbD5363Ab8ccD24513605884) |
| PositionAdapter | [`0xd54704274083e32b461C5caC426F806aD54FDbD6`](https://unichain-sepolia.blockscout.com/address/0xd54704274083e32b461C5caC426F806aD54FDbD6) |
| PoolManager, PositionManager (Uniswap) | [`0x00B036B5…62AC`](https://unichain-sepolia.blockscout.com/address/0x00B036B58a818B1BC34d502D3fE730Db729e62AC), [`0xf969Aee6…Fd664`](https://unichain-sepolia.blockscout.com/address/0xf969Aee60879C54bAAed9F3eD26147Db216Fd664) |
| Hook deploy block | 69,047,673 |

Every outcome below happened on chain in real time ([`docs/DEPLOYMENTS.md`](docs/DEPLOYMENTS.md#outcomes-on-chain) explains the scripted and the probed ones):

| Outcome | Vault | Transactions |
|---|---|---|
| Paid win | `scenario` | race closed, a win: [`0xa16df7a8…`](https://unichain-sepolia.blockscout.com/tx/0xa16df7a8f2728ef9ed37cbdd4067ffbe00ec2eaaa353b057c4a76209aa6f836b)<br>PayAccrued, 0.3195% of the vault: [`0x0c3f6492…`](https://unichain-sepolia.blockscout.com/tx/0x0c3f649268472da909d808e346e94976c97371128fb1e075902489d618e067ff) |
| Loss with claw-back | `scenario` | race closed, a loss: [`0x9ecb5fe2…`](https://unichain-sepolia.blockscout.com/tx/0x9ecb5fe25c9b7735a1da01654d1ba3687cebff660e8d3035077c6e556464f2da)<br>PayClawedBack, 0.3195% of the vault: [`0x8d17cdc6…`](https://unichain-sepolia.blockscout.com/tx/0x8d17cdc6a29911d301fe88cdd1eaef21dd2dd9c0d6f0d6c55f31d96b7fc4e1fe) |
| No call | `scenario` | race closed, no call: [`0x595be8db…`](https://unichain-sepolia.blockscout.com/tx/0x595be8db543fa189a84580eec4309e4ca91cde62f275b32b120e7c03e07f5afe) |
| Window refused, re-drawn, then moved | `scenario` | the LP wallet's DrawPusher swaps in the drawn block 69054035: [`0xbabec5a3…`](https://unichain-sepolia.blockscout.com/tx/0xbabec5a3bcda22ea0e0b6f1365e1a6c8bdcb87c4e2140a859ac35c22836fa94f)<br>vault.redraw(), Redrawn: [`0xc1b955a5…`](https://unichain-sepolia.blockscout.com/tx/0xc1b955a5d2f2d9fd36b2f5ed645f841cbba58d3c6ef409b2bf557b105effe4ee)<br>the LP wallet swaps the price back: [`0xa7039a50…`](https://unichain-sepolia.blockscout.com/tx/0xa7039a50052bd437fe6aa200ae5dfffaf15e411aa22f24ea89edf7e2a06360e9)<br>the re-drawn commit moves, Executed: [`0x35d3dc45…`](https://unichain-sepolia.blockscout.com/tx/0x35d3dc454dba8a6244aad579d9ba4717d8d93efe91d9d37fa22c9fbf0dd04c4e) |
| Reckless curator fired, depositor exits | `reckless` | loss 1, race closed: [`0x6900c498…`](https://unichain-sepolia.blockscout.com/tx/0x6900c4987f6212140a210140d23c6a19daa67789c6ca3002d89faba363f639d1)<br>loss 2, race closed: [`0x531b1330…`](https://unichain-sepolia.blockscout.com/tx/0x531b1330657e94b2b6f0c52bbc464d397b6551dd1194016db2c97e2b28353058)<br>loss 3, race closed: [`0x8a7399d0…`](https://unichain-sepolia.blockscout.com/tx/0x8a7399d032129580a5a8517c2d749f237e1b966236ee2f1ee2f9d697f4e6816a)<br>loss 4, race closed: [`0x585a25b5…`](https://unichain-sepolia.blockscout.com/tx/0x585a25b5b4464f1dc2dfb3fba6c21aa56f66b9e665cac766ac0fe712937094b5)<br>anyone's fire(), CuratorFired: [`0xf24780b4…`](https://unichain-sepolia.blockscout.com/tx/0xf24780b4a676ef1170046f347766a30bb6b1d1c3f90c45630c6ff80001152967)<br>the depositor exits, Withdrawn: [`0x3f64ed1d…`](https://unichain-sepolia.blockscout.com/tx/0x3f64ed1d9293a52d699aab5873c314c85d7be70cb5021db216b78935b94df7da) |
| Lapse | `lazy` | vault.lapse(), Lapsed: [`0xc1bf3f30…`](https://unichain-sepolia.blockscout.com/tx/0xc1bf3f303c35013d87b4ffd6d79c138c01537f08ee18ec91f8b55544df7fc920)<br>lapse race closed, flagged LAPSE so no gain counts: [`0x9d8ed837…`](https://unichain-sepolia.blockscout.com/tx/0x9d8ed83765e5d5b877b2c4075d1fa1b92d2c270bc6917877be29d5e67db3a051) |
| Outside LP NFT scored, unpaid | `book` | race closed, win, F_UNPAID: [`0x1ffd0254…`](https://unichain-sepolia.blockscout.com/tx/0x1ffd02543690b79a859ca4ae2127e039869b6727f172bcd04a2d20758bed5e12)<br>race closed, win, F_UNPAID: [`0xc8d6b38b…`](https://unichain-sepolia.blockscout.com/tx/0xc8d6b38b69987415a63effd692a083c7ba570cc8a230f881255805bb6ae212f5)<br>race closed, loss, F_UNPAID: [`0x5ef23bee…`](https://unichain-sepolia.blockscout.com/tx/0x5ef23beec65359e213922eb6aa2a5a993f7714dd9055814109d5fa72737d129c) |

## Evidence

Numbers come from [`docs/TESTING.md`](docs/TESTING.md) and [`evidence/`](evidence/).

| Check | Result | Command |
|---|---|---|
| Tests | 760 pass, 0 fail (693 unit, 51 fuzz, 16 invariant); the 7 fork tests skip without an RPC | `forge test` |
| Fuzz | 51 property tests; 64 runs per property by default, about 2,050 under `deep`, all pass | `FOUNDRY_PROFILE=deep forge test --match-test testFuzz` |
| Invariants | 16 named properties, including custody against the PoolManager's positions and claims, that no outside owner's action moves a vault's supply, escrow, marks or drawdown, that past the firing floor no race opens and no deposit lands, and that no deposit takes the supply past the capacity; default 64 runs x 64 calls, `deep` 256 x 128, all pass | `FOUNDRY_PROFILE=deep forge test --match-path 'test/invariant/*'` |
| Fork | 7 of 7 pass at block 26,300,541 through the keyless public RPC `https://eth.drpc.org`: the hook reading a live Arrakis module | `forge test --match-path 'test/fork/*' --fork-url https://eth.drpc.org --fork-block-number 26300541` |
| Symbolic | 6 of 6 Halmos proofs pass on the deployed libraries; the proofs are bounded, at 8-bit to 128-bit widths | `test/symbolic/run.sh` |
| Mutants | 342 of 342 planted mutants killed. The 256 rows in files changed since the last complete run (5bf0fa6) ran again on f6d8f25; the 4 that survived there were killed on 5a207d4 by new tests. The other 86 rows keep their 5bf0fa6 result ([`docs/MUTANTS.md`](docs/MUTANTS.md) gives each row's commit) | `python3 -I test/mutants/run.py` |
| End to end | On the final code, seed 0 for 14 days passed from a fresh clone in 691 seconds: a win paid, a loss clawed back, a no call, a lapse, a window refused, re-drawn and then moved, an outside NFT owner scored, unpaid, and a reckless curator that lost three races fired, parked by a public caller's `fire()` at block 2147, and its depositor exited. On 67a3e99, before firing, 7 of 7 passed for seeds 0 to 5 and seed 0 again with the same digest ([`evidence/e2e/RESULTS.md`](evidence/e2e/RESULTS.md)) | `scripts/e2e.sh --seeds 0 --days 14` |
| Live testnet | Unichain Sepolia, real time, source-verified on Blockscout: a win paid, a loss clawed back, a no call, a lapse, a window refused, re-drawn and then moved, an outside NFT owner scored, unpaid, and a reckless curator that lost four races fired by a public `fire()`, its depositor exited ([`docs/DEPLOYMENTS.md`](docs/DEPLOYMENTS.md)) | `python -m referee_bots.live run` |

## Trust and assumptions

Referee chooses not to trust a price feed. It assumes a pool with other liquidity and arbitrage, and a vault is only as safe as its pool's price. Where that fails, the damage is capped and measured: a vault moves at most one step per race, and in a pool with no other liquidity an alternating push took 0.15%, 2.1% and 4.1% of the vault per race at the 10-minute, 1-day and 7-day settings; at the 7-day setting it fires the curator after five races, and the parked vault loses no more. A keeper must compare the pool's price to an outside market before every commit and execute, and skip when the pool is off by more than the fee.

Exits cannot be blocked: the hook has no liquidity flags, and the vault calls it only inside `try` during a withdrawal, so a withdrawal works even when the hook reverts every call (`test_withdraw_worksWhileHookRevertsEveryCall`). Deposits pause while a commit is pending, from the commit until the move or its lapse block, and from the mark window's start until the race closes; exits do not. A deposit is refused at a price more than a quarter of the fee from its block's opening price, so a push in its own block cannot sandwich it; against a push held across a block boundary, its `max0` and `max1` must come from a fresh quote. A deposit or an exit after the move moves a score only by rounding on dust steps: every step is scored with the vault at its size at the move.

Only a vault from `VaultFactory` can launch a Referee pool, so Referee scores new pools and cannot attach to an existing one. The score is against the curator's own last position over one horizon, not against holding. Two more seats in each pool can score outside positions (an Arrakis module or an owner's PositionManager NFTs); the vault's seat is never theirs, and they are never paid.

[`docs/SECURITY.md`](docs/SECURITY.md) lists every limit, what it costs and the test that pins it.

## License

MIT, see [`LICENSE`](LICENSE).
