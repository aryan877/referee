import { defineConfig, devices } from "@playwright/test";

const LIVE_URL = "http://127.0.0.1:4174";
const LOCAL_URL = "http://127.0.0.1:4175";
const projects = process.env.PW_PROJECTS ?? "";
const wantsLocal = !projects || /local/.test(projects);
const wantsLive = !projects || /live/.test(projects);

export default defineConfig({
  testDir: "e2e",
  timeout: 120_000,
  expect: { timeout: 30_000 },
  fullyParallel: false,
  workers: 1,
  retries: 0,
  reporter: [["list"]],
  outputDir: "test-results",
  use: { headless: true, trace: "retain-on-failure", screenshot: "only-on-failure", ...devices["Desktop Chrome"], viewport: { width: 1440, height: 900 } },
  projects: [
    { name: "local", testMatch: /local\.spec\.ts/, use: { baseURL: LOCAL_URL } },
    { name: "live", testMatch: /live\.spec\.ts/, use: { baseURL: LIVE_URL } },
    { name: "shots-local", testMatch: /shots\.spec\.ts/, use: { baseURL: LOCAL_URL }, metadata: { network: "local" } },
    { name: "shots-live", testMatch: /shots\.spec\.ts/, use: { baseURL: LIVE_URL }, metadata: { network: "live" } },
  ],
  webServer: [
    ...(wantsLive
      ? [{ command: "npx vite build --logLevel error --outDir dist && npx vite preview --port 4174 --strictPort --outDir dist", url: LIVE_URL, reuseExistingServer: true, timeout: 240_000 }]
      : []),
    ...(wantsLocal
      ? [{ command: "VITE_NETWORK=local npx vite build --logLevel error --outDir dist-local && npx vite preview --port 4175 --strictPort --outDir dist-local", url: LOCAL_URL, reuseExistingServer: true, timeout: 240_000 }]
      : []),
  ],
});
