# Deployments

## Unichain Sepolia (chain 1301)

Deployed on 29 November 2026 (block times are UTC on 28 November) with [`scripts/deploy-live.sh`](../scripts/deploy-live.sh)
around [`script/Deploy.s.sol`](../script/Deploy.s.sol), then `python -m referee_bots.live bootstrap`
([`DEPLOY.md`](DEPLOY.md#the-real-deployment) has the commands). Everything below ran in real time on the public chain:
no block was warped and no outcome was scripted into the contracts. The flow is a bot replaying the real ETH/USDC tape in
[`evidence/tape/`](../evidence/tape) at four times real speed, and the two tokens are free-mint demo tokens.

- RPC: `https://sepolia.unichain.org` (the bots read through `https://unichain-sepolia-rpc.publicnode.com`)
- Explorer: [Blockscout](https://unichain-sepolia.blockscout.com), where the source is verified
- Hook deploy block: **69,047,673** (`web/config.json` reads pay logs from here). The first transaction of the deployment,
  the `RDA` token, is in block 69,047,460; the forge script ran from block 69,047,641 to 69,047,728.
- Uniswap v4 on Unichain Sepolia, checked on chain before the deploy: `PositionManager.poolManager()` returns the
  PoolManager below, and so does `PoolSwapTest.manager()`.

### Contracts

| Contract | Address |
|---|---|
| PoolManager (Uniswap) | [`0x00B036B58a818B1BC34d502D3fE730Db729e62AC`](https://unichain-sepolia.blockscout.com/address/0x00B036B58a818B1BC34d502D3fE730Db729e62AC) |
| PositionManager (Uniswap) | [`0xf969Aee60879C54bAAed9F3eD26147Db216Fd664`](https://unichain-sepolia.blockscout.com/address/0xf969Aee60879C54bAAed9F3eD26147Db216Fd664) |
| PoolSwapTest (Uniswap's router, used by the flow bot) | [`0x9140a78c1A137c7fF1c151EC8231272aF78a99A4`](https://unichain-sepolia.blockscout.com/address/0x9140a78c1A137c7fF1c151EC8231272aF78a99A4) |
| RefereeHook (flags `0x10E0`) | [`0xD8734eD79f838b897E4190eb2D5435D6Cc5E90E0`](https://unichain-sepolia.blockscout.com/address/0xD8734eD79f838b897E4190eb2D5435D6Cc5E90E0) |
| RefereeReplay | [`0x33e7Fb39a73DFd00b2EE93c14Af6204164653adc`](https://unichain-sepolia.blockscout.com/address/0x33e7Fb39a73DFd00b2EE93c14Af6204164653adc) |
| RefereeReader | [`0x8Fa188416414EE78461e84F58d8e07A38F4D9AC5`](https://unichain-sepolia.blockscout.com/address/0x8Fa188416414EE78461e84F58d8e07A38F4D9AC5) |
| RefereeLens | [`0x1c056459Eb8AA347445bcf2219a557B3Be91A8d1`](https://unichain-sepolia.blockscout.com/address/0x1c056459Eb8AA347445bcf2219a557B3Be91A8d1) |
| ScoreLib | [`0x2A9D1935287b273A915Dea3202d4EC295781571F`](https://unichain-sepolia.blockscout.com/address/0x2A9D1935287b273A915Dea3202d4EC295781571F) |
| RaceLib | [`0x1a23a814ddCd0255837Cff53C1f2eaA88d43c2F4`](https://unichain-sepolia.blockscout.com/address/0x1a23a814ddCd0255837Cff53C1f2eaA88d43c2F4) |
| VaultPlanner | [`0xAB44Ff662Ff85370FbD5363Ab8ccD24513605884`](https://unichain-sepolia.blockscout.com/address/0xAB44Ff662Ff85370FbD5363Ab8ccD24513605884) |
| VaultFactory (pinned to the hook) | [`0xDbd2480A6bf3de839c39AE44743F6F7670409b0e`](https://unichain-sepolia.blockscout.com/address/0xDbd2480A6bf3de839c39AE44743F6F7670409b0e) |
| PositionAdapter | [`0xd54704274083e32b461C5caC426F806aD54FDbD6`](https://unichain-sepolia.blockscout.com/address/0xd54704274083e32b461C5caC426F806aD54FDbD6) |
| ArrakisAdapter (no Arrakis factory: accepts no module) | [`0xE48ddddEe4f31117CdD23cFA7fA2D5D616881E06`](https://unichain-sepolia.blockscout.com/address/0xE48ddddEe4f31117CdD23cFA7fA2D5D616881E06) |
| DepthLP (the LP wallet's full-range depth) | [`0xcCD1FF62c6d3A1F5C183F19AA2C37Bf7eb0C8C47`](https://unichain-sepolia.blockscout.com/address/0xcCD1FF62c6d3A1F5C183F19AA2C37Bf7eb0C8C47) |
| PositionLP (the outside LP's operator) | [`0x0ef6690606131d9817971EC21a4a2B6A3dBAd6D4`](https://unichain-sepolia.blockscout.com/address/0x0ef6690606131d9817971EC21a4a2B6A3dBAd6D4) |
| DrawPusher (the re-draw probe's pusher, LP wallet only) | [`0xC9647D8767Da47aC00d56de5377d7f3F5190d3aB`](https://unichain-sepolia.blockscout.com/address/0xC9647D8767Da47aC00d56de5377d7f3F5190d3aB) |
| RDA, token0 (solmate MockERC20, free mint) | [`0x1e0afAcEaFAe61425a1c0B7ed32A9477D26e3DA4`](https://unichain-sepolia.blockscout.com/address/0x1e0afAcEaFAe61425a1c0B7ed32A9477D26e3DA4) |
| RDB, token1 (solmate MockERC20, free mint) | [`0x972Bff846a59449Ae8a14dC0188c96d12D6abF9B`](https://unichain-sepolia.blockscout.com/address/0x972Bff846a59449Ae8a14dC0188c96d12D6abF9B) |

Every contract this deployment created, 22 in all with the seven vaults, the two libraries and the DrawPusher, is
source-verified on Blockscout. Forge's own verification step verified the two libraries before Blockscout's keyless v1 API
started refusing requests for rate; the rest went through Blockscout's v2 `verification/via/standard-input` endpoint
with the standard JSON input forge builds (`forge verify-contract --show-standard-json-input`). Uniscan needs an
Etherscan API key and was not used.

### Vaults

Every vault starts at price 1 with its seed over 20 tick spacings either side and sits beside independent full-range
depth of ten times its supply. The first six have a seed of 2e16 liquidity and were filled to their cap (2e17) by the
depositor. `open`, launched later with `python -m referee_bots.live launch`, has a seed of 1e21 and no deposit of ours,
so its cap of 1e22 shares leaves room for anyone: 10 RDA and 10 RDB buy about 1.7e20 shares, so about fifty such
deposits fit. Both tokens are solmate `MockERC20`s whose `mint(address,uint256)` anyone may call, which is what the
web app's mint button does.

| Vault | Address | Races | Fee | Spacing | Curator's strategy | Driven by |
|---|---|---|---:|---:|---|---|
| `fast` | [`0x43601FdBc7823c6607BC7725A04f5E26EC8DDF4E`](https://unichain-sepolia.blockscout.com/address/0x43601FdBc7823c6607BC7725A04f5E26EC8DDF4E) | 10 minutes | 0.05% | 10 | Honest re-centre | Tape flow; the outside LP's NFT sits in this pool |
| `foresight` | [`0x0bF6c821EdE90b4E680b3710516E7bbeb3417516`](https://unichain-sepolia.blockscout.com/address/0x0bF6c821EdE90b4E680b3710516E7bbeb3417516) | 1 day | 0.30% | 60 | Perfect foresight (reads the tape ahead) | Tape flow |
| `slow` | [`0xf6259e59122268F0F3Bc01bF16258572c16E9de3`](https://unichain-sepolia.blockscout.com/address/0xf6259e59122268F0F3Bc01bF16258572c16E9de3) | 7 days | 0.60% | 120 | None | Deployed, not driven: no flow, to save gas |
| `scenario` | [`0xBF35C90a6198f47CC2016081F97D82ce209E091e`](https://unichain-sepolia.blockscout.com/address/0xBF35C90a6198f47CC2016081F97D82ce209E091e) | 10 minutes | 0.35% | 60 | Scripted rounds: a no call, a win, a loss | Its own scripted market |
| `reckless` | [`0xdd5E0C6a5977Ac8bD970aB916339f0c39381cbcA`](https://unichain-sepolia.blockscout.com/address/0xdd5E0C6a5977Ac8bD970aB916339f0c39381cbcA) | 10 minutes | 0.36% | 60 | The whole vault one spacing either side of the price | Its own falling market |
| `lazy` | [`0x48A5bfDC320578B4D7aA7c7A32730b60ded642c8`](https://unichain-sepolia.blockscout.com/address/0x48A5bfDC320578B4D7aA7c7A32730b60ded642c8) | 10 minutes | 0.32% | 60 | Commits once, never moves | No flow |
| `open` | [`0x61DDde205c5fA43D9f55125EBe0bC3E9b19B10B2`](https://unichain-sepolia.blockscout.com/address/0x61DDde205c5fA43D9f55125EBe0bC3E9b19B10B2) | 10 minutes | 0.33% | 60 | Honest re-centre | Tape flow; open to deposits |

### Wallets

| Role | Address |
|---|---|
| Deployer, depositor, gas top-ups | [`0x380e4d91725dE9E684993388C06456B4263fef43`](https://unichain-sepolia.blockscout.com/address/0x380e4d91725dE9E684993388C06456B4263fef43) |
| Curator of every vault (commits, executes, re-draws) | [`0x495752777Eb788eE367825AC31cD0B5418832d52`](https://unichain-sepolia.blockscout.com/address/0x495752777Eb788eE367825AC31cD0B5418832d52) |
| LP: the independent depth, the outside NFT owner, the re-draw probe's push | [`0x7C821C9f9756c241548827AC415267505dAf8593`](https://unichain-sepolia.blockscout.com/address/0x7C821C9f9756c241548827AC415267505dAf8593) |
| Keeper: tape and scripted flow, and every "anyone" call (settle, accrue, lapse, fire) | [`0x05e2971E2b0964b48454D654Cc5E6032E21a9B05`](https://unichain-sepolia.blockscout.com/address/0x05e2971E2b0964b48454D654Cc5E6032E21a9B05) |

## Outcomes on chain

Each row links the transactions on Blockscout, oldest first. They come from the chain's own events (`python -m referee_bots.live evidence`, then `table`).

| Outcome | Vault | Transactions |
|---|---|---|
| Paid win | `scenario` | race closed, a win: [`0xa16df7a8…`](https://unichain-sepolia.blockscout.com/tx/0xa16df7a8f2728ef9ed37cbdd4067ffbe00ec2eaaa353b057c4a76209aa6f836b)<br>PayAccrued, 0.3195% of the vault: [`0x0c3f6492…`](https://unichain-sepolia.blockscout.com/tx/0x0c3f649268472da909d808e346e94976c97371128fb1e075902489d618e067ff) |
| Loss with claw-back | `scenario` | race closed, a loss: [`0x9ecb5fe2…`](https://unichain-sepolia.blockscout.com/tx/0x9ecb5fe25c9b7735a1da01654d1ba3687cebff660e8d3035077c6e556464f2da)<br>PayClawedBack, 0.3195% of the vault: [`0x8d17cdc6…`](https://unichain-sepolia.blockscout.com/tx/0x8d17cdc6a29911d301fe88cdd1eaef21dd2dd9c0d6f0d6c55f31d96b7fc4e1fe) |
| No call | `scenario` | race closed, no call: [`0x595be8db…`](https://unichain-sepolia.blockscout.com/tx/0x595be8db543fa189a84580eec4309e4ca91cde62f275b32b120e7c03e07f5afe) |
| Window refused, re-drawn, then moved | `scenario` | the LP wallet's DrawPusher swaps in the drawn block 69054035: [`0xbabec5a3…`](https://unichain-sepolia.blockscout.com/tx/0xbabec5a3bcda22ea0e0b6f1365e1a6c8bdcb87c4e2140a859ac35c22836fa94f)<br>vault.redraw(), Redrawn: [`0xc1b955a5…`](https://unichain-sepolia.blockscout.com/tx/0xc1b955a5d2f2d9fd36b2f5ed645f841cbba58d3c6ef409b2bf557b105effe4ee)<br>the LP wallet swaps the price back: [`0xa7039a50…`](https://unichain-sepolia.blockscout.com/tx/0xa7039a50052bd437fe6aa200ae5dfffaf15e411aa22f24ea89edf7e2a06360e9)<br>the re-drawn commit moves, Executed: [`0x35d3dc45…`](https://unichain-sepolia.blockscout.com/tx/0x35d3dc454dba8a6244aad579d9ba4717d8d93efe91d9d37fa22c9fbf0dd04c4e) |
| Reckless curator fired, depositor exits | `reckless` | loss 1, race closed: [`0x6900c498…`](https://unichain-sepolia.blockscout.com/tx/0x6900c4987f6212140a210140d23c6a19daa67789c6ca3002d89faba363f639d1)<br>loss 2, race closed: [`0x531b1330…`](https://unichain-sepolia.blockscout.com/tx/0x531b1330657e94b2b6f0c52bbc464d397b6551dd1194016db2c97e2b28353058)<br>loss 3, race closed: [`0x8a7399d0…`](https://unichain-sepolia.blockscout.com/tx/0x8a7399d032129580a5a8517c2d749f237e1b966236ee2f1ee2f9d697f4e6816a)<br>loss 4, race closed: [`0x585a25b5…`](https://unichain-sepolia.blockscout.com/tx/0x585a25b5b4464f1dc2dfb3fba6c21aa56f66b9e665cac766ac0fe712937094b5)<br>anyone's fire(), CuratorFired: [`0xf24780b4…`](https://unichain-sepolia.blockscout.com/tx/0xf24780b4a676ef1170046f347766a30bb6b1d1c3f90c45630c6ff80001152967)<br>the depositor exits, Withdrawn: [`0x3f64ed1d…`](https://unichain-sepolia.blockscout.com/tx/0x3f64ed1d9293a52d699aab5873c314c85d7be70cb5021db216b78935b94df7da) |
| Lapse | `lazy` | vault.lapse(), Lapsed: [`0xc1bf3f30…`](https://unichain-sepolia.blockscout.com/tx/0xc1bf3f303c35013d87b4ffd6d79c138c01537f08ee18ec91f8b55544df7fc920)<br>lapse race closed, flagged LAPSE so no gain counts: [`0x9d8ed837…`](https://unichain-sepolia.blockscout.com/tx/0x9d8ed83765e5d5b877b2c4075d1fa1b92d2c270bc6917877be29d5e67db3a051) |
| Outside LP NFT scored, unpaid | `book` | race closed, win, F_UNPAID: [`0x1ffd0254…`](https://unichain-sepolia.blockscout.com/tx/0x1ffd02543690b79a859ca4ae2127e039869b6727f172bcd04a2d20758bed5e12)<br>race closed, win, F_UNPAID: [`0xc8d6b38b…`](https://unichain-sepolia.blockscout.com/tx/0xc8d6b38b69987415a63effd692a083c7ba570cc8a230f881255805bb6ae212f5)<br>race closed, loss, F_UNPAID: [`0x5ef23bee…`](https://unichain-sepolia.blockscout.com/tx/0x5ef23beec65359e213922eb6aa2a5a993f7714dd9055814109d5fa72737d129c) |

[`evidence/live/outcomes.json`](../evidence/live/outcomes.json) has every `RaceClosed`, `RaceOpened` and vault event since
the deploy block, each vault's scorecard, and the table's rows; [`evidence/live/txlist.jsonl`](../evidence/live/txlist.jsonl)
has every bot transaction with its intent, status and gas.

## What happened along the way

Each of these is on chain; nothing was rolled back or hidden.

- **The 1-day vault's first window was missed.** The first version of the live bots ran every role in one loop on the
  public RPC, about 30 seconds a pass, and missed `foresight`'s 31-block window; its commit lapsed in block 69,048,866
  ([`0x69defc98…`](https://unichain-sepolia.blockscout.com/tx/0x69defc985699b5b1be9b7a5c8a3bf7cf7ff35cc252acffdaa6225f409ed84a02)).
  A lapse race runs the full horizon, so `foresight` races normally only after that one closes, a day later. The bots
  were rebuilt before any other vault's first window: one thread per vault, reads through a faster RPC.
- **Two scripted commits lapsed while the re-draw probe was being made fast enough.** `scenario`'s second commit lapsed
  because the probe stalled and held the curator's execute through the window; its third because the probe's push
  landed three blocks after the drawn block and the swap back
  ([`0x24a4b72b…`](https://unichain-sepolia.blockscout.com/tx/0x24a4b72bb1de690e16d8f9b8f3afb049db5890f15c73068fc93558d6cd096ae7),
  sent by hand) landed a block after the window closed. A lapse race scores the held range against the committed one
  and counts in the pay record, never in the drawdown, so the first of these left the record 1.65% under its high. The
  scripted rounds were then made to follow pay rather than the card count: the next narrow round ran 16 swings of 200
  ticks instead of 8 of 180, cleared the shortfall and was paid, and one wide round then lost and clawed all of it back.
  The probe now holds the curator for at most 6 seconds.
- **A push sent after seeing a block's parent hash arrives too late for that block.** Even read from the flashblocks
  websocket within a millisecond of the block's first flashblock, a push sent then landed one block late
  ([`0x6c534238…`](https://unichain-sepolia.blockscout.com/tx/0x6c5342386f669069156928f9a8d914f9e3ea4d8f514100b40e233cebeb0c9b2d),
  swapped back by hand in [`0x4e78b3db…`](https://unichain-sepolia.blockscout.com/tx/0x4e78b3db44d0d2e50b64f9da20462d2376e7fa8805ca2292eec09525254aa450)).
  The probe now calls [`script/DrawPusher.sol`](../script/DrawPusher.sol) once a block from the LP wallet; the call
  reads `VaultPlanner.window` and swaps only in the drawn block itself, and does nothing in any other.
  Its first live attempt pushed in the drawn block 69,054,035 itself; every later block of the window opened too far
  from the reference, the keeper re-drew from the window's last block, the probe swapped back, and the re-drawn commit
  moved (the outcome table has the transactions). Only the LP wallet can call the pusher, and it is the demo's disclosed
  griefer: on a live market an arbitrageur would undo such a push.
- **The reckless vault needed more than three races.** With 10-minute races its rest price rises 170 ticks a race and the
  move is floored to the 60-tick spacing, so from its third race the price sat more than one 120-tick step past its last
  range and `execute` placed only a one-sided bid, as the vault's step rule says. A bid race lost under 1%, so the
  drawdown passed 3% one race later than in the 1-day end-to-end run.
- **The outside NFT is the LP wallet's.** That wallet also holds the pool's independent depth, so its record shows the
  mechanism working on a real PositionManager NFT, not an independent LP's skill; the page says the same.
- **`slow`, the 7-day vault, is deployed, filled and verified but not driven**, to keep the gas for the races that
  finish while someone watches.


## Cost

Spent from the 0.00497 ETH budget, all from the four wallets above, at the base fee of 0.0005 gwei plus a 1,000 wei
tip. The L1 data fee is most of it: 94% of the deploy, which used 11% of the budget.

| Step | Transactions | ETH |
|---|---:|---:|
| Setup: two tokens, eight mints, gas for the curator, LP and keeper | 13 | 0.000027 |
| `script/Deploy.s.sol` (42,499,953 gas) | 26 | 0.000375 |
| Bootstrap: three vaults, deposits, depth, the outside NFT | 35 | 0.000169 |
| **Deploy and funding** | 74 | **0.000571** |
| The `open` vault and its depth, launched later | 2 | 0.000061 |
| Bots, the DrawPusher and two hand-sent swaps back, to 23:38 UTC on 28 November | 312 | 0.000272 |
| Left in the four wallets | | 0.004067 |

The bots stop themselves once the four wallets together hold 0.000497 ETH, a tenth of the budget.
