import { existsSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { expect, test, type Page } from "@playwright/test";
import live from "../src/deployments/unichain-sepolia.json" with { type: "json" };
import { APP, LIVE_STATE, localDeployment, resetToSnapshot, TEST_ACCOUNT } from "./anvil";
import { injectWallet } from "./wallet";

type Pool = { label: string; vault: string };
const VIEWPORTS = [
  { name: "recording-1512x982@2x", width: 1512, height: 982, scale: 2 },
  { name: "desktop-1440x900", width: 1440, height: 900, scale: 1 },
  { name: "mobile-390x844", width: 390, height: 844, scale: 2 },
];
const THEMES = ["dark", "light"] as const;

test.describe.configure({ mode: "serial" });

async function settle(page: Page, name: string) {
  await expect(page.locator("main")).toBeVisible();
  if (name === "landing") {
    await expect(page.getByTestId("live-races")).toHaveText(/^\d/, { timeout: 120_000 });
    await expect(page.getByTestId("logo-3d")).toHaveAttribute("data-state", /^(canvas|fallback)$/, { timeout: 30_000 });
  }
  await expect(page.locator(".skeleton")).toHaveCount(0, { timeout: 45_000 }).catch(() => undefined);
  await page.waitForTimeout(name.startsWith("vault-") ? 4_000 : 1_500);
}

async function scrollThrough(page: Page) {
  const height = await page.evaluate(() => document.documentElement.scrollHeight);
  for (let y = 0; y < height; y += 500) {
    await page.evaluate((top) => window.scrollTo(0, top), y);
    await page.waitForTimeout(90);
  }
  await page.evaluate(() => window.scrollTo(0, 0));
  await page.waitForTimeout(900);
}

test("every page, both themes, recording size, desktop and mobile", async ({ browser }, info) => {
  test.setTimeout(1_800_000);
  const network = info.project.metadata.network as "local" | "live";
  if (network === "local") await resetToSnapshot();
  const pools: Pool[] = network === "local" ? localDeployment().pools : live.pools;
  const pick = (labels: string[]) => labels.map((l) => pools.find((p) => p.label === l)).filter((p): p is Pool => !!p);
  const vaults = network === "local" ? pick(["fast", "reckless", "idle"]) : pick(["open", "scenario", "fast", "reckless", "foresight"]);
  const only = process.env.SHOT_PAGES?.split(",");
  const pages = [
    { name: "landing", path: "/" },
    { name: "vaults", path: "/app" },
    ...vaults.map((v) => ({ name: `vault-${v.label}`, path: `/vault/${v.vault}` })),
    { name: "outside", path: "/outside" },
    { name: "how", path: "/how" },
  ].filter((p) => !only || only.includes(p.name));
  const dir = join(APP, "screenshots", network);
  mkdirSync(dir, { recursive: true });
  const storageState = network === "live" && existsSync(LIVE_STATE) ? LIVE_STATE : undefined;

  for (const vp of VIEWPORTS) {
    for (const theme of THEMES) {
      const context = await browser.newContext({ baseURL: info.project.use.baseURL, storageState, viewport: { width: vp.width, height: vp.height }, deviceScaleFactor: vp.scale, colorScheme: theme });
      await context.addInitScript((t) => localStorage.setItem("referee-theme", t), theme);
      const page = await context.newPage();
      for (const p of pages) {
        await page.goto(p.path);
        await settle(page, p.name);
        if (p.name === "landing" || p.name.startsWith("vault-") || p.name === "vaults") {
          await page.screenshot({ path: join(dir, `${p.name}-${theme}-${vp.name}-fold.png`) });
        }
        await scrollThrough(page);
        await page.screenshot({ path: join(dir, `${p.name}-${theme}-${vp.name}.png`), fullPage: true });
      }
      await context.close();
    }
  }

  if (network === "live") {
    const context = await browser.newContext({ baseURL: info.project.use.baseURL, storageState, viewport: { width: 1512, height: 982 }, deviceScaleFactor: 2 });
    const page = await context.newPage();
    await page.goto("/");
    const logo = page.getByTestId("logo-3d");
    await expect(logo).toHaveAttribute("data-state", "canvas", { timeout: 30_000 });
    for (let i = 0; i < 6; i++) {
      await logo.screenshot({ path: join(dir, `logo-frame-${i}.png`) });
      await page.waitForTimeout(1_000);
    }
    for (const id of ["how", "hook", "wash", "results", "live"]) {
      await page.evaluate((s) => document.getElementById(s)?.scrollIntoView(), id);
      await page.waitForTimeout(id === "how" ? 9_000 : 1_800);
      await page.screenshot({ path: join(dir, `landing-section-${id}-dark-recording-1512x982@2x.png`) });
    }
    await context.close();
  }

  if (network === "local") {
    const dep = localDeployment();
    const idle = dep.pools.find((p) => p.label === "idle")!;
    for (const theme of THEMES) {
      const context = await browser.newContext({ baseURL: info.project.use.baseURL, viewport: { width: 1512, height: 982 }, deviceScaleFactor: 2, colorScheme: theme });
      await context.addInitScript((t) => localStorage.setItem("referee-theme", t), theme);
      const page = await context.newPage();
      await injectWallet(page, { rpc: dep.rpc, account: TEST_ACCOUNT, chainId: 31337 });
      await page.goto(`/vault/${idle.vault}`);
      await page.getByTestId("connect-wallet").click();
      await page.getByTestId("rk-wallet-option-metaMask").waitFor();
      await page.waitForTimeout(600);
      await page.screenshot({ path: join(dir, `connect-modal-${theme}-recording-1512x982@2x.png`) });
      await page.getByTestId("rk-wallet-option-metaMask").click();
      await expect(page.getByTestId("account-button")).toBeVisible();
      await page.getByTestId("deposit-amount").fill("0.0005");
      await page.waitForTimeout(1_500);
      await page.screenshot({ path: join(dir, `vault-idle-connected-${theme}-recording-1512x982@2x.png`) });
      await context.close();
    }
  }
});
