import { connectorsForWallets, type Wallet, type WalletDetailsParams } from "@rainbow-me/rainbowkit";
import { coinbaseWallet, injectedWallet, metaMaskWallet, rabbyWallet } from "@rainbow-me/rainbowkit/wallets";
import { defineChain, type Chain } from "viem";
import { unichainSepolia } from "viem/chains";
import { createConfig, createConnector, http, type Config } from "wagmi";
import { injected } from "wagmi/connectors";
import type { Deployment } from "./deployment";

const MULTICALL3 = "0xcA11bde05977b3631167028862bE2a173976CA11" as const;
const UNUSED_PROJECT_ID = "injected-only";

function injectedOnly(target: "metaMask" | "coinbaseWallet") {
  return (details: WalletDetailsParams) =>
    createConnector((config) => ({
      ...injected({ target, shimDisconnect: true })(config),
      ...details,
    }));
}

function metaMaskInjected(): Wallet {
  const base = metaMaskWallet({ projectId: UNUSED_PROJECT_ID });
  return {
    ...base,
    installed: base.installed ?? false,
    mobile: undefined,
    qrCode: undefined,
    createConnector: injectedOnly("metaMask"),
  };
}

function coinbaseInjected(): Wallet {
  const base = coinbaseWallet({ appName: "Referee" });
  const present = typeof window !== "undefined" && !!(window as { ethereum?: { isCoinbaseWallet?: boolean } }).ethereum?.isCoinbaseWallet;
  return {
    ...base,
    installed: present,
    mobile: undefined,
    qrCode: undefined,
    createConnector: injectedOnly("coinbaseWallet"),
  };
}

export function chainFor(deployment: Deployment): Chain {
  if (deployment.chain_id === unichainSepolia.id) {
    return {
      ...unichainSepolia,
      rpcUrls: { default: { http: [deployment.rpc] } },
      blockExplorers: {
        default: { name: "Explorer", url: deployment.explorer ?? unichainSepolia.blockExplorers.default.url },
      },
    };
  }
  return defineChain({
    id: deployment.chain_id,
    name: deployment.network,
    nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
    rpcUrls: { default: { http: [deployment.rpc] } },
    contracts: { multicall3: { address: deployment.addresses.multicall3 ?? MULTICALL3 } },
    testnet: true,
  });
}

export function makeWagmiConfig(deployment: Deployment): { config: Config; chain: Chain } {
  const chain = chainFor(deployment);
  const connectors = connectorsForWallets(
    [
      { groupName: "Browser wallets", wallets: [metaMaskInjected, rabbyWallet, coinbaseInjected, injectedWallet] },
    ],
    { appName: "Referee", projectId: UNUSED_PROJECT_ID },
  );
  const config = createConfig({
    chains: [chain],
    connectors,
    transports: { [chain.id]: http(deployment.rpc, { batch: { batchSize: 24, wait: 16 }, retryCount: 2, timeout: 20_000 }) },
    pollingInterval: 4_000,
    ssr: false,
  });
  return { config, chain };
}
