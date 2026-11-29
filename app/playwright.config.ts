import { fileURLToPath } from "node:url";
import { defineConfig, devices } from "@playwright/test";

const LIVE_PORT = Number(process.env.PW_LIVE_PORT ?? 4174);
const LOCAL_PORT = Number(process.env.PW_LOCAL_PORT ?? 4175);
const LIVE_DIST = process.env.PW_LIVE_DIST ?? "dist";
const LOCAL_DIST = process.env.PW_LOCAL_DIST ?? "dist-local";
const LIVE_URL = `http://127.0.0.1:${LIVE_PORT}`;
const LOCAL_URL = `http://127.0.0.1:${LOCAL_PORT}`;
const LIVE_STATE = fileURLToPath(new URL("./test-results/.live-state.json", import.meta.url));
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
  outputDir: "test-results/artifacts",
  use: { headless: true, trace: "retain-on-failure", screenshot: "only-on-failure", ...devices["Desktop Chrome"], viewport: { width: 1440, height: 900 } },
  projects: [
    { name: "local", testMatch: /local\.spec\.ts/, use: { baseURL: LOCAL_URL } },
    { name: "live-setup", testMatch: /live\.setup\.ts/, use: { baseURL: LIVE_URL } },
    { name: "live", testMatch: /live\.spec\.ts/, dependencies: ["live-setup"], use: { baseURL: LIVE_URL, storageState: LIVE_STATE } },
    { name: "shots-local", testMatch: /shots\.spec\.ts/, use: { baseURL: LOCAL_URL }, metadata: { network: "local" } },
    { name: "shots-live", testMatch: /shots\.spec\.ts/, dependencies: ["live-setup"], use: { baseURL: LIVE_URL }, metadata: { network: "live" } },
  ],
  webServer: [
    ...(wantsLive
      ? [
          {
            command: `npx vite build --logLevel error --outDir ${LIVE_DIST} && npx vite preview --port ${LIVE_PORT} --strictPort --outDir ${LIVE_DIST}`,
            url: LIVE_URL,
            reuseExistingServer: !process.env.PW_FRESH,
            timeout: 240_000,
          },
        ]
      : []),
    ...(wantsLocal
      ? [
          {
            command: `VITE_NETWORK=local npx vite build --logLevel error --outDir ${LOCAL_DIST} && npx vite preview --port ${LOCAL_PORT} --strictPort --outDir ${LOCAL_DIST}`,
            url: LOCAL_URL,
            reuseExistingServer: !process.env.PW_FRESH,
            timeout: 240_000,
          },
        ]
      : []),
  ],
});
