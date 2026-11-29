import { darkTheme, lightTheme, RainbowKitProvider, type Theme as KitTheme } from "@rainbow-me/rainbowkit";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { useEffect, useMemo, useState } from "react";
import { WagmiProvider } from "wagmi";
import { App } from "./App";
import { DeploymentContext, ThemeContext, type Theme } from "./lib/context";
import type { Deployment } from "./lib/deployment";
import { LogStore } from "./lib/logs";
import { makeWagmiConfig } from "./lib/wagmi";

const queryClient = new QueryClient({
  defaultOptions: {
    queries: {
      retry: 3,
      retryDelay: (attempt) => Math.min(1_000 * 2 ** attempt, 12_000),
      refetchOnWindowFocus: false,
      structuralSharing: false,
    },
  },
});

function kitTheme(theme: Theme): KitTheme {
  const shared = { accentColor: "#0052ff", accentColorForeground: "#ffffff", borderRadius: "large" as const, fontStack: "system" as const, overlayBlur: "small" as const };
  const base = theme === "dark" ? darkTheme(shared) : lightTheme(shared);
  return {
    ...base,
    fonts: { body: '"Inter Variable", ui-sans-serif, system-ui, sans-serif' },
    radii: { ...base.radii, actionButton: "9999px", connectButton: "9999px", modal: "28px", modalMobile: "28px" },
    colors: {
      ...base.colors,
      modalBackground: theme === "dark" ? "#141519" : "#ffffff",
      modalBorder: theme === "dark" ? "rgba(255,255,255,0.06)" : "rgba(10,11,13,0.06)",
      modalText: theme === "dark" ? "#ffffff" : "#0a0b0d",
      modalTextSecondary: theme === "dark" ? "#8a919e" : "#5b616e",
      actionButtonSecondaryBackground: theme === "dark" ? "#1e2025" : "#eef0f3",
      generalBorder: theme === "dark" ? "rgba(138,145,158,0.14)" : "rgba(91,97,110,0.13)",
      profileForeground: theme === "dark" ? "#141519" : "#ffffff",
    },
  };
}

export function Root({ dep }: { dep: Deployment }) {
  const { config, chain } = useMemo(() => makeWagmiConfig(dep), [dep]);
  const logs = useMemo(() => new LogStore(dep), [dep]);
  const [theme, setThemeState] = useState<Theme>(() => (document.documentElement.dataset.theme === "light" ? "light" : "dark"));

  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    try {
      localStorage.setItem("referee-theme", theme);
    } catch {
      return;
    }
  }, [theme]);

  const app = useMemo(
    () => ({ dep, chain, logs, explorer: dep.explorer ?? chain.blockExplorers?.default.url }),
    [dep, chain, logs],
  );
  const themeValue = useMemo(() => ({ theme, setTheme: setThemeState }), [theme]);

  return (
    <WagmiProvider config={config}>
      <QueryClientProvider client={queryClient}>
        <RainbowKitProvider theme={kitTheme(theme)} initialChain={chain} modalSize="compact" appInfo={{ appName: "Referee" }}>
          <ThemeContext.Provider value={themeValue}>
            <DeploymentContext.Provider value={app}>
              <App />
            </DeploymentContext.Provider>
          </ThemeContext.Provider>
        </RainbowKitProvider>
      </QueryClientProvider>
    </WagmiProvider>
  );
}
