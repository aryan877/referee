import { expect, test, type Page } from "@playwright/test";
import { localDeployment, resetToSnapshot, rpc, TEST_ACCOUNT } from "./anvil";
import { injectWallet } from "./wallet";

const dep = localDeployment();
const pool = (label: string) => {
  const p = dep.pools.find((x) => x.label === label);
  if (!p) throw new Error(`no ${label} vault in the local deployment`);
  return p;
};

async function connect(page: Page) {
  await page.getByTestId("connect-wallet").click();
  await page.getByTestId("rk-wallet-option-metaMask").click();
  await expect(page.getByTestId("account-button")).toBeVisible();
}

async function confirmed(page: Page, testId: string, label: RegExp) {
  const status = page.getByTestId(testId);
  await expect(status).toContainText(label, { timeout: 60_000 });
  await expect(status).toHaveAttribute("data-status", "confirmed", { timeout: 60_000 });
}

async function balanceOf(token: string, owner: string): Promise<bigint> {
  const data = "0x70a08231" + owner.slice(2).toLowerCase().padStart(64, "0");
  return BigInt(await rpc<string>(dep.rpc, "eth_call", [{ to: token, data }, "latest"]));
}

test.describe.configure({ mode: "serial" });

test.beforeAll(async () => {
  await resetToSnapshot();
});

test.beforeEach(async ({ page }) => {
  await injectWallet(page, { rpc: dep.rpc, account: TEST_ACCOUNT, chainId: 31337 });
});

test("the landing page reads the local chain and launches the app", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByTestId("live-vaults")).toContainText(String(dep.pools.length));
  await expect(page.getByTestId("live-fired")).toHaveText(/^\d/);
  await expect(page.getByTestId("live-races")).toHaveText(/^\d/, { timeout: 60_000 });
  await expect(page.getByTestId("live-source")).toContainText("Local Anvil");
  await page.getByTestId("hero-launch").click();
  await expect(page).toHaveURL(/\/app$/);
  await expect(page.getByTestId("vault-row-fast")).toBeVisible();
});

test("the vault list reads every vault from the chain", async ({ page }) => {
  await page.goto("/app");
  for (const p of dep.pools) await expect(page.getByTestId(`vault-row-${p.label}`)).toBeVisible();
  await expect(page.getByTestId("status-reckless")).toHaveText("Fired");
  await expect(page.getByTestId("status-fast")).toHaveText("Racing");
  await expect(page.getByTestId("vault-row-reckless")).toContainText("of 3%");
  await expect(page.getByTestId("chain-label")).toContainText("Local Anvil");
});

test("a wallet mints test tokens, approves, deposits and withdraws", async ({ page }) => {
  const idle = pool("idle");
  await page.goto(`/vault/${idle.vault}`);
  await expect(page.getByTestId("vault-title")).toHaveText(idle.display);
  await connect(page);

  await page.getByTestId("mint-tokens").click();
  await expect.poll(() => balanceOf(dep.addresses.token1!, TEST_ACCOUNT), { timeout: 60_000 }).toBeGreaterThan(0n);
  await expect(page.getByTestId("tx-status")).toHaveAttribute("data-status", "confirmed");

  await page.getByTestId("deposit-amount").fill("0.0005");
  const submit = page.getByTestId("deposit-submit");
  await expect(submit).toHaveText(/^Approve /);
  await submit.click();
  await confirmed(page, "tx-status", /Approve .+: confirmed/);
  await expect(submit).toHaveText(/^Approve /);
  await submit.click();
  await confirmed(page, "tx-status", /Approve .+: confirmed/);
  await expect(submit).toHaveText("Deposit");
  await submit.click();
  await confirmed(page, "tx-status", /Deposit: confirmed/);
  await expect(page.getByTestId("tx-status")).toContainText("In block");
  await expect(page.getByTestId("my-position")).not.toHaveText(/^0 /);

  await page.getByRole("tab", { name: "Withdraw" }).click();
  await page.getByTestId("withdraw-100").click();
  await page.getByTestId("withdraw-submit").click();
  await confirmed(page, "tx-status", /Withdraw: confirmed/);
  await expect(page.getByTestId("withdraw-submit")).toHaveText("No shares to withdraw");
});

test("a race reaches its end, anyone closes it, and a scorecard appears", async ({ page }) => {
  const fast = pool("fast");
  await page.goto(`/vault/${fast.vault}`);
  await expect(page.getByTestId("race-clock")).toBeVisible();
  await expect(page.getByTestId("scorecards")).toBeVisible();
  const before = await page.getByTestId("scorecards").locator("[data-testid=scorecard]").count();
  const countText = (await page.getByText(/^\d+ races$/).first().textContent()) ?? "0 races";
  const races = Number(countText.split(" ")[0]);
  await expect(page.getByTestId("race-chart")).toBeVisible();

  await rpc(dep.rpc, "evm_increaseTime", [900]);
  await rpc(dep.rpc, "evm_mine");
  await connect(page);
  await expect(page.getByTestId("race-clock")).toHaveText("Over, ready to close", { timeout: 30_000 });
  await page.getByTestId("close-race").click();
  await confirmed(page, "close-status", /Close race: confirmed/);

  await expect(page.getByText(`${races + 1} races`)).toBeVisible({ timeout: 30_000 });
  const newest = page.getByTestId("scorecard").first();
  await expect(newest).toContainText(`Race ${races + 1}`);
  await expect(newest).toHaveAttribute("data-verdict", /win|win-blocked|loss|nocall|lapse/);
  expect(await page.getByTestId("scorecard").count()).toBeGreaterThanOrEqual(Math.min(before, 8));
  await expect(page.getByTestId("phase-close")).toHaveAttribute("data-state", "done");
});

test("a fired curator can be fired by anyone, and the vault parks", async ({ page }) => {
  const reckless = pool("reckless");
  await page.goto(`/vault/${reckless.vault}`);
  await expect(page.getByTestId("vault-status")).toHaveText("Fired");
  await expect(page.getByTestId("stat-drawdown")).toContainText(/[3-9]\.\d\d%/);
  await expect(page.getByTestId("deposit-gate")).toContainText("fired");
  await connect(page);
  await expect(page.getByTestId("fire-panel")).toBeVisible();
  await page.getByTestId("fire-button").click();
  await expect(page.getByTestId("fired-panel")).toContainText("Curator fired, vault parked", { timeout: 60_000 });
  await expect(page.getByTestId("vault-status")).toHaveText("Fired");
});

test("the outside LP page shows a scored, unpaid NFT owner", async ({ page }) => {
  const owner = dep.outside[0]!;
  await page.goto(`/outside/${owner.owner}`);
  await expect(page.getByTestId("unpaid-tag")).toHaveText("Scored, unpaid");
  await expect(page.getByText(/NFTs #\d+/)).toBeVisible();
});

test("a wallet on the wrong network is told to switch", async ({ browser }, info) => {
  const context = await browser.newContext({ baseURL: info.project.use.baseURL, viewport: { width: 1440, height: 900 } });
  const page = await context.newPage();
  await injectWallet(page, { rpc: dep.rpc, account: TEST_ACCOUNT, chainId: 1 });
  await page.goto("/app");
  await page.getByTestId("connect-wallet").click();
  await page.getByTestId("rk-wallet-option-metaMask").click();
  await expect(page.getByTestId("wrong-network-banner")).toBeVisible();
  await expect(page.getByTestId("switch-network")).toHaveText("Switch to Local Anvil");
  await context.close();
});
