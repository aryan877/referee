import { expect, test as setup } from "@playwright/test";
import { LIVE_STATE } from "./anvil";

setup("read the chain's logs once and keep them for the live tests", async ({ page }) => {
  setup.setTimeout(240_000);
  await page.goto("/");
  await expect(page.getByTestId("live-races")).toHaveText(/\d/, { timeout: 200_000 });
  await page.context().storageState({ path: LIVE_STATE });
});
