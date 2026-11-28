import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const out = join(here, "..", "..", "out");
const target = join(here, "..", "src", "abi");

const contracts = [
  ["scoredVault", "ScoredVault.sol/ScoredVault.json"],
  ["refereeLens", "RefereeLens.sol/RefereeLens.json"],
  ["vaultPlanner", "VaultPlanner.sol/VaultPlanner.json"],
  ["refereeHook", "RefereeHook.sol/RefereeHook.json", (e) => e.type !== "function" || ["settle", "sync", "extsload", "poolManager"].includes(e.name)],
  ["vaultFactory", "VaultFactory.sol/VaultFactory.json"],
  ["positionAdapter", "PositionAdapter.sol/PositionAdapter.json"],
  ["mockErc20", "mocks/MockERC20.sol/MockERC20.json"],
  ["poolManager", "PoolManager.sol/PoolManager.json", (e) => e.type === "error" || e.name === "Swap" || e.name === "Initialize" || (e.type === "function" && ["extsload", "getSlot0"].includes(e.name))],
];

mkdirSync(target, { recursive: true });
const index = [];
for (const [name, path, keep] of contracts) {
  const abi = JSON.parse(readFileSync(join(out, path), "utf8")).abi.filter(keep ?? (() => true));
  const file = `${name}.ts`;
  writeFileSync(join(target, file), `export const ${name}Abi = ${JSON.stringify(abi, null, 2)} as const;\n`);
  index.push(`export { ${name}Abi } from "./${name}";`);
}
writeFileSync(join(target, "index.ts"), index.join("\n") + "\n");
console.log(`wrote ${contracts.length} ABIs to src/abi`);
