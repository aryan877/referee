import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { expect, test } from "@playwright/test";
import live from "../src/deployments/unichain-sepolia.json" with { type: "json" };
import { APP, localDeployment, resetToSnapshot, TEST_ACCOUNT } from "./anvil";
import { injectWallet } from "./wallet";

type Pool = { label: string; vault: string };
const VIEWPORTS = [
  { name: "desktop-1440x900", width: 1440, height: 900, scale: 1 },
  { name: "recording-1512x982@2x", width: 1512, height: 982, scale: 2 },
  { name: "mobile-390x844", width: 390, height: 844, scale: 2 },
];
const THEMES = ["dark", "light"] as const;

test.describe.configure({ mode: "serial" });

test("every page, both themes, desktop, recording size and mobile", async ({ browser }, info) => {
  test.setTimeout(900_000);
  const network = info.project.metadata.network as "local" | "live";
  if (network === "local") await resetToSnapshot();
  const pools: Pool[] = network === "local" ? localDeployment().pools : live.pools;
  const pick = (labels: string[]) => labels.map((l) => pools.find((p) => p.label === l)).filter((p): p is Pool => !!p);
  const vaults = network === "local" ? pick(["fast", "reckless", "idle"]) : pick(["scenario", "fast", "reckless", "foresight"]);
  const pages = [
    { name: "vaults", path: "/#/" },
    ...vaults.map((v) => ({ name: `vault-${v.label}`, path: `/#/vault/${v.vault}` })),
    { name: "outside", path: "/#/outside" },
    { name: "how", path: "/#/how" },
  ];
  const dir = join(APP, "screenshots", network);
  mkdirSync(dir, { recursive: true });
  for (const vp of VIEWPORTS) {
    for (const theme of THEMES) {
      const context = await browser.newContext({ baseURL: info.project.use.baseURL, viewport: { width: vp.width, height: vp.height }, deviceScaleFactor: vp.scale, colorScheme: theme });
      await context.addInitScript((t) => localStorage.setItem("referee-theme", t), theme);
      const page = await context.newPage();
      for (const p of pages) {
        await page.goto(p.path);
        await expect(page.locator("main")).toBeVisible();
        await expect(page.locator(".skeleton")).toHaveCount(0, { timeout: 45_000 }).catch(() => undefined);
        await page.waitForTimeout(p.name.startsWith("vault-") ? 4_000 : 1_500);
        await page.screenshot({ path: join(dir, `${p.name}-${theme}-${vp.name}.png`), fullPage: true });
        if (vp.scale === 1 && p.name.startsWith("vault-")) {
          await page.screenshot({ path: join(dir, `${p.name}-${theme}-${vp.name}-fold.png`) });
        }
      }
      await context.close();
    }
  }

  if (network === "local") {
    const dep = localDeployment();
    const idle = dep.pools.find((p) => p.label === "idle")!;
    for (const theme of THEMES) {
      const context = await browser.newContext({ baseURL: info.project.use.baseURL, viewport: { width: 1440, height: 900 }, colorScheme: theme });
      await context.addInitScript((t) => localStorage.setItem("referee-theme", t), theme);
      const page = await context.newPage();
      await injectWallet(page, { rpc: dep.rpc, account: TEST_ACCOUNT, chainId: 31337 });
      await page.goto(`/#/vault/${idle.vault}`);
      await page.getByTestId("connect-wallet").click();
      await page.getByTestId("rk-wallet-option-metaMask").waitFor();
      await page.screenshot({ path: join(dir, `connect-modal-${theme}-desktop-1440x900.png`) });
      await page.getByTestId("rk-wallet-option-metaMask").click();
      await expect(page.getByTestId("account-button")).toBeVisible();
      await page.getByTestId("deposit-amount").fill("0.0005");
      await page.waitForTimeout(1_500);
      await page.screenshot({ path: join(dir, `vault-idle-connected-${theme}-desktop-1440x900.png`) });
      await context.close();
    }
  }
});
