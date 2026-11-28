import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const source = process.argv[2] ?? join(here, "..", "..", "web", "config.json");
const target = join(here, "..", "src", "deployments", "unichain-sepolia.json");
const raw = JSON.parse(readFileSync(source, "utf8"));
if (raw.chain_id !== 1301) throw new Error(`${source} is not a Unichain Sepolia deployment (chain ${raw.chain_id})`);

const pick = (o, keys) => Object.fromEntries(keys.filter((k) => o[k] !== undefined).map((k) => [k, o[k]]));
const out = {
  network: raw.network ?? "Unichain Sepolia",
  chain_id: 1301,
  rpc: raw.rpc ?? "https://sepolia.unichain.org",
  explorer: raw.explorer ?? "https://unichain-sepolia.blockscout.com",
  warp: raw.warp ?? 0,
  deploy_block: raw.deploy_block,
  addresses: pick(raw.addresses, ["manager", "hook", "lens", "planner", "factory", "depth", "positions", "posm", "token0", "token1", "router"]),
  pools: raw.pools.map((p) => pick(p, ["label", "vault", "pool_id", "slot0", "fee", "spacing", "horizon", "mark_window", "max_width", "strategy", "display"])),
  outside: (raw.outside ?? []).map((o) => pick(o, ["label", "display", "owner", "pool_id", "pool_display", "horizon"])),
};
writeFileSync(target, JSON.stringify(out, null, 2) + "\n");
console.log(`wrote ${target}: ${out.pools.length} vaults, deploy block ${out.deploy_block}`);
