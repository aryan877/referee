import { existsSync, readFileSync, writeFileSync } from "node:fs";

const dep = JSON.parse(readFileSync(new URL("../src/deployments/unichain-sepolia.json", import.meta.url), "utf8"));
const out = new URL("../public/logs-snapshot.json", import.meta.url);
const addresses = [dep.addresses.hook, ...dep.pools.map((p) => p.vault)].map((a) => a.toLowerCase());
const PAGE = 1000;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function rpc(method, params) {
  for (let attempt = 0; ; attempt++) {
    const res = await fetch(dep.rpc, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }),
    });
    const body = await res.json().catch(() => ({}));
    if (res.ok && body.result !== undefined) return body.result;
    if (attempt >= 8) throw new Error(`${method}: ${JSON.stringify(body.error ?? res.status)}`);
    await sleep(1500 * (attempt + 1));
  }
}

const prev = existsSync(out) ? JSON.parse(readFileSync(out, "utf8")) : null;
const resume = prev && prev.chain_id === dep.chain_id && prev.hook.toLowerCase() === dep.addresses.hook.toLowerCase();
const head = Number(await rpc("eth_blockNumber", []));
const end = head - 64;
const logs = resume ? prev.logs : [];
for (let from = resume ? prev.next : dep.deploy_block; from <= end; from += PAGE) {
  const to = Math.min(from + PAGE - 1, end);
  const page = await rpc("eth_getLogs", [{ address: addresses, fromBlock: `0x${from.toString(16)}`, toBlock: `0x${to.toString(16)}` }]);
  logs.push(...page);
  await sleep(250);
}
writeFileSync(out, JSON.stringify({ chain_id: dep.chain_id, hook: dep.addresses.hook, next: end + 1, logs }));
console.log(`${logs.length} logs, blocks ${dep.deploy_block} to ${end}`);
