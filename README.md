# Referee

Referee is a Uniswap v4 hook that acts like a referee for liquidity managers: it watches every move a manager makes, compares it on the same swaps with the position the manager just left, and writes the result to an on-chain scorecard, exact within the replay limit and piece by piece past it (step 4 below).

`ScoredVault` is the reference client. It shows that a score can drive pay.

Built for the Uniswap Hook Incubator UHI11 hookathon, theme Active Management and Curated Liquidity.

## What a depositor gets

A performance fee with a high-water mark and claw-back, measured by the pool itself. A curator is paid only when a move beat staying in the range it left, on the same swaps, and unvested pay is taken back when later moves lose. Depositors can leave at any time.

Five months of real ETH/USDC swaps replayed through these contracts, set against an ordinary vault that takes a flat 20% of fees ([`evidence/RESULTS.md`](evidence/RESULTS.md), other liquidity 10x the vault):

| Curator | Depositor against doing nothing ($) | A flat 20% of fees would take ($) | Referee paid ($) |
|---|---:|---:|---:|
| Does nothing | 0 | 12,084 | 0 |
| Honest re-centre | -132,098 | 35,640 | 352 |
| Perfect foresight, tightest range | +34,101 | 106,973 | 11,193 |

The flat fee takes $35,640 for re-centring that left depositors $132,098 behind doing nothing, and $12,084 for no moves at all. Referee paid $352 and $0. The one large payment, $11,193, went to the curator whose moves left depositors ahead. Referee compares a move with the range it left, not with doing nothing, so it can still pay a little to a curator whose depositors end behind; [Who got paid](#who-got-paid-on-real-prices) has every row, including that one.

Real curators: an off-chain replay scored 24,386 range moves by 85 Arrakis vaults on Ethereum Uniswap v4, 26 February 2025 to 6 November 2026, and [`src/periphery/ArrakisAdapter.sol`](src/periphery/ArrakisAdapter.sol) reads a live Arrakis module on a pinned mainnet fork. The adapter is read-only and there is no partnership. Those vaults' managers took $3.4 million as a fixed cut of LP fees. A Referee vault copying their ranges, paid a fifth of what each move added over the range it left with every loss counted, would have paid about $1,200 (the median of nine block draws, which range from about $1,000 to $5,000). The two figures measure different things, and pay is a transfer, not new value. Most of those vaults are single-owner issuer vaults, and this history has no large curator in a shared pool, so it cannot show what Referee would pay one.

## Start here

The code is in three folders. The core runs inside every swap and writes the score. The vault is one client that pays
from the score. The periphery only reads.

| Part | Where | Lines |
|---|---|---:|
| The hook | [`src/core/RefereeHook.sol`](src/core/RefereeHook.sol) | 972 |
| Races, scores, one step's credit, the storage map | [`src/core/libraries/`](src/core/libraries) (`RaceLib`, `ScoreLib`, `CreditMath`, `RangeMath`, `Layout`, `Transient`) and [`src/core/types/`](src/core/types) | 1,611 |
| Read-only helpers the hook calls | [`src/core/RefereeReplay.sol`](src/core/RefereeReplay.sol) (a crossing swap, step by step) and [`src/core/RefereeReader.sol`](src/core/RefereeReader.sol) (an owner's positions, an enrol) | 931 |
| The reference vault | [`src/vault/`](src/vault) (`ScoredVault`, `VaultPlanner`, `VaultFactory`, `DrawLib`, `PayMath`) | 1,354 |
| Periphery | [`src/periphery/`](src/periphery) (`RefereeLens` views, `ArrakisAdapter`, `PositionAdapter`) | 599 |
| Interfaces | [`src/interfaces/`](src/interfaces) | 129 |
| Total | | 5,596 |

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
4. Race. Every swap credits the real position and the twin. A swap that crosses ticks is replayed step by step by `RefereeReplay`, up to 4 crossings or 8 steps. That is the replay limit. Past it the race is flagged `F_APPROX`, and the rest of that swap, the tail, is walked tick by tick: the replay reads the pool's liquidity at every initialized tick the tail crosses and cuts it into pieces at each racing range's edges and wherever that liquidity moves by more than 2^-16 of its least, a bound that doubles with each such cut. Each piece is credited as a replayed step would be, at its thinnest liquidity where the real position holds at least the twin's and at its deepest where the twin holds more, so a piece never scores the real position above the steps it stands for. On every swap that crosses a tick, the real position's fee is its exact fee, from its ranges' fee growth inside before and after the swap: what a poke of the position would pay, to the wei. So dust liquidity on every tick changes nothing: in the test worlds a paid win keeps its pay and a no call of -0.091% stays a no call, to a hundred-millionth of the holding (`test/attack/DustTail.t.sol`). The flag alone does not block a gain. Dust still costs swappers gas, a few thousand per tick a tail walks ([`docs/SECURITY.md`](docs/SECURITY.md)).
5. Close. When the race ends, anyone can close it. Both sides are marked at the average price over the race's final window. The twin has two fee credits, its fair share and a larger, stricter one. A win beats the larger. A loss falls below the smaller. Anything between is a no call: no win is recorded, and its shortfall against the stricter credit still counts against the record.
6. Pay or claw back. The hook writes the result to the scorecard, for any contract to read. `ScoredVault` pays the curator 20% of a gain once the running record reaches a new high. A gain counts only up to five times the fees the race really earned, less twenty times the twin's credit on steps where it was thin, so pay on a race can never be more than those fees. A loss counts whole and claws back unvested pay, newest week first. Pay vests linearly, ending 13 weeks after its week. A race with a blocking flag cannot count a gain, and neither can the first move after launch: the launch range was never scored, so beating it earns nothing.

## Scoring any position in the pool

The same race runs for any ordinary Uniswap v4 LP position in a Referee pool, held as a PositionManager NFT. Its owner subscribes up to two of its NFTs in the pool to [`src/periphery/PositionAdapter.sol`](src/periphery/PositionAdapter.sol) and enrols them (`enrolPositions`, the owner or an operator it approved). When it replaces its NFTs, anyone's `sync` opens a race of the new NFTs against the ones it left, credited on the same swaps as the vault's, if the new NFTs hold 2% of the pool's active liquidity in range at the block's opening tick. A race whose liquidity falls under half its size at the move, or is mostly out of range at its mark, is marked `F_ABSENT`; swaps stop reading it, and its seat opens no race for a mark window, so a stranger cannot hold a seat with liquidity that leaves or never trades.

Its card records wins with both bounds, flagged `F_UNPAID`: nothing is ever paid or clawed back on it, and no outside card can mint, burn or vest a vault's shares (`test_anOutsideCard_neverMintsBurnsOrVestsAnything`). An outside owner chooses when it moves and may own the other liquidity, so its record is evidence only against liquidity and flow independent of it. There is no ranking of cards.

## Why it has to be a hook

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

Every swap pays for this. Over an identical hookless swap, with the swap its own transaction so every slot it reads starts cold: 20,414 gas for the first swap of a block in a pool with no owner position, 66,417 with one race open, 308,998 at worst with three one-range races open and up to four crossings, and 918,102 for the worst case measured, past the replay limit with every one-off at once. A longer tail adds gas for each initialized tick it walks: about 9,300 a tick of dust, and about 42,300 a tick while every tick cuts a piece for three racing seats, at most 24 such cuts. `RefereeLens.maxSwapOverhead` publishes a bound of 1,000,000, and `tailTickOverhead` 60,000 more for each initialized tick a swap crosses; [`docs/TESTING.md`](docs/TESTING.md) has the table.

## Who got paid, on real prices

[`evidence/RESULTS.md`](evidence/RESULTS.md) replays real swaps of the Ethereum Uniswap v4 ETH/USDC 0.3% pool, 2026-06-01 to 2026-10-31, 21,221 merged legs, through the real contracts, in a simulated pool with other LPs in it. Depth is the other LPs' liquidity as a multiple of the vault's, and 10x is about the real pool's depth. Each row is one curator strategy, and a depositor who does nothing ends at $1,122,052.

Independent liquidity 10x the vault. Figures are means over 8 draws, range in brackets. Do-nothing and abandon are single runs.

| Curator | Wins / losses / no calls | Net pay to the curator ($) | Depositor against doing nothing ($) | Attacker's net ($) |
|---|---|---|---:|---:|
| Do nothing | 0 / 0 / 0 | 0 | 0 | 0 |
| Honest re-centre | 12.8 / 7.2 / 1.4 | 352 (0 to 901) | -132,098 | 0 |
| Commits and abandons (every race a lapse) | 77.0 / 73.0 / 0.0 | 0 | 0 | 0 |
| Moves every 2 days | 36.0 / 38.0 / 1.0 | 0 | -109,548 | 0 |
| Wash, second wallet | 13.2 / 6.5 / 1.4 | 295 (0 to 952) | -108,583 | -663,052 |
| Flash deposit, own LP, wash | 14.1 / 6.5 / 0.5 | 282 (0 to 912) | -109,240 | -655,483 |
| Griefer, flash LP in the twin | 7.9 / 12.0 / 1.1 | 1 (0 to 4) | -44,417 | -1,228,428 |
| Perfect foresight, tightest range | 79.5 / 62.8 / 8.8 | 11,193 (8,521 to 13,976) | +34,101 | 0 |
| Perfect foresight, same width | 9.6 / 2.4 / 0.8 | 685 (147 to 1,434) | -50,110 | 0 |

Normal re-centring earned little. It won more races than it lost, but summed over the run it did not beat the positions it had left (-0.41% in Referee's running record at 10x, -0.58% at 2x), so most of what it was paid was clawed back: 0.0700% of 0.1051% minted.

Perfect foresight is an upper bound, not a strategy. It sees the future tape, earned $11,193, and left depositors $34,101 ahead of doing nothing. The same-width foresight curator earned $685 while its depositors ended $50,110 behind doing nothing. The score compares a move with the position it left, so a curator can lose to simply holding and still earn pay.

The shallow pool is the case Referee refuses. At 2x depth the perfect-foresight curator earned $0 in all 8 draws even though depositors ended $45,183 ahead of doing nothing. In 57.4 of its 151 races the other liquidity was too thin to credit the twin fairly. The same-width foresight curator, which mostly stayed clear of thin steps (1.1 a run), still earned $641 at 2x.

Wash trading costs far more than it pays. At 10x the wash wallet lost $663,052 and the curator's net pay was $295; at 2x it lost $152,565 and the curator's net pay was $66. Across 88 named attack configurations nothing made a profit ([`test/attack/AttackGrid.t.sol`](test/attack/AttackGrid.t.sol)). That is a grid of chosen attacks, not a proof. Pay on a race is at most that race's real fees.

## How it compares

> On 9 November 2026 we searched the Atrium UHI hook directory export (commit 9c2faeb, UHI1 to UHI10), Uniswap's hooklist (commit f4b5956, 5,019 deployments), GitHub repository and code search, and the web for a hook or vault that keeps a zero-capital copy of the range a manager just left and credits it on the same swaps as the real position. We found none. Keyword search can miss a design described in other words, and this cohort's submissions are not yet public; the nearest work is in the table above.

Referee is also not a naive shadow position. A shadow that reads the pool's fee growth as if it were sitting in the range gets inflated by anyone trading through thin liquidity. [`test/differential/ShadowFixture.t.sol`](test/differential/ShadowFixture.t.sol) runs 40 wash swaps through a range holding only dust: a naive shadow is credited about 122 times what the wash paid (`test_naiveShadow_inflatedByWash`). On the same swaps the twin's trade credit stays at zero, each step's conservative credit is capped at 1.5 times its share, and the race can count no gain (`test_twin_unmovedBySameWash`). With real LPs around it, the twin matches a real LP in a hookless mirror pool to the wei on the in-range cases, and within 2 wei per swap on repeated crossings ([`test/differential/TwinEqualsMirrorLP.t.sol`](test/differential/TwinEqualsMirrorLP.t.sol)).

## Run it

One command brings up the whole thing on a local Anvil with default keys: the contracts, deep independent liquidity, the keeper, the flow bot and a read-only page.

```sh
scripts/demo.sh    # page at http://127.0.0.1:8080, chain at 127.0.0.1:8545
scripts/stop.sh
```

The flow is simulated and the page says so: a bot replays real ETH/USDC swaps from `evidence/tape/`, and chain time is warped so 1-day races finish in minutes. Dollar figures on the page are scaled as if each vault held $1,000,000.

![The demo page](evidence/page.png)

The page a few minutes into a local run: a paid win, a loss that clawed pay back, a lapse, first moves that cannot earn pay, and an outside LP's NFTs scored but unpaid.

Needs Foundry and Python 3. Clone with `git clone --recurse-submodules`, or run `git submodule update --init --recursive` after a plain clone. A cold via-IR build of every test file at once needs more than 6 GB of memory; [`docs/TESTING.md`](docs/TESTING.md) has the one-file-at-a-time route.

```sh
forge build
forge test
scripts/e2e.sh --seeds "0 1 2 3" --days 14    # headless, asserts a win paid, a loss clawed back, a no-call, a lapse and a re-draw
evidence/run.sh                               # rebuilds evidence/RESULTS.md
```

### Deployment

Nothing is deployed to a public testnet yet. Hook, vault and lens addresses, and one transaction per outcome, go in this section when they are. [`docs/DEPLOY.md`](docs/DEPLOY.md) has the deploy steps and what a keeper must allow for.

## Evidence

Numbers come from [`docs/TESTING.md`](docs/TESTING.md) and [`evidence/`](evidence/).

| Check | Result | Command |
|---|---|---|
| Tests | 714 pass, 0 fail (657 unit, 47 fuzz, 10 invariant), fork suite run separately | `forge test` |
| Fuzz | 47 property tests; 64 runs per property by default, about 2,050 under `deep`, all pass | `FOUNDRY_PROFILE=deep forge test --match-test testFuzz` |
| Invariants | 10 named properties, including custody against the PoolManager's positions and claims and that no outside owner's action moves a vault's supply, escrow or marks; default 64 runs x 64 calls, `deep` 256 x 128, all pass | `FOUNDRY_PROFILE=deep forge test --match-path 'test/invariant/*'` |
| Fork | 7 of 7 pass at block 26,300,541: the hook reading a live Arrakis module | `forge test --match-path 'test/fork/*' --fork-url "$ETH_RPC_URL" --fork-block-number 26300541` |
| Symbolic | 6 of 6 Halmos proofs pass on the deployed libraries; the proofs are bounded, at 8-bit to 128-bit widths | `test/symbolic/run.sh` |
| Mutants | 316 of 316 planted mutants killed: 302 in one complete run before the seat-squat fix, and the 14 rows it added or changed after it ([`docs/MUTANTS.md`](docs/MUTANTS.md)) | `python3 -I test/mutants/run.py` |
| End to end | 7 of 7 pass on the final code, 14 days, seeds 0 to 5 and seed 0 again with the same digest: in every seed a win paid, a loss clawed back, a no call, a lapse, a window refused, re-drawn and then moved, and an outside NFT owner scored, unpaid ([`evidence/e2e/RESULTS.md`](evidence/e2e/RESULTS.md)) | `scripts/e2e.sh --seeds "0 1 2 3 4 5 0" --days 14` |

## Trust and assumptions

Referee chooses not to trust a price feed. It assumes a pool with other liquidity and arbitrage, and a vault is only as safe as its pool's price. Where that fails, the damage is capped and measured: a vault moves at most one step per race, and in a pool with no other liquidity an alternating push took 0.15%, 2.1% and 4.1% of the vault per race at the 10-minute, 1-day and 7-day settings. A keeper must compare the pool's price to an outside market before every commit and execute, and skip when the pool is off by more than the fee.

Exits cannot be blocked: the hook has no liquidity flags, and the vault calls it only inside `try` during a withdrawal, so a withdrawal works even when the hook reverts every call (`test_withdraw_worksWhileHookRevertsEveryCall`). Deposits pause while a commit is pending, from the commit until the move or its lapse block, and from the mark window's start until the race closes; exits do not. A deposit is refused at a price more than a quarter of the fee from its block's opening price, so a push in its own block cannot sandwich it; against a push held across a block boundary, its `max0` and `max1` must come from a fresh quote. A deposit or an exit after the move moves a score only by rounding on dust steps: every step is scored with the vault at its size at the move.

Only a vault from `VaultFactory` can launch a Referee pool, so Referee scores new pools and cannot attach to an existing one. The score is against the curator's own last position over one horizon, not against holding. Two more seats in each pool can score outside positions (an Arrakis module or an owner's PositionManager NFTs); the vault's seat is never theirs, and they are never paid.

[`docs/SECURITY.md`](docs/SECURITY.md) lists every limit, what it costs and the test that pins it.

## Partners, credits and license

No partner integrations.

[`src/periphery/ArrakisAdapter.sol`](src/periphery/ArrakisAdapter.sol) is a read-only adapter that lets the hook watch an Arrakis module placed in a Referee pool. It is tested only on a pinned mainnet fork. [`src/periphery/PositionAdapter.sol`](src/periphery/PositionAdapter.sol) lets it watch an owner's Uniswap v4 PositionManager NFTs, tested against a locally deployed PositionManager from v4-periphery. Outside owners like these are scored and never paid.

Dependencies: [Uniswap v4-core](https://github.com/Uniswap/v4-core) at `bea7f6d` and [v4-periphery](https://github.com/Uniswap/v4-periphery) at `c6e4754`, [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) at `b5f1057` (v1.3.0-rc.0) for `BaseHook`, and [forge-std](https://github.com/foundry-rs/forge-std) at `1de6eec`. The price tape comes from public Swap events of the Uniswap v4 PoolManager on Ethereum.

MIT, see [`LICENSE`](LICENSE).
