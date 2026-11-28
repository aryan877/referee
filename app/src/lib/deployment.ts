import type { Address, Hex } from "viem";

export type PoolEntry = {
  label: string;
  vault: Address;
  pool_id: Hex;
  slot0: Hex;
  fee: number;
  spacing: number;
  horizon: number;
  mark_window: number;
  max_width: number;
  strategy: string;
  display: string;
};

export type OutsideEntry = {
  label: string;
  display: string;
  owner: Address;
  pool_id: Hex;
  pool_display: string;
  horizon: number;
};

export type Deployment = {
  network: string;
  chain_id: number;
  rpc: string;
  explorer?: string;
  warp: number;
  deploy_block: number;
  addresses: {
    manager: Address;
    hook: Address;
    lens: Address;
    planner: Address;
    factory: Address;
    depth?: Address;
    positions?: Address;
    posm?: Address;
    token0: Address;
    token1: Address;
    router?: Address;
    multicall3?: Address;
  };
  pools: PoolEntry[];
  outside: OutsideEntry[];
};

export const isLocal = import.meta.env.VITE_NETWORK === "local";

export async function loadDeployment(): Promise<Deployment> {
  if (isLocal) {
    const response = await fetch(`${import.meta.env.BASE_URL}local-deployment.json`, { cache: "no-store" });
    if (!response.ok) throw new Error("No local chain is running. Start one with npm run chain:local, then reload.");
    return normalize((await response.json()) as Partial<Deployment>);
  }
  const live = await import("../deployments/unichain-sepolia.json");
  return normalize(live.default as Partial<Deployment>);
}

function normalize(raw: Partial<Deployment>): Deployment {
  if (!raw.addresses || !raw.pools) throw new Error("The deployment file has no addresses.");
  return {
    network: raw.network ?? (raw.chain_id === 1301 ? "Unichain Sepolia" : "Local Anvil"),
    chain_id: raw.chain_id ?? 31337,
    rpc: raw.rpc ?? "http://127.0.0.1:8645",
    explorer: raw.explorer,
    warp: raw.warp ?? 0,
    deploy_block: raw.deploy_block ?? 0,
    addresses: raw.addresses,
    pools: raw.pools,
    outside: raw.outside ?? [],
  };
}
