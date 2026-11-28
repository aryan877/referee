# Referee web app

The web app for Referee: every vault, race, scorecard and firing, read live from the chain, with a wallet for deposits,
withdrawals, closing a race and firing a curator. It replaces the read-only page in `../web/` for judges and demos.

It reads Unichain Sepolia (chain 1301) by default, from the addresses in
[`src/deployments/unichain-sepolia.json`](src/deployments/unichain-sepolia.json), which come from
[`../docs/DEPLOYMENTS.md`](../docs/DEPLOYMENTS.md). Nothing runs on a server: the page talks to the public RPC directly.

## Run it

Needs Node 22 and npm.

```sh
cd app
npm install
npm run dev            # http://127.0.0.1:5174, reading Unichain Sepolia
```

For a recording or a demo, serve the production build instead of the dev server:

```sh
npm run build && npm run preview    # http://127.0.0.1:4174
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

| Page | Reads |
|---|---|
| Vaults | Each vault's curator, assets, capacity used against its cap, record (wins, losses, no calls), drawdown against the 3% fire line, and status: Racing, Waiting or Fired |
| Vault | The current race as real position against its twin over time, the range bar, the commit, window, move, race and close of the current move, every scorecard with its verdict, reasons, pay and claw-back, recent activity, deposit and withdraw, Close race when a race is over, and Fire when `fire()` would succeed |
| Outside LPs | An NFT owner's seat, NFTs, running record and scorecards, scored and never paid |
| How it works | The twin, the wash test, why it has to be a hook, and the money from `../evidence/RESULTS.md` |

Logs are read from the deploy block in pages of at most 5,000 blocks, four at a time, halving the page when the RPC refuses
a range; on a public chain they are kept in `localStorage` so a reload only reads new blocks. The race chart samples the
race at 28 past blocks through Multicall3, and adds a point every five seconds while the page is open. If the RPC keeps
no history, the chart says so and starts when the page opened.

## Checks

```sh
npm run typecheck
npm run lint
npm run build
npm run test:e2e:local   # needs npm run chain:local first; resets the chain to its snapshot before running
npm run test:e2e:live    # read-only, against Unichain Sepolia
npm run shots            # screenshots of every page into screenshots/, dark and light, desktop, 1512x982 at 2x, mobile
```

Playwright runs headless against the production build (`vite build` then `vite preview`): 6 tests on the local chain and 6
read-only tests on Unichain Sepolia, plus the screenshot script. The local suite connects through
an injected EIP-1193 wallet backed by an Anvil account, mints, approves, deposits, withdraws, warps a race past its end,
closes it, sees the new scorecard, and fires the reckless curator.

## Layout

- `src/abi/`: ABIs extracted from Foundry's `../out/` with `npm run abi`. No handwritten ABI fragments.
- `src/lib/`: chain reads, the log scanner, tick math, race scoring for the chart, formatting.
- `src/components/`, `src/pages/`: the UI.
- `scripts/`: ABI extraction, the deployment sync from `../web/config.json` (`node scripts/sync-deployment.mjs`), and the
  local chain.
- `e2e/`: Playwright specs and the test wallet.
