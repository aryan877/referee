# Deploying

`script/Deploy.s.sol` deploys, in one broadcast from the deployer:

1. `RefereeReplay`, `RefereeReader`, `ArrakisAdapter` (reading only modules the Arrakis meta-vault factory at
   `ARRAKIS_FACTORY` lists), `VaultPlanner`, `VaultFactory` pinned to the hash of `ScoredVault`'s creation code, and
   `PositionAdapter` for the PositionManager at `POSITION_MANAGER` (on chain 31337 the script deploys a PositionManager).
2. The linked libraries `ScoreLib` and `RaceLib` (forge links and deploys them).
3. `RefereeHook` through the CREATE2 deployer `0x4e59b44847b379578588920cA78FbF26c0B4956C`, at a salt mined by the
   script so the address carries exactly the flags `0x10E0` (`afterInitialize`, `beforeSwap`, `afterSwap`,
   `beforeDonate`). `BaseHook`'s constructor checks them again. The hook seats only vaults the factory created.
4. The deployer pins the hook on the factory, once, so `create` launches on no other hook.
5. `RefereeLens`.

Then the curator, in its own broadcast, calls `VaultFactory.create` for each pool, which deploys a vault curated by the
caller and launches (initializes) its pool in the same call:

| Horizon | Mark window | Fee | Tick spacing | Max width |
|---|---:|---:|---:|---:|
| 10 minutes | 150 s | 500 | 10 | 400 ticks |
| 1 day | 30 minutes | 3,000 | 60 | 2,400 ticks |
| 7 days | 30 minutes | 6,000 | 120 | 4,800 ticks |

Each vault seeds a range of 20 tick spacings on either side of the starting price from its curator, who approves the
factory, which pulls the seed during the launch. A pool key that is already initialized reverts the launch, and so
does a fee above 60 bp (`FeeTooHigh`): the execute guard's 0.6% cap then never sits inside the pool's no-arbitrage band.

A separate account (`LP_KEY`) then deploys `DepthLP`, an owned helper, and adds full-range liquidity of twice the
vault's to each pool. Nothing on chain reads it: a demo pool needs other LPs because a vault with no one beside it counts
no gain and its price has no market. The LP account approves `DepthLP` for both tokens and needs enough of them for
three full-range positions.

An NFT owner joins by subscribing up to two of its PositionManager NFTs in the pool to `PositionAdapter`
(`PositionManager.subscribe(tokenId, adapter, "")`) and, in a later block, calling `enrolPositions(key, owner)` itself or
through an operator it approved for all its tokens. A move is replacing those NFTs in one block; anyone's `sync` from the
next block opens the race. `script/PositionLP.sol` is such an operator, used by the demo.

Only the curator executes, so the keeper signs `execute()` with the curator's key. The vault never trades: `execute`
takes no arguments, no value and no token approval.

## What a deployment must allow for

- **A keeper must check the pool's price against an outside market before every `commit` and every `execute`**, and
  skip the call when the pool is off the market by more than the fee. In a pool with no independent liquidity, anyone
  can move the price for gas, and a keeper that commits and executes whenever `plan` is ok lets a stranger drain about
  one step every two races: 0.15%, 2.1% and 4.1% of the vault a race for the 10-minute, 1-day and 7-day vaults (the 7-day
  vault's curator is fired after five such races), about
  19%, 2% and 0.6% a day. Depositors should hold a vault only in a pool with independent liquidity and arbitrage.
  The same check keeps an honest curator from being pushed into executed losses, which count toward firing; skipped
  commits and lapses never do.
- **A vault takes deposits up to ten times its seed** (`SEED_LIQUIDITY`, dead shares included) plus a hundred shares
  for each pay share its curator has earned and kept; past that `deposit` reverts `OverCap`. Seed at least a tenth of
  the capital the vault should take at launch: the demo and `scripts/e2e.sh` seed 2e16 of 2e17.
- **A fired curator stays fired.** Once the vault's drawdown reaches 3% below the record's best, `commit` and `deposit`
  revert `Fired`. A keeper or anyone then calls `vault.fire()` once to take both ranges out of the pool as idle claims;
  a second call reverts `NotFired`. Exits keep working before and after. The end-to-end bots script one such curator
  (`reckless` in `bots/referee_bots/scenario.py`): pointed at a public deployment with its own pool, they produce the
  commits, executes and settles of three losing races, the public `fire()` and the depositor's exit. A reverted
  transaction, such as the fired curator's next `commit`, lands only with a fixed gas limit (`cast send --gas-limit`).
- **The first commit waits 15 minutes after the launch.** Until then `commit` reverts `AnchorYoung`: both price
  checkpoints are seeded at the launch and the mean needs that long. A keeper should also retry `AnchorFar`: it means
  the block's opening tick is over 60 ticks from the 30-minute average price, and a griefer's push only makes the commit
  retry.
- **A commit needs no race running**, a lapse race included. The keeper commits after H and after any armed lapse has
  opened and closed.
- **No window is certain.** The draw is 1 in 24 a block from the commit block + 10 to + 199; a commit with no hit,
  about 0.03% of them, has no window and lapses at + 231. The keeper reads `planner.plan(vault)` each block and stops
  at the lapse block.
- **A refused block retries in the next.** `execute` reverts `Refused` when spot is past a quarter of the fee from
  this block's opening price, past the fee from the window's opening price, or that price is over 120 ticks from the
  commit tick. The keeper retries through the window's 31 blocks.
- **A window the price refused is re-drawn, not lapsed.** From the window's last block the keeper reads
  `planner.refused(vault)`; when it is true, anyone's `vault.redraw()` gives the same commit a fresh draw from that block
  and moves its lapse block with it. In a pool with a swap in every block the hook's ring of block-open prices holds the
  drawn block only until the first block after the window, so the keeper sends it in the window's last block; a missed
  re-draw lapses as before. A curator that could have moved and did not still lapses.
- **A vault walks one step per race.** Each vault's `maxStep` is set at its constructor from H: 40 ticks for the
  10-minute vault, 480 for the 1-day vault, 1,000 for the 7-day vault, never under two spacings. With the price more
  than a step past the vault's last range, `execute` places only a one-sided bid of the committed width ending a step
  from that range, and a full-range commit refuses.
- **`hook.settle(vault)` stays under 220k gas**; give a settling or exiting transaction that much more gas than the call
  itself.
- **A curator's mark window** is at least min(5 minutes, H / 4) and a fee is at least 500 pips (5 bp): `create` reverts
  below either.
- **Deposits stop from the mark window's start until the race closes, and while a commit is pending**
  (`commitPending()`: from the commit, across any re-draw, until the move or the lapse block, at most 231 blocks a draw).
  A front end should say so; exits are never affected. Send commits through a private relay where the chain has a
  public mempool: a deposit placed ahead of the commit counts in the race's size even if it leaves right after the move.
- **Tokens that take a fee on transfer are unsupported**: a deposit reverts when the PoolManager is credited less than
  owed.

## Environment

Defaults apply only on chain 31337 (anvil and the in-process simulation). On any other chain the script reverts
`NeedsConfig` unless `SQRT_PRICE_X96`, `SEED_LIQUIDITY`, `POOL_MANAGER`, `POSITION_MANAGER` (or `NO_POSITIONS=true`),
`TOKEN0` and `TOKEN1`, `CURATOR_KEY`, `LP_KEY` and `ARRAKIS_FACTORY` (or `NO_ARRAKIS=true`) are set.

| Variable | Default (chain 31337 only) | Meaning |
|---|---|---|
| `POOL_MANAGER` | deploy a fresh `PoolManager` | Unichain Sepolia: `0x00B036B58a818B1BC34d502D3fE730Db729e62AC` |
| `TOKEN0`, `TOKEN1` | deploy two 18-decimal demo tokens minted to the deployer and fund the curator | Two ERC-20s, `TOKEN0` sorting first; the curator must hold enough of both for its three seeds |
| `CURATOR_KEY` | a local test key (anvil account 1) | The private key that curates all three demo vaults; needs gas and the seed tokens |
| `LP_KEY` | a local test key (anvil account 4) | The account that holds the other full-range liquidity of each pool; the script reverts if it equals the curator key |
| `ARRAKIS_FACTORY` | unset: the adapter accepts no module | The Arrakis meta-vault factory whose modules the adapter may read; `NO_ARRAKIS=true` deploys without one |
| `POSITION_MANAGER` | deploy a v4-periphery PositionManager (no Permit2, no descriptor) | The chain's Uniswap v4 PositionManager whose NFTs `PositionAdapter` reads; `NO_POSITIONS=true` deploys the hook without the NFT route |
| `SEED_LIQUIDITY` | `1e18` | Liquidity of each vault's first range; required off chain 31337 |
| `SQRT_PRICE_X96` | price 1 | Starting price of the three pools (token1 per token0, Q64.96); required off chain 31337 |

## Dry runs (nothing is sent)

Without `--broadcast`, `forge script` only simulates; no transaction leaves the machine.

In-process, no node and no RPC (deploys a fresh PoolManager and demo tokens in the simulation):

```sh
forge script script/Deploy.s.sol
```

Against a local anvil, started for the run and stopped after it:

```sh
anvil --port 8545 &
forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545
kill %1
```

Against Unichain Sepolia state, read-only (still a simulation):

```sh
POOL_MANAGER=0x00B036B58a818B1BC34d502D3fE730Db729e62AC TOKEN0=<token> TOKEN1=<token> \
  CURATOR_KEY=<key> LP_KEY=<key> NO_ARRAKIS=true POSITION_MANAGER=<the chain's PositionManager> \
  SQRT_PRICE_X96=<sqrtPriceX96> SEED_LIQUIDITY=<liquidity> \
  forge script script/Deploy.s.sol --rpc-url https://sepolia.unichain.org
```

## The real deployment

Adding `--broadcast --account <keystore> --sender <address>` (a funded deployer) sends the transactions. Each pool
launch pre-writes the hook's 32-entry ring and race slots once, so the deployer needs enough ETH for three launches plus
the contracts.

The Unichain Sepolia deployment in [`DEPLOYMENTS.md`](DEPLOYMENTS.md) ran these steps. The wallets file is a JSON array
of four `{address, private_key}` objects, in the order deployer, curator, LP, keeper; it stays outside the repo, the
deployer signs from a Foundry keystore, and the bots read keys from the file at run time.

```sh
cd bots && export PYTHONPATH=.
# two free-mint demo tokens, minted to the four wallets, and gas for the curator, LP and keeper
.venv/bin/python -m referee_bots.live setup --rpc https://sepolia.unichain.org --wallets <wallets.json> \
  --fund-curator <wei> --fund-lp <wei> --fund-keeper <wei>
cd ..
# without --broadcast this only simulates against the chain
RPC=https://sepolia.unichain.org WALLETS=<wallets.json> ACCOUNT=<deployer keystore> PASSWORD_FILE=<file> \
  TOKEN0=<token> TOKEN1=<token> scripts/deploy-live.sh --broadcast --slow > .demo/live/deploy.log
# three more 10-minute vaults, deposits to each vault's cap, depth 10x each vault, the outside LP's NFT, web/config.json
bots/.venv/bin/python -m referee_bots.live bootstrap --rpc https://sepolia.unichain.org --wallets <wallets.json> \
  --deploy-log .demo/live/deploy.log --router 0x9140a78c1A137c7fF1c151EC8231272aF78a99A4
# one more 10-minute vault with a large seed and no deposit, so its cap leaves room for anyone's deposit
bots/.venv/bin/python -m referee_bots.live launch --rpc https://sepolia.unichain.org --wallets <wallets.json> \
  --label open --display "Open to deposits, honest 10-minute races" --fee 3300 --seed 1000000000000000000000
# the keeper, flow, poker, book and re-draw probe in real time; stops itself at --floor wei left in the four wallets
bots/.venv/bin/python -m referee_bots.live run --wallets <wallets.json> --floor <wei> --speed 4 \
  --rpc https://unichain-sepolia-rpc.publicnode.com
touch .demo/live/stop     # or kill <pid>: either stops it cleanly after the transactions in flight land
```

`run` replays the tape at `--speed` times real time and never warps the chain. The re-draw probe sends its push from the
LP wallet and reads flashblock pending blocks from `--probe-rpc` (default `https://sepolia.unichain.org`), whose parent
hash decides the draw before the block is sealed.

## The web app

[`app/`](../app/README.md) reads [`app/src/deployments/unichain-sepolia.json`](../app/src/deployments/unichain-sepolia.json),
which `node scripts/sync-deployment.mjs` in `app/` writes from `web/config.json` after a deploy, `bootstrap` or `launch`.

## The read-only page

`web/index.html` reads `web/config.json`: the RPC, the deployed addresses, the pools and `deploy_block`, the block the
hook was deployed in. The page reads pay logs from `deploy_block` to the latest block in pages of at most 5,000 blocks,
halves the page down to 50 blocks when an RPC refuses a range, and then reads only new blocks on each refresh. The
local demo and `scripts/e2e.sh` write `deploy_block` themselves; for a public deployment set it to the hook's
deployment block, since a config without it reads from block 0. The committed `web/config.json` is the Unichain Sepolia
deployment's; `scripts/demo.sh` writes its local config to `.demo/web/config.json` and serves a copy of the page from
there.
