import { createContext, useContext } from "react";
import type { Chain } from "viem";
import type { Deployment } from "./deployment";
import type { LogStore } from "./logs";

export type AppContext = { dep: Deployment; chain: Chain; logs: LogStore; explorer: string | undefined };

export const DeploymentContext = createContext<AppContext | null>(null);

export function useApp(): AppContext {
  const value = useContext(DeploymentContext);
  if (!value) throw new Error("DeploymentContext missing");
  return value;
}

export type Theme = "dark" | "light";
export const ThemeContext = createContext<{ theme: Theme; setTheme: (t: Theme) => void }>({
  theme: "dark",
  setTheme: () => undefined,
});

export function useTheme() {
  return useContext(ThemeContext);
}
