import { expect, test } from "@playwright/test";
import live from "../src/deployments/unichain-sepolia.json" with { type: "json" };

const errors: string[] = [];

test.beforeEach(async ({ page }) => {
  errors.length = 0;
  page.on("pageerror", (e) => errors.push(String(e)));
});

test("the vault list reads every live vault", async ({ page }) => {
  await page.goto("/#/");
  await expect(page.getByTestId("chain-label")).toContainText("Unichain Sepolia");
  for (const p of live.pools) {
    const row = page.getByTestId(`vault-row-${p.label}`);
    await expect(row).toBeVisible();
    await expect(page.getByTestId(`status-${p.label}`)).toHaveText(/^(Racing|Waiting|Fired)$/);
  }
  await expect(page.getByTestId("totals")).not.toContainText("–");
  const hook = page.getByTestId("footer").locator(`a[href*="${live.addresses.hook}"]`);
  await expect(hook).toHaveAttribute("href", `${live.explorer}/address/${live.addresses.hook}`);
  expect(errors).toEqual([]);
});

test("each live vault page shows its race, scorecards and deposit panel", async ({ page }) => {
  for (const p of live.pools.slice(0, 3)) {
    await page.goto(`/#/vault/${p.vault}`);
    await expect(page.getByTestId("vault-title")).toHaveText(p.display);
    await expect(page.getByText(/Current race|No race is running/).first()).toBeVisible();
    await expect(page.getByText("Scorecards")).toBeVisible();
    await expect(page.getByTestId("panel-connect")).toBeVisible();
    await expect(page.getByTestId("timeline").or(page.getByTestId("timeline-empty"))).toBeVisible();
  }
  expect(errors).toEqual([]);
});

test("a racing live vault draws real against twin", async ({ page }) => {
  await page.goto("/#/");
  await expect(page.getByTestId(`status-${live.pools[0]!.label}`)).toBeVisible();
  const racing = page.locator("[data-testid^=status-]", { hasText: "Racing" }).first();
  test.skip((await racing.count()) === 0, "no live vault is racing right now");
  const label = (await racing.getAttribute("data-testid"))!.replace("status-", "");
  const p = live.pools.find((x) => x.label === label)!;
  await page.goto(`/#/vault/${p.vault}`);
  await expect(page.getByTestId("race-standing")).toBeVisible();
  await expect(page.getByTestId("race-chart").or(page.getByTestId("race-chart-pending"))).toBeVisible();
  await expect(page.getByTestId("range-bar")).toBeVisible();
});

test("the outside LP and how-it-works pages render from live data", async ({ page }) => {
  await page.goto("/#/outside");
  await expect(page.getByTestId("unpaid-tag")).toHaveText("Scored, unpaid");
  await page.goto("/#/how");
  await expect(page.getByText("Why it has to be a hook")).toBeVisible();
  await expect(page.getByText(/^122×$/)).toBeVisible();
  expect(errors).toEqual([]);
});

test("light mode persists across reloads", async ({ page }) => {
  await page.goto("/#/how");
  await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
  await page.getByTestId("theme-toggle").click();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "light");
  await page.reload();
  await expect(page.locator("html")).toHaveAttribute("data-theme", "light");
});

test("a refusing RPC shows a plain error and a retry, not a blank page", async ({ page }) => {
  await page.route(/sepolia\.unichain\.org/, (route) => route.fulfill({ status: 429, contentType: "application/json", body: '{"error":"rate limited"}' }));
  await page.goto("/#/");
  await expect(page.locator(".skeleton").first()).toBeVisible();
  await expect(page.getByTestId("error-state")).toContainText("Could not read the vaults", { timeout: 60_000 });
  await expect(page.getByRole("button", { name: "Try again" })).toBeVisible();
  await expect(page.getByTestId("chain-label")).toContainText("RPC unreachable");
});
