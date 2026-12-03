import { expect, test } from "@playwright/test";
import live from "../src/deployments/unichain-sepolia.json" with { type: "json" };

const errors: string[] = [];

test.beforeEach(async ({ page }) => {
  errors.length = 0;
  page.on("pageerror", (e) => errors.push(String(e)));
});


test("the landing page says what Referee does, shows the referee mascot, the live card and live numbers from the chain", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByTestId("hero-title")).toHaveText("Pay your LP manager only for moves that beat staying put.");
  await expect(page.getByTestId("hero-sub")).toContainText("Uniswap v4 hook");
  await expect(page.getByTestId("hero-card")).toBeVisible();
  await expect(page.getByTestId("hero-feed").locator("li").first()).toContainText(/Win|Loss|No call|Lapse/, { timeout: 90_000 });
  await expect(page.getByTestId("network-icon").first()).toHaveAttribute("src", "/brand/unichain-testnet.svg");
  await expect(page.getByTestId("hero-mascot")).toBeVisible();
  await expect(page.getByTestId("hero-mascot")).toHaveAttribute("src", "/brand/ref.svg");
  for (const key of ["races", "paid", "clawed", "fired", "vaults"]) {
    await expect(page.getByTestId(`live-${key}`)).toHaveText(/^\d[\d,]*\D/, { timeout: 90_000 });
  }
  await expect(page.getByTestId("live-vaults")).toContainText(String(live.pools.length));
  await expect(page.getByTestId("live-source")).toContainText("Unichain Sepolia");
  await expect(page.getByTestId("twin-race")).toBeVisible();
  await expect(page.getByTestId("wash-shadow")).toHaveText("122×");
  await expect(page.getByTestId("wash-twin")).toHaveText("0");
  await expect(page.getByTestId("money-table")).toContainText("$35,935");
  await expect(page.getByTestId("money-table")).toContainText("$723");
  const firstTx = page.getByTestId("outcomes").locator("a[href*='/tx/']").first();
  await expect(firstTx).toHaveAttribute("href", /^https:\/\/unichain-sepolia\.blockscout\.com\/tx\/0x[0-9a-f]{64}$/);
  const hook = page.getByTestId("footer").locator(`a[href*="${live.addresses.hook}"]`);
  await expect(hook).toHaveAttribute("href", `${live.explorer}/address/${live.addresses.hook}`);
  expect(errors).toEqual([]);
});

test("Launch app opens the vault list, and the logo goes back to the landing page", async ({ page }) => {
  await page.goto("/");
  await page.getByTestId("hero-launch").click();
  await expect(page).toHaveURL(/\/app$/);
  await expect(page.getByTestId(`vault-row-${live.pools[0]!.label}`)).toBeVisible();
  await page.getByRole("link", { name: "Referee home" }).first().click();
  await expect(page).toHaveURL(/127\.0\.0\.1:\d+\/$/);
  await page.getByTestId("nav-launch").click();
  await expect(page).toHaveURL(/\/app$/);
  await page.goBack();
  await expect(page.getByTestId("hero-title")).toBeVisible();
  await page.getByTestId("cta-launch").scrollIntoViewIfNeeded();
  await page.getByTestId("cta-launch").click();
  await expect(page.getByTestId("vaults-table")).toBeVisible();
  expect(errors).toEqual([]);
});

test("the header and the tab icon show the referee", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByRole("link", { name: "Referee home" }).first().locator("img")).toHaveAttribute("src", "/brand/ref-face.svg");
  await expect(page.locator('link[rel="icon"]')).toHaveAttribute("href", "/favicon.svg");
  expect(errors).toEqual([]);
});

test("old hash links open the same pages at their new paths", async ({ page }) => {
  const p = live.pools[0]!;
  await page.goto(`/#/vault/${p.vault}`);
  await expect(page).toHaveURL(new RegExp(`/vault/${p.vault}$`));
  await expect(page.getByTestId("vault-title")).toHaveText(p.display);
  await page.goto("/#/");
  await expect(page).toHaveURL(/\/app$/);
  await expect(page.getByTestId("vaults-table")).toBeVisible();
  await page.goto("/#/how");
  await expect(page).toHaveURL(/\/how$/);
  await expect(page.getByTestId("how-page")).toBeVisible();
});

test("the vault list reads every live vault", async ({ page }) => {
  await page.goto("/app");
  await expect(page.getByTestId("chain-label")).toContainText("Unichain Sepolia");
  for (const p of live.pools) {
    const row = page.getByTestId(`vault-row-${p.label}`);
    await expect(row).toBeVisible();
    await expect(page.getByTestId(`status-${p.label}`)).toHaveText(/^(Racing|Waiting|Fired)$/);
  }
  await expect(page.getByTestId("totals")).not.toContainText("–");
  const hook = page.getByTestId("footer").locator(`a[href*="${live.addresses.hook}"]`);
  await expect(hook).toHaveAttribute("href", `${live.explorer}/address/${live.addresses.hook}`);
  await page.getByTestId(`vault-row-${live.pools[0]!.label}`).click();
  await expect(page).toHaveURL(new RegExp(`/vault/${live.pools[0]!.vault}$`));
  await expect(page.getByTestId("vault-title")).toHaveText(live.pools[0]!.display);
  expect(errors).toEqual([]);
});

test("each live vault page shows its race, scorecards and deposit panel", async ({ page }) => {
  for (const p of live.pools.slice(0, 3)) {
    await page.goto(`/vault/${p.vault}`);
    await expect(page.getByTestId("vault-title")).toHaveText(p.display);
    await expect(page.getByText(/Current race|No race is running/).first()).toBeVisible();
    await expect(page.getByText("Scorecards")).toBeVisible();
    await expect(page.getByTestId("panel-connect")).toBeVisible();
    await expect(page.getByTestId("timeline").or(page.getByTestId("timeline-empty"))).toBeVisible();
  }
  expect(errors).toEqual([]);
});

test("a racing live vault draws real against twin", async ({ page }) => {
  await page.goto("/app");
  await expect(page.getByTestId(`status-${live.pools[0]!.label}`)).toBeVisible();
  const racing = page.locator("[data-testid^=status-]", { hasText: "Racing" }).first();
  test.skip((await racing.count()) === 0, "no live vault is racing right now");
  const label = (await racing.getAttribute("data-testid"))!.replace("status-", "");
  const p = live.pools.find((x) => x.label === label)!;
  await page.goto(`/vault/${p.vault}`);
  await expect(page.getByTestId("race-standing")).toBeVisible();
  await expect(page.getByTestId("race-chart").or(page.getByTestId("race-chart-pending"))).toBeVisible();
  await expect(page.getByTestId("range-bar")).toBeVisible();
});

test("the outside LP and how-it-works pages render from live data", async ({ page }) => {
  await page.goto("/outside");
  await expect(page.getByTestId("unpaid-tag")).toHaveText("Scored, unpaid");
  await page.goto("/how");
  await expect(page.getByText("Why it has to be a hook")).toBeVisible();
  await expect(page.getByText(/^122×$/)).toBeVisible();
  expect(errors).toEqual([]);
});

test("dark is the default, and light mode persists across reloads", async ({ page }) => {
  await page.goto("/how");
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
  await page.getByTestId("theme-toggle").click();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "light");
  await page.reload();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "light");
  await page.goto("/");
  await expect(page.locator("html")).toHaveAttribute("data-theme", "light");
});

test("a refusing RPC shows a plain error and a retry, not a blank page", async ({ page }) => {
  await page.route(/sepolia\.unichain\.org/, (route) => route.fulfill({ status: 429, contentType: "application/json", body: '{"error":"rate limited"}' }));
  await page.goto("/app");
  await expect(page.locator(".skeleton").first()).toBeVisible();
  await expect(page.getByTestId("error-state")).toContainText("Could not read the vaults", { timeout: 60_000 });
  await expect(page.getByRole("button", { name: "Try again" })).toBeVisible();
  await expect(page.getByTestId("chain-label")).toContainText("RPC unreachable");
  await page.goto("/");
  await expect(page.getByTestId("live-source")).toContainText("did not answer", { timeout: 60_000 });
  await expect(page.getByTestId("hero-launch")).toBeVisible();
});
