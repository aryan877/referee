import type { Page } from "@playwright/test";

export async function injectWallet(page: Page, opts: { rpc: string; account: string; chainId: number }) {
  await page.addInitScript(({ rpc, account, chainId }) => {
    type Listener = (...args: unknown[]) => void;
    const listeners = new Map<string, Set<Listener>>();
    let connected = false;
    let id = 1;
    const hexChain = `0x${chainId.toString(16)}`;
    async function forward(method: string, params: unknown[] | undefined) {
      const response = await fetch(rpc, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ jsonrpc: "2.0", id: id++, method, params: params ?? [] }),
      });
      const body = await response.json();
      if (body.error) {
        const error = new Error(body.error.message) as Error & { code?: number; data?: unknown };
        error.code = body.error.code;
        error.data = body.error.data;
        throw error;
      }
      return body.result;
    }
    const provider = {
      isMetaMask: true,
      _events: {},
      _state: { accounts: [] as string[], isConnected: true, isUnlocked: true, initialized: true, isPermanentlyDisconnected: false },
      async request({ method, params }: { method: string; params?: unknown[] }) {
        switch (method) {
          case "eth_requestAccounts":
            connected = true;
            provider._state.accounts = [account];
            setTimeout(() => listeners.get("accountsChanged")?.forEach((l) => l([account])), 0);
            return [account];
          case "eth_accounts":
            return connected ? [account] : [];
          case "eth_chainId":
            return hexChain;
          case "net_version":
            return String(chainId);
          case "wallet_requestPermissions":
            connected = true;
            return [{ parentCapability: "eth_accounts" }];
          case "wallet_getPermissions":
            return connected ? [{ parentCapability: "eth_accounts" }] : [];
          case "wallet_revokePermissions":
            connected = false;
            return null;
          case "wallet_switchEthereumChain":
            if ((params?.[0] as { chainId: string }).chainId.toLowerCase() !== hexChain) {
              const error = new Error("Unrecognized chain") as Error & { code: number };
              error.code = 4902;
              throw error;
            }
            return null;
          case "wallet_addEthereumChain":
            return null;
          case "eth_sendTransaction": {
            const tx = { ...(params?.[0] as Record<string, unknown>), from: account };
            return forward("eth_sendTransaction", [tx]);
          }
          default:
            return forward(method, params);
        }
      },
      on(event: string, listener: Listener) {
        if (!listeners.has(event)) listeners.set(event, new Set());
        listeners.get(event)!.add(listener);
        return provider;
      },
      removeListener(event: string, listener: Listener) {
        listeners.get(event)?.delete(listener);
        return provider;
      },
    };
    Object.defineProperty(window, "ethereum", { value: provider, configurable: true });
  }, opts);
}
