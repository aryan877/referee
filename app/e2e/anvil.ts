import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
export const APP = join(here, "..");
export const TEST_ACCOUNT = "0xa0Ee7A142d267C1f36714E4a8F75612F20a79720";

export type LocalDeployment = {
  rpc: string;
  chain_id: number;
  addresses: Record<string, string>;
  pools: { label: string; vault: string; display: string; pool_id: string }[];
  outside: { owner: string; display: string }[];
};

export function localDeployment(): LocalDeployment {
  return JSON.parse(readFileSync(join(APP, "public", "local-deployment.json"), "utf8")) as LocalDeployment;
}

export async function rpc<T = unknown>(url: string, method: string, params: unknown[] = []): Promise<T> {
  const response = await fetch(url, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }) });
  const body = (await response.json()) as { result?: T; error?: { message: string } };
  if (body.error) throw new Error(`${method}: ${body.error.message}`);
  return body.result as T;
}

export async function resetToSnapshot(): Promise<void> {
  const file = join(APP, ".local", "snapshot.json");
  const snap = JSON.parse(readFileSync(file, "utf8")) as { id: string; rpc: string };
  const ok = await rpc<boolean>(snap.rpc, "evm_revert", [snap.id]);
  if (!ok) throw new Error("evm_revert refused the snapshot: rebuild the chain with npm run chain:local");
  const id = await rpc<string>(snap.rpc, "evm_snapshot");
  writeFileSync(file, JSON.stringify({ ...snap, id }));
}

export const LIVE_STATE = join(APP, "test-results", ".live-state.json");
