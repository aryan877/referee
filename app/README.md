# Referee web app

The web app for Referee: a landing page at `/` with live numbers from the chain, and the app at `/app` with every vault,
race, scorecard and firing, read live from the chain, and a wallet for deposits, withdrawals, closing a race and firing a
curator. It replaces the read-only page in `../web/` for judges and demos.

It reads Unichain Sepolia (chain 1301) by default, from the addresses in
[`src/deployments/unichain-sepolia.json`](src/deployments/unichain-sepolia.json), which come from
[`../docs/DEPLOYMENTS.md`](../docs/DEPLOYMENTS.md). Nothing runs on a server: the page talks to the public RPC directly.

## Run it

Needs Node 22 and npm.

```sh
cd app
npm install
npm run dev            # http://127.0.0.1:5174, reading Unichain Sepolia; the app is at /app
```

For a recording or a demo, serve the production build instead of the dev server:

```sh
npm run build && npm run preview    # http://127.0.0.1:4174, and http://127.0.0.1:4174/app
```

### Against a local chain

```sh
npm run chain:local    # Anvil on 127.0.0.1:8645: deploys, runs the bots until the reckless curator is fired
npm run dev:local      # http://127.0.0.1:5174, reading the local chain
npm run chain:stop
```

`chain:local` needs Foundry and Python 3, and takes about 15 to 25 minutes: it deploys with `script/Deploy.s.sol`, runs
the repo's bots (`bots/`) on the real ETH/USDC tape with chain time warped, stops once a reckless curator is fired but
before anyone has pressed `fire()`, and adds an idle vault with room for deposits. It writes
`public/local-deployment.json` and never touches `../web/config.json`. Set `FORGE` to wrap forge, for example with a
memory guard.

In MetaMask or Rabby, add the network `http://127.0.0.1:8645`, chain 31337, and import an Anvil key to send transactions.

## Wallets

RainbowKit on wagmi and viem, with injected wallets only: MetaMask, Rabby, Coinbase Wallet and any other browser wallet.
There is no WalletConnect project ID, so QR and mobile wallets are not offered.

The two demo tokens are free-mint test tokens: the deposit panel has a button that mints 10 of each to your wallet. You
need Unichain Sepolia ETH for gas. On Unichain Sepolia the `open` vault has room for deposits; the other vaults are full
or fired.

## What it shows

Routes are plain paths: `/`, `/app`, `/vault/<address>`, `/outside`, `/outside/<owner>` and `/how`. Old `#/` links still
work and are rewritten to these paths, so `#/` opens `/app`.

| Page | Reads |
|---|---|
| Landing | What Referee does in one line, the turning 3D R beside a live card (the race running now and the latest verdicts, with pay and claw-backs), the chain's own counts (races scored, wins paid, losses clawed back, curators fired, vaults live), the money from `../evidence/RESULTS.md` for every replayed manager, an animated race of a move against its twin, the vault's pay rules, why it has to be a hook, the wash test, and every live outcome linked to Blockscout |
| Vaults | Each vault's curator, assets, capacity used against its cap, record (wins, losses, no calls), drawdown against the 3% fire line, and status: Racing, Waiting or Fired |
| Vault | The current race as real position against its twin over time, the range bar, the commit, window, move, race and close of the current move, every scorecard with its verdict, reasons, pay and claw-back, recent activity, deposit and withdraw, Close race when a race is over, and Fire when `fire()` would succeed |
| Outside LPs | An NFT owner's seat, NFTs, running record and scorecards, scored and never paid |
| How it works | The twin, one move step by step, why it has to be a hook, the wash test, and the money from `../evidence/RESULTS.md` |

Logs are read from the deploy block in pages of at most 5,000 blocks, four at a time. When the RPC names its own limit
(Unichain Sepolia's public RPC allows 1,000 blocks) the page drops to it at once; other refusals halve it, and a rate
limit is retried later instead. On a public chain the logs are kept in `localStorage`, so a reload only reads new
blocks. The race chart samples the race at 28 past blocks through Multicall3, and adds a point every five seconds while
the page is open. If the RPC keeps no history, the chart says so and starts when the page opened.

## Checks

```sh
npm run typecheck
npm run lint
npm run build
npm run test:e2e:local   # needs npm run chain:local first; resets the chain to its snapshot before running
npm run test:e2e:live    # read-only, against Unichain Sepolia
npm run shots            # every page into screenshots/, dark and light, 1512x982 at 2x, 1440x900 and 390x844, plus logo frames
```

Playwright runs headless against the production build (`vite build` then `vite preview`): 7 tests on the local chain and
11 read-only tests on Unichain Sepolia, plus the screenshot script. The live tests share one setup step that reads the
chain's logs once, so the public RPC is asked for them once rather than once a test. They cover the landing page (the
3D R, the live numbers, Launch app), the R turning and holding still for reduced motion, the flat R when WebGL is
missing, old hash links, every app page, the theme, and a refusing RPC. The local suite opens the landing page, then
connects through an injected EIP-1193 wallet backed by an Anvil account, mints, approves, deposits, withdraws, warps a
race past its end, closes it, sees the new scorecard, and fires the reckless curator.

`PW_LIVE_PORT`, `PW_LIVE_DIST`, `PW_LOCAL_PORT` and `PW_LOCAL_DIST` move the preview servers the tests start, and
`PW_FRESH=1` makes them build and serve afresh instead of reusing a server already on the port. `SHOT_PAGES=landing,how`
limits the screenshot script to those pages.

## Layout

- `src/abi/`: ABIs extracted from Foundry's `../out/` with `npm run abi`. No handwritten ABI fragments.
- `src/lib/`: chain reads, the log scanner, tick math, race scoring for the chart, formatting.
- `src/brand/`: the R, one outline drawn three ways: extruded and lit in three.js through react-three-fiber, the 2D mark,
  and `public/favicon.svg`. The 3D R loads only on the landing page; a flat R shows until it is ready and when WebGL is
  missing, and the 3D R holds still for reduced motion. `wordmark.ts` draws the Referee wordmark from the same R and
  hand-built lowercase letters; `referee-wordmark-white.svg`, `referee-wordmark-black.svg` and `referee-mark.svg` are
  exports of it. `Network.tsx` shows the Unichain network icon.
- `src/landing/`: the landing page's sections and their data.
- `src/components/`, `src/pages/`: the UI. Inter, self-hosted through Fontsource with its optical sizes, so headings use
  Inter Display.
- `scripts/`: ABI extraction, the deployment sync from `../web/config.json` (`node scripts/sync-deployment.mjs`), and the
  local chain.
- `e2e/`: Playwright specs and the test wallet.

## Design and credits

The landing page follows [`research/DESIGN_BRIEF.md`](research/DESIGN_BRIEF.md), written from Coinbase, Base, Stripe,
Morpho, Linear, Ethena and Uniswap. `public/og.png` and `public/apple-touch-icon.png` are rendered from the wordmark, the
3D R and the favicon.

The Unichain network icons in `public/brand/` (`unichain-testnet.svg`, `unichain-mainnet.svg`) are the official files from
the Unichain brand kit, unmodified: <https://www.unichain.org/brand-kit>, downloaded from
<https://www.unichain.org/assets/zip/unichain-brand-kit.zip> (`Network icons/Testnet.svg` and `Network icons/Mainnet.svg`).
Unichain is a trademark of its owners. Uniswap's brand assets have no v4 mark, so "Uniswap v4" stays plain text.

## Live deploy

The production build is served at https://referee.aryankumar.dev as a Cloudflare Worker with static assets (`wrangler.toml`): `npm run build && npx wrangler deploy`.
