# Referee

![Referee](app/public/og.png)

Your LP manager gets paid whether its moves help you or not. Referee pays it only for moves that beat the range it left.

- **Demo video (3:54):** [youtu.be/sFqhAd_dxRI](https://youtu.be/sFqhAd_dxRI)
- **Slides:** [Referee, UHI11 hookathon](https://docs.google.com/presentation/d/1TpwNEkctNGEp6DjgQlzXRmQosemjF7sk6wrxQSdJgYQ/edit?usp=sharing)
- **Live app:** [referee.aryankumar.dev](https://referee.aryankumar.dev), reading Unichain Sepolia from your browser
- **Check it in a few minutes:** [`REVIEWERS.md`](REVIEWERS.md) lists six claims and the test behind each

Built for the Uniswap Hook Incubator UHI11 hookathon, theme Active Management and Curated Liquidity.

## The problem

A vault curator moves your Uniswap position between price ranges and is usually paid a flat share of the fees, whatever
its moves did. Nothing on chain tells depositors whether a move helped them.

Over five months of real ETH/USDC swaps replayed through this repo, a flat 20% fee would have paid an honest
re-centring curator $35,935 while its moves left depositors $129,188 behind simply holding. Referee paid the same
curator $723, so its depositors kept $35,212 more ([`evidence/RESULTS.md`](evidence/RESULTS.md)).

## At a glance

- **The idea.** When the curator moves, the hook keeps a copy of the range it left, the twin. The twin holds no money,
  but the hook credits it on the same swaps as the real position. The vault pays only when the move beat the twin.
- **The hook.** `afterInitialize`, `beforeSwap`, `afterSwap` and `beforeDonate`. No liquidity callbacks, so it can never
  block a deposit or an exit.
- **The pay.** 20% of a counted gain, capped by the fees the race earned, vesting over 13 weeks. A loss claws back
  unvested pay, and a record 3% below its best fires the curator.
- **Live.** Unichain Sepolia, 22 source-verified contracts, every outcome on chain ([below](#live-on-unichain-sepolia)).
- **Proof.** 760 tests pass and catch all 342 planted bugs; the twin matches a real LP in a hookless pool to the wei in
  range.

Contents: [How it works](#what-referee-does) · [Live](#live-on-unichain-sepolia) · [Why a hook](#why-it-has-to-be-a-hook)
· [What is new](#what-is-new) · [If the curator goes rogue](#if-the-curator-goes-rogue) · [Proof](#proof) ·
[Gas](#gas) · [Limits](#limits) · [Code map](#code-map) · [Hookathon window](#hookathon-window) ·
[Credits](#partner-integrations-and-credits) · [Run it](#run-it)

## What Referee does

Referee is a Uniswap v4 hook that scores each move a curator makes. Each move starts a race between the real position
and the twin, on the same swaps, inside each swap. When the race ends, the hook writes on chain whether the move beat
the range it left. `ScoredVault`, the reference vault, pays the curator from that result.

![One move, start to finish: commit, drawn window, move, race, close, pay or claw back. The same swaps credit the real position and the twin.](docs/diagrams/race.svg)

1. **Commit.** The curator commits to a new range.
2. **Drawn window.** A block hash picks the block the curator may move in, 10 to 199 blocks after the commit, and the
   window is that block and the next 30, so the curator cannot pick its moment. A commit not executed in its window
   lapses and is scored against the committed range, and a lapse never counts as a gain. If a pushed price refused every
   block of the window, anyone can call `redraw()` for a fresh draw instead.
3. **Move.** The vault burns its ranges, mints the committed range and puts the rest in a side range. It never trades.
   The hook opens a race.
4. **Race.** Every swap credits the real position and the twin. A swap that crosses ticks is replayed step by step,
   exactly, up to 4 crossings or 8 steps; past that the rest is walked tick by tick and the race is flagged `F_APPROX`.
5. **Close.** When the race ends (10 minutes, 1 day or 7 days, set per pool), anyone can close it. Both sides are
   marked at the average price over the race's final window. The twin has two fee credits, a fair one and a stricter
   one. Beating the stricter is a win, falling below the fair is a loss, and anything between is a no call.
6. **Pay or claw back.** The vault pays the curator 20% of a counted gain once its running record reaches a new high,
   vesting over 13 weeks. A gain counts at most five times the fees the race really earned, so pay on a race is at most
   that race's fees. A loss claws back unvested pay, newest week first. The first move after launch earns nothing, since
   the launch range was never scored.

The same race runs for an ordinary LP's PositionManager NFTs in a Referee pool. The owner enrols up to two NFTs through
[`PositionAdapter`](src/periphery/PositionAdapter.sol), and each replacement is scored against the NFTs it replaced.
These outside cards are flagged `F_UNPAID`: nothing is ever paid or clawed back on them, and they cannot mint, burn or
vest a vault's shares (`test_anOutsideCard_neverMintsBurnsOrVestsAnything`).

[`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) has the contracts, the price rules and the replay limit.

## Live on Unichain Sepolia

Referee runs in real time on Unichain Sepolia (chain 1301), against Uniswap's own PoolManager and PositionManager there.
All 22 contracts of the deployment are source-verified on Blockscout. A bot replays the real ETH/USDC tape at four times
real speed, the two tokens are free-mint test tokens, and no block is warped. [`docs/DEPLOYMENTS.md`](docs/DEPLOYMENTS.md)
has every address, vault and wallet, what went wrong along the way, and the cost.

| Contract | Address |
|---|---|
| RefereeHook | [`0xD8734eD79f838b897E4190eb2D5435D6Cc5E90E0`](https://unichain-sepolia.blockscout.com/address/0xD8734eD79f838b897E4190eb2D5435D6Cc5E90E0) |
| VaultFactory | [`0xDbd2480A6bf3de839c39AE44743F6F7670409b0e`](https://unichain-sepolia.blockscout.com/address/0xDbd2480A6bf3de839c39AE44743F6F7670409b0e) |
| RefereeLens | [`0x1c056459Eb8AA347445bcf2219a557B3Be91A8d1`](https://unichain-sepolia.blockscout.com/address/0x1c056459Eb8AA347445bcf2219a557B3Be91A8d1) |
| The `open` vault, with room for anyone's deposit | [`0x61DDde205c5fA43D9f55125EBe0bC3E9b19B10B2`](https://unichain-sepolia.blockscout.com/address/0x61DDde205c5fA43D9f55125EBe0bC3E9b19B10B2) |
| PoolManager (Uniswap) | [`0x00B036B58a818B1BC34d502D3fE730Db729e62AC`](https://unichain-sepolia.blockscout.com/address/0x00B036B58a818B1BC34d502D3fE730Db729e62AC) |

Every outcome happened on chain. The full list, oldest first, is in
[`docs/DEPLOYMENTS.md`](docs/DEPLOYMENTS.md#outcomes-on-chain).

| Outcome | Vault | Transactions |
|---|---|---|
| Paid win | `scenario` | race closed as a win [`0xa16df7a8…`](https://unichain-sepolia.blockscout.com/tx/0xa16df7a8f2728ef9ed37cbdd4067ffbe00ec2eaaa353b057c4a76209aa6f836b), pay of 0.3195% of the vault [`0x0c3f6492…`](https://unichain-sepolia.blockscout.com/tx/0x0c3f649268472da909d808e346e94976c97371128fb1e075902489d618e067ff) |
| Loss, pay clawed back | `scenario` | race closed as a loss [`0x9ecb5fe2…`](https://unichain-sepolia.blockscout.com/tx/0x9ecb5fe25c9b7735a1da01654d1ba3687cebff660e8d3035077c6e556464f2da), the same 0.3195% clawed back [`0x8d17cdc6…`](https://unichain-sepolia.blockscout.com/tx/0x8d17cdc6a29911d301fe88cdd1eaef21dd2dd9c0d6f0d6c55f31d96b7fc4e1fe) |
| No call | `scenario` | race closed [`0x595be8db…`](https://unichain-sepolia.blockscout.com/tx/0x595be8db543fa189a84580eec4309e4ca91cde62f275b32b120e7c03e07f5afe) |
| Window refused, re-drawn, moved | `scenario` | `redraw()` [`0xc1b955a5…`](https://unichain-sepolia.blockscout.com/tx/0xc1b955a5d2f2d9fd36b2f5ed645f841cbba58d3c6ef409b2bf557b105effe4ee), the re-drawn commit moves [`0x35d3dc45…`](https://unichain-sepolia.blockscout.com/tx/0x35d3dc454dba8a6244aad579d9ba4717d8d93efe91d9d37fa22c9fbf0dd04c4e) |
| Lapse | `lazy` | `lapse()` [`0xc1bf3f30…`](https://unichain-sepolia.blockscout.com/tx/0xc1bf3f303c35013d87b4ffd6d79c138c01537f08ee18ec91f8b55544df7fc920), lapse race closed with no gain counted [`0x9d8ed837…`](https://unichain-sepolia.blockscout.com/tx/0x9d8ed83765e5d5b877b2c4075d1fa1b92d2c270bc6917877be29d5e67db3a051) |
| Reckless curator fired, depositor exits | `reckless` | fourth loss [`0x585a25b5…`](https://unichain-sepolia.blockscout.com/tx/0x585a25b5b4464f1dc2dfb3fba6c21aa56f66b9e665cac766ac0fe712937094b5), a stranger's `fire()` [`0xf24780b4…`](https://unichain-sepolia.blockscout.com/tx/0xf24780b4a676ef1170046f347766a30bb6b1d1c3f90c45630c6ff80001152967), the depositor's withdrawal [`0x3f64ed1d…`](https://unichain-sepolia.blockscout.com/tx/0x3f64ed1d9293a52d699aab5873c314c85d7be70cb5021db216b78935b94df7da) |
| Outside NFT scored, unpaid | `book` | race closed as a win, flagged `F_UNPAID` [`0x1ffd0254…`](https://unichain-sepolia.blockscout.com/tx/0x1ffd02543690b79a859ca4ae2127e039869b6727f172bcd04a2d20758bed5e12) |

The web app in [`app/`](app/README.md) opens on a landing page whose numbers are read from the chain as it loads, and
the app at `/app` reads every vault, race, scorecard and firing, and connects a browser wallet to mint test tokens,
deposit into the `open` vault, withdraw, close a race or fire a curator. Run it locally; you need a little Unichain
Sepolia ETH for gas, and the deposit panel mints the tokens.

```sh
cd app && npm install && npm run build && npm run preview    # http://127.0.0.1:4174, the app at /app
```

![The web app's landing page, with its numbers read from Unichain Sepolia](evidence/live/app.png)

## Why it has to be a hook

The twin holds no liquidity, so the pool owes it nothing. Only code that runs inside every swap can credit it. Every
swap in a Referee pool, from any router or contract, runs the hook's `beforeSwap` and `afterSwap`, so the twin is
credited on exactly the flow the real position saw and nobody can trade in the pool around the scoring. A router or an
off-chain scorer sees only the trades sent through it. The hook needs no hook data from the swapper.

![Every swap passes through the hook: beforeSwap reads, afterSwap credits the real position and the twin](docs/diagrams/hook.svg)

| v4 feature | What Referee does with it | What a vault alone could not do |
|---|---|---|
| `beforeSwap` | Reads price, fee growth and the watched positions before every swap, and opens a lapse that is due | A vault runs only on its own transactions, so it never sees someone else's swap as it happens |
| `afterSwap` | Credits the real position and the twin from the fee that swap paid | The twin holds no liquidity, so crediting it takes code inside the swap |
| `afterInitialize` | Ties the pool to its vault's race length and mark window | A vault cannot set a rule the pool applies on every later swap |
| `beforeDonate` | Refuses donations, so fees during a race come only from swaps both sides are credited on | A vault cannot stop someone donating to its pool |
| Transient storage | Carries the before-swap readings to `afterSwap` within the swap | Only a hook sits on both sides of the swap |
| `extsload`, `exttload` | Reads pool state from the PoolManager in one call, and refuses a scoring call made inside an unlock | Cost and safety details of sitting inside the swap |
| ERC-6909 claims, flash accounting | `ScoredVault` nets each move inside one unlock and keeps idle balances as claims | Vault side, not hook side |

The hook sets four flags: `afterInitialize`, `beforeSwap`, `afterSwap` and `beforeDonate`. It has no liquidity flags,
so it cannot touch deposits or exits. It inherits OpenZeppelin's `BaseHook`.

## What is new

Comparing a manager with what it held before is an old idea: the
[Return Gap](https://wrds-www.wharton.upenn.edu/pages/wrds-research/macros/wrds-macros-return-gap/) (Kacperczyk, Sialm
and Zheng, RFS 2008) compares a fund with its previously disclosed holdings. What Referee adds is narrower: a
zero-capital copy of the range just left, matched in value at the move, credited step by step inside the swap, and
driving capped pay in both directions. Next to real LPs, the twin earns what a real LP earns in a hookless mirror pool on
the same swaps, to the wei in range and within 2 wei a swap across ticks
([`TwinEqualsMirrorLP.t.sol`](test/differential/TwinEqualsMirrorLP.t.sol)). On 9 November 2026 we searched the Atrium
UHI1 to UHI10 hook directory, Uniswap's hooklist, GitHub and the web for a hook or vault that does this, and found none.

### A wash through dust

A common way to track a position that holds no money is a dust probe: a tiny real position whose fee growth is scaled
up by a virtual liquidity. Wash trading through a range that holds only dust inflates it. The twin does not move.

![Wash trading can't buy a score: a dust-probe shadow credits 122 times what the wash paid, the twin credits 0](docs/diagrams/wash.svg)

| On the same 40 wash swaps through a range holding only dust | Credited | Test |
|---|---|---|
| A dust-probe shadow, fee growth times liquidity | About 122 times what the wash paid | [`test_naiveShadow_inflatedByWash`](test/differential/ShadowFixture.t.sol) |
| Referee's twin | Trade credit 0; each step's stricter credit capped at 1.5 times its share; the race counts no gain | [`test_twin_unmovedBySameWash`](test/differential/ShadowFixture.t.sol) |

### Flat fee, full-range par, or Referee

Real swaps of the Ethereum Uniswap v4 ETH/USDC 0.3% pool, 1 June to 31 October 2026 (21,221 merged legs), replayed
through these contracts, with other liquidity 10 times the vault's, about the real pool's depth. A depositor who does
nothing ends at $1,122,052. Each row is one curator strategy: means over 8 draws, and a single run for "does nothing".

![A flat fee pays for moves that lose money: $35,935 against Referee's $723 for the same honest manager](docs/diagrams/money.svg)

| Curator | Wins / losses / no calls | Depositor against doing nothing ($) | Flat 20% of fees ($) | 20% of fees above full-range par ($) | Referee paid ($) |
|---|---|---:|---:|---:|---:|
| Does nothing | 0 / 0 / 0 | 0 | 12,084 | 9,175 | 0 |
| Honest re-centre | 12.6 / 7.5 / 0.9 | -129,188 | 35,935 | 33,027 | 723 |
| Moves every 2 days | 36.0 / 38.0 / 1.0 | -109,649 | 37,577 | 34,669 | 0 |
| Wash, second wallet | 12.9 / 6.9 / 1.1 | -105,454 | 41,280 | 37,618 | 597 |
| Griefer, flash LP in the twin | 7.8 / 11.6 / 1.2 | -41,986 | 55,133 | 50,803 | 2 |
| Perfect foresight, same width | 8.0 / 2.0 / 1.0 | -22,787 | 37,118 | 34,210 | 669 |
| Perfect foresight, tightest range | 79.6 / 62.8 / 8.6 | +34,093 | 107,535 | 104,627 | 11,112 |

- A flat fee pays for fees any LP would have earned. Full-range par pays the curator that does nothing $9,175, because
  its starting range earned $60,418 in fees against $14,542 for a passive full-range LP. Paying 20% of value above full
  range pays the losers nothing but still pays it $2,374. Referee pays it nothing.
- Pay is a transfer. The honest curator's depositors are still $129,188 behind holding; Referee stops paying for that,
  it does not undo it.
- The score compares a move with the range it left, not with holding, so a curator can lose to holding and still be
  paid: the same-width foresight curator got $669 while its depositors ended $22,787 behind. Perfect foresight reads the
  future tape; it is an upper bound, not a strategy.
- Wash trading costs more than it pays: the wash wallet lost $678,562 for $597 of curator pay. None of the 88 named
  attack configurations in [`AttackGrid.t.sol`](test/attack/AttackGrid.t.sol) made a profit. That is a grid of chosen
  attacks, not a proof.
- In a shallow pool, other liquidity 2 times the vault's, the tightest-range foresight curator is paid $0 and fired, at
  races 51 to 55 of 151 in all 8 draws: the thin-step rule cuts its gains and not its losses.

[`evidence/RESULTS.md`](evidence/RESULTS.md) has every strategy at both depths, with each attacker's net and the
value-above-par column. `evidence/run.sh` rebuilds it.

### Two common questions

**Is skill too noisy to pay on?** Referee pays only for gains that hold: pay vests over 13 weeks, a later loss claws
back what has not vested, and a race can never pay more than the fees it earned. A lucky gain that reverses is paid
back.

**Who protects the depositor?** Referee is a scoring and pay layer, not a floor. It stops paying for moves that did not
help, but it does not cover a loss. A bonded vault can cover that, and Referee's scorecard could sit under one.
[`evidence/RESULTS.md`](evidence/RESULTS.md) shows every strategy against full-range par as well.

## If the curator goes rogue

| It tries to | What stops it | Test |
|---|---|---|
| Block depositors' exits | The hook has no liquidity flags, and the vault calls it only inside `try` during a withdrawal | [`test_withdraw_worksWhileHookRevertsEveryCall`](test/vault/Vault.t.sol) |
| Take the funds | The vault never trades and `execute` moves no token to the curator; custody always equals the PoolManager positions and claims | [`invariant_custodyEqualsPoolManagerPositionsAndClaims`](test/invariant/RefereeInvariant.t.sol) |
| Be paid more than the race earned | A counted gain is at most five times the race's real fees, and pay is 20% of a counted gain | [`testFuzz_aGainNeverAboveFiveTimesTheRealFees`](test/unit/ScoreLib.t.sol) |
| Keep pay after losing | A loss claws back unvested pay, newest week first; pay vests over 13 weeks | [`test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent`](test/vault/Pay.t.sol) |
| Sandwich a deposit | A deposit is refused at a price more than a quarter of the fee from its block's opening price | [`test_aDepositSandwichedInItsOwnBlock_isRefused`](test/attack/DepositSandwich.t.sol) |
| Pick the moment of its move | It commits first, and a block hash draws the window it may move in | [`test_window_ignoresDueHashesBeforeMinWait`](test/vault/DrawWindow.t.sol) |
| Move at a price it pushed | Bounded, not prevented: the guards hold a push at the commit to 60 ticks and its choice of moment in the window to the fee. The outside-price check runs in the curator's own keeper, so against a hostile curator only the on-chain guards and other LPs' arbitrage apply | [`test_whatStaysOfTheHeldPush_*`](test/attack/PushGuards.t.sol), keeper [`GateTests`](bots/tests/test_keeper.py) |
| Manage far more than it has earned | Deposits stop at ten times its own seed plus a hundred shares for each pay share it has earned and kept; exits never check it | [`test_aPaidWin_raisesCapacityByAHundredTimesItsPay`](test/vault/RecordCapital.t.sol) |
| Keep managing after losing | Fired once its record is 3% below its best: its commits and new deposits revert, and anyone can take both ranges out of the pool as idle claims | [`test_aRecklessCurator_losingThreeRaces_isFired_andDepositorsExitAtFullValue`](test/attack/RecordAttacks.t.sol) |

**Firing.** The vault keeps one number for its curator: its drawdown, how far its record sits below its best. Each loss
adds that race's loss against the twin's fair credit, at most 1% of the holding a race. A counted gain takes it back
down, never below zero. A lapse adds nothing, so a stranger who forces lapses cannot fire anyone. At 3% the curator is
fired for good: its commits and deposits revert `Fired`, anyone can call `fire()` to park both ranges as idle claims,
and every holder exits with its share. Withdrawals never read the drawdown. Over the five months of real swaps no
honest, washing, griefed or lazy curator came closer than 1.10% below its best. On Unichain Sepolia the `reckless`
curator lost four races and a stranger's `fire()` parked its vault (table above).

**Capacity.** A vault takes deposits up to ten times its curator's seed, plus a hundred shares for each pay share the
curator has earned and kept. A curator grows only by being paid, and pay comes only from counted gains.

## Proof

| Check | Result | Command |
|---|---|---|
| Tests | 760 pass, 0 fail: 693 unit, 51 fuzz, 16 invariant. Fuzz runs 64 times a property by default and about 2,050 under the `deep` profile; invariants 64 runs of 64 calls, `deep` 256 of 128 | `forge test` |
| Fork | 7 of 7 pass: the hook reading a live Arrakis module on an Ethereum mainnet fork at block 26,300,541, through the keyless RPC `https://eth.drpc.org` | `forge test --match-path 'test/fork/*' --fork-url https://eth.drpc.org --fork-block-number 26300541` |
| Symbolic | 6 of 6 Halmos proofs pass on the deployed libraries, at bounded widths | `test/symbolic/run.sh` |
| Mutants | 342 of 342 planted bugs caught; [`docs/MUTANTS.md`](docs/MUTANTS.md) gives the commit each row last ran on | `python3 -I test/mutants/run.py` |
| End to end | Seed 0 for 14 days, from a fresh clone, on the final contracts: a win paid, a loss clawed back, a no call, a lapse, a refused window re-drawn and moved, an outside NFT scored and unpaid, and a reckless curator fired by a public `fire()` at block 2147, its depositor out a block later ([`evidence/e2e/RESULTS.md`](evidence/e2e/RESULTS.md)) | `scripts/e2e.sh --seeds 0 --days 14` |
| Live testnet | Every outcome above, in real time on Unichain Sepolia | [`docs/DEPLOYMENTS.md`](docs/DEPLOYMENTS.md) |
| Web app | 17 Playwright tests, headless: 7 on a local Anvil chain (the landing page, mint, approve, deposit, withdraw, close a race, fire a curator) and 10 read-only against Unichain Sepolia (the landing page's live numbers and mascot, every page, a refusing RPC) | `npm run test:e2e:local`, `npm run test:e2e:live` in `app/` |
| Bots | 62 unit tests for the keeper and the bots | `bots/.venv/bin/python -m unittest discover -s bots/tests -p 'test_*.py'` |
| CI | GitHub Actions on every push: one job per test directory, the fork suite, `forge fmt --check`, a forbidden-opcode grep and contract sizes | [`.github/workflows/ci.yml`](.github/workflows/ci.yml) |

[`docs/TESTING.md`](docs/TESTING.md) has the test layout, every gas case, the contract sizes and how much memory each
build needs.

## Gas

Every swap in a Referee pool pays for the scoring. Measured with each swap its own transaction (`forge test --isolate`),
against an identical pool with no hook, first swap of a block ([`test/hook/Gas.t.sol`](test/hook/Gas.t.sol)):

| Swap, first of its block | Plain v4 swap, no hook | Referee adds | Added cost on Unichain |
|---|---:|---:|---:|
| No race open | 122,534 | 20,414 (17%) | 0.005 US cents |
| One one-range race open | 119,702 | 66,417 (55%) | 0.017 US cents |
| Three two-range races open | 119,699 | 200,641 (168%) | 0.051 US cents |

A swap past the replay limit, with every one-off cost at once, adds 918,102 gas, about 0.23 US cents. A long tail adds
gas for each initialized tick it walks; `RefereeLens` publishes the bound, 1,000,000 gas plus 60,000 a tick. The cents
use Unichain mainnet's gas price of 0.0015 gwei and the Chainlink ETH/USD feed on Unichain at $1,685.83, both read at
block 64,893,655 on 25 November 2026. The hook adds execution gas only, so the L1 data fee does not change.

## Limits

- **Trust.** Referee reads no price feed. It assumes a pool with other liquidity and arbitrage, and a vault is only as
  safe as its pool's price. A keeper must compare the pool's price with an outside market before every commit and
  execute, and skip when the pool is off by more than the fee.
- **Empty pools.** With no other liquidity anyone can move the price for gas. An alternating push took 0.15%, 2.1% and
  4.1% of the vault a race at the 10-minute, 1-day and 7-day settings; at 7 days it fires the curator after five races
  and the parked vault loses no more. Three pushes held through mark windows can fire a curator there. With other
  liquidity and an arbitrageur every 5 blocks, holding a price through the 10-minute vault's mark window cost over $1M
  per 1% of fair loss on a $1M vault.
- **What is measured.** A move is scored against the range it left over one race, not against holding. Pay is a
  transfer: Referee does not make the moves better.
- **Deposits.** Deposits pause from a commit until its move or lapse, and from the mark window's start until the race
  closes; exits never pause. A deposit's `max0` and `max1` should come from a fresh quote.
- **New pools only.** Only a vault from `VaultFactory` can launch a Referee pool, so Referee cannot attach to an
  existing pool.
- **Past the replay limit.** The rest of the swap is walked at the pool's liquidity, flagged `F_APPROX`, and costs gas
  for each tick.
- **Outside owners.** An outside owner chooses when it moves and may own the other liquidity, so its card is evidence
  only against liquidity and flow independent of it. There is no ranking of cards.
- **Review.** No outside audit. [`docs/SECURITY.md`](docs/SECURITY.md) lists every limit, what it costs and the test
  that pins it.

## Code map

The core runs inside every swap and writes the score. The vault is one client that pays from the score. The periphery
only reads.

| Part | Where | Lines |
|---|---|---:|
| The hook | [`src/core/RefereeHook.sol`](src/core/RefereeHook.sol) | 972 |
| Races, scores, one step's credit, the storage map | [`src/core/libraries/`](src/core/libraries) (`RaceLib`, `ScoreLib`, `CreditMath`, `RangeMath`, `Layout`, `Transient`) and [`src/core/types/`](src/core/types) | 1,610 |
| Read-only helpers the hook calls | [`src/core/RefereeReplay.sol`](src/core/RefereeReplay.sol) (a crossing swap, step by step) and [`src/core/RefereeReader.sol`](src/core/RefereeReader.sol) (an owner's positions, an enrolment) | 931 |
| The reference vault | [`src/vault/`](src/vault) (`ScoredVault`, `VaultPlanner`, `VaultFactory`, `DrawLib`, `PayMath`) | 1,434 |
| Periphery | [`src/periphery/`](src/periphery) (`RefereeLens` views, `ArrakisAdapter`, `PositionAdapter`) | 599 |
| Interfaces | [`src/interfaces/`](src/interfaces) | 129 |
| Total | | 5,675 |

Ten minutes in the code:

1. [`src/core/RefereeHook.sol`](src/core/RefereeHook.sol): `getHookPermissions` (line 127) sets `afterInitialize`
   (181), `beforeDonate` (244), `beforeSwap` (253) and `afterSwap` (280). The last two run on every swap, through
   `_beforeRacingSwap` (305) and `_afterRacingSwap` (585).
2. [`src/core/libraries/CreditMath.sol`](src/core/libraries/CreditMath.sol): `twinCredits`, the twin's two credits and
   the 1.5x cap.
3. [`src/core/libraries/ScoreLib.sol`](src/core/libraries/ScoreLib.sol): `verdict`, win, loss and no call, and where a
   gain is blocked.
4. [`test/differential/TwinEqualsMirrorLP.t.sol`](test/differential/TwinEqualsMirrorLP.t.sol): the twin against a real
   LP in a hookless mirror pool.
5. [`test/differential/ShadowFixture.t.sol`](test/differential/ShadowFixture.t.sol): a dust-probe shadow against the
   twin on the same wash.
6. [`test/invariant/RefereeInvariant.t.sol`](test/invariant/RefereeInvariant.t.sol):
   `invariant_custodyEqualsPoolManagerPositionsAndClaims`.
7. [`docs/SECURITY.md`](docs/SECURITY.md): the limits, the design costs and the griefing paths.

Also: [`app/`](app/README.md) the web app, [`bots/`](bots) the keeper and the bots, [`script/`](script) the deploy,
[`evidence/`](evidence) the replay of real swaps.

## Hookathon window

- Start commit: [`73ba73a`](https://github.com/aryan877/referee/commit/73ba73a), 23 November 2026, this repository's
  first commit. It is the code exactly as it stood before the window opened on 16 November; every commit after it is
  window work.
- End commit: the commit tagged `hookathon-end`, also given in the submission form. Every change in the window as one
  diff: [`73ba73a...hookathon-end`](https://github.com/aryan877/referee/compare/73ba73a...hookathon-end).
- Returning participant: the author was in UHI9 and UHI10. Referee shares no code with those submissions or any other
  judged one.
- New in the window:
  - Deposit guard: a deposit is refused when the price is more than a quarter of the fee from its block's opening
    price, so a push in the deposit's own block cannot sandwich it (`ad09a5b`).
  - Horizon TWAP: the mark is checked against the mean tick over the race's last short window instead of the one tick
    at the race's end (`4bbe281`).
  - Exact-fee tail walk: a swap past the replay limit is walked tick by tick, and the real position is booked its exact
    fee (`c6ac35a`, `4cd1383`).
  - Cleanup: the hook reads the PoolManager through v4-core, which took the source from 37 assembly blocks to 6
    (`c2956fb`); then one copy of each shared helper, plain names and three folders (`d0f4d18`, `7ae75ec`, `bb30a1c`).
  - Seat-squat fix: an outside owner keeps a racing seat only with liquidity in range that stays in the pool
    (`74df069`).
  - Firing: a curator whose record falls 3% below its best is fired, and anyone parks its ranges as idle claims
    (`3504171`), with a reckless curator's firing end to end (`2edc5cb`).
  - Capacity: deposits stop at ten times the seed plus a hundred shares per pay share kept (`5fada3d`).
  - Full-range par columns in the replay of real swaps (`d10dc51`).
  - The web app (`a90960e` and after) and the live bots (`ad7ef37`).
  - Live on Unichain Sepolia: the deployment and every outcome on chain (`d637fd0`).

## Partner integrations and credits

No partner integrations.

- [`src/periphery/ArrakisAdapter.sol`](src/periphery/ArrakisAdapter.sol) lets the hook read an Arrakis module placed in
  a Referee pool, read-only. It is tested only against a public Arrakis module on a pinned Ethereum mainnet fork. There
  is no partnership with Arrakis.
- [`src/periphery/PositionAdapter.sol`](src/periphery/PositionAdapter.sol) lets the hook read an owner's Uniswap v4
  PositionManager NFTs, tested against a locally deployed PositionManager from v4-periphery and live against Uniswap's
  PositionManager on Unichain Sepolia. Outside owners like these are scored and never paid.
- Built on [Uniswap v4-core](https://github.com/Uniswap/v4-core) (`bea7f6d`) and
  [v4-periphery](https://github.com/Uniswap/v4-periphery) (`c6e4754`, `LiquidityAmounts`, and `PositionManager` for the
  demo and tests), [OpenZeppelin uniswap-hooks](https://github.com/OpenZeppelin/uniswap-hooks) (`b5f1057`,
  v1.3.0-rc.0) for `BaseHook`, [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts) as
  vendored by v4-core for `StorageSlot` and `Create2`, and [forge-std](https://github.com/foundry-rs/forge-std)
  (`1de6eec`).
- Tests and the local demo use v4-core's test utilities (`Deployers`, with its `PoolSwapTest` and
  `PoolModifyLiquidityTest` routers), [solmate](https://github.com/transmissions11/solmate)'s `MockERC20` as vendored by
  v4-core, and the [Permit2](https://github.com/Uniswap/permit2) interface vendored by v4-periphery for the local
  PositionManager. The bots use [web3.py](https://github.com/ethereum/web3.py). The web app uses
  [Vite](https://vite.dev), [React](https://react.dev), [wagmi](https://wagmi.sh), [viem](https://viem.sh),
  [RainbowKit](https://rainbowkit.com) and [Tailwind CSS](https://tailwindcss.com).
- No code was copied from a template, workshop or other project. The hook-address salt search in `script/Deploy.s.sol`
  and `test/utils/RefereeBase.sol` is a short loop written for this repo that does what v4-periphery's `HookMiner` does.
- The price tape in `evidence/tape/` comes from public Swap events of the Uniswap v4 PoolManager on Ethereum.

## Run it

Needs Foundry 1.3.2 (the version CI pins), Python 3, and Node 22 for the web app. Clone with
`git clone --recurse-submodules`, or run `git submodule update --init --recursive` after a plain clone.

The whole system on a local Anvil chain with default keys: the contracts, deep independent liquidity, the keeper, a
flow bot replaying the real tape with chain time warped, and a read-only page.

```sh
scripts/demo.sh    # page at http://127.0.0.1:8080, chain at 127.0.0.1:8545
scripts/stop.sh
```

The six claims in [`REVIEWERS.md`](REVIEWERS.md) in one command. Sparse mode is on in `foundry.toml`, so this compiles
only the files these tests need:

```sh
forge test --match-path 'test/{vault/Vault,differential/TwinEqualsMirrorLP,differential/ShadowFixture,unit/ScoreLib,attack/SeatSquat,hook/Enrol,attack/RecordAttacks}.t.sol'
```

Everything. The tests build with via-IR, as deployed, which needs a lot of memory; build one test directory at a time
as below, or one file at a time on a machine with less than 16 GB
([`docs/TESTING.md`](docs/TESTING.md#commands) has the measured memory and time):

```sh
for d in unit differential invariant fork hook vault attack; do forge build "test/$d"; done
forge test
scripts/e2e.sh --seeds 0 --days 14    # headless, about 12 minutes, every outcome and a firing
evidence/run.sh                       # rebuilds evidence/RESULTS.md
```

## License

MIT, see [`LICENSE`](LICENSE).
