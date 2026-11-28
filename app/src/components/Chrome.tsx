import { ConnectButton } from "@rainbow-me/rainbowkit";
import { useAccount, useSwitchChain } from "wagmi";
import { useChainClock } from "../hooks/data";
import { useApp, useTheme } from "../lib/context";
import { integer } from "../lib/format";
import { href, type Route } from "../lib/router";
import { Address, Button, Notice } from "./ui";
import { cx } from "../lib/cx";

const NAV: { label: string; route: Route; match: Route["page"][] }[] = [
  { label: "Vaults", route: { page: "vaults" }, match: ["vaults", "vault"] },
  { label: "Outside LPs", route: { page: "outside" }, match: ["outside"] },
  { label: "How it works", route: { page: "how" }, match: ["how"] },
];

function ThemeToggle() {
  const { theme, setTheme } = useTheme();
  const next = theme === "dark" ? "light" : "dark";
  return (
    <button
      type="button"
      data-testid="theme-toggle"
      onClick={() => setTheme(next)}
      aria-label={`Switch to ${next} mode`}
      title={`Switch to ${next} mode`}
      className="flex h-10 w-10 items-center justify-center rounded-[10px] text-fg-2 hover:bg-raised hover:text-fg"
    >
      <svg width="18" height="18" viewBox="0 0 18 18" aria-hidden="true">
        <circle cx="9" cy="9" r="7.25" fill="none" stroke="currentColor" strokeWidth="1.5" />
        <path d="M9 1.75a7.25 7.25 0 0 1 0 14.5z" fill="currentColor" />
      </svg>
    </button>
  );
}

function Connect() {
  return (
    <ConnectButton.Custom>
      {({ account, chain, openConnectModal, openAccountModal, openChainModal, mounted }) => {
        const ready = mounted;
        if (!ready) return <div className="h-10 w-[132px]" aria-hidden="true" />;
        if (!account || !chain) {
          return (
            <Button testId="connect-wallet" onClick={openConnectModal}>
              Connect wallet
            </Button>
          );
        }
        if (chain.unsupported) {
          return (
            <Button testId="wrong-network" variant="danger" onClick={openChainModal}>
              Wrong network
            </Button>
          );
        }
        return (
          <button
            type="button"
            data-testid="account-button"
            onClick={openAccountModal}
            className="flex h-10 items-center gap-2 rounded-[10px] bg-raised px-3.5 font-mono text-[13.5px] text-fg hover:bg-line-strong"
          >
            {account.displayName}
          </button>
        );
      }}
    </ConnectButton.Custom>
  );
}

export function Header({ route }: { route: Route }) {
  const { dep } = useApp();
  const clock = useChainClock();
  return (
    <header className="sticky top-0 z-30 border-b border-line bg-bg/85 backdrop-blur-md">
      <div className="mx-auto flex h-16 max-w-[1280px] items-center gap-6 px-6">
        <a href="#/" className="flex items-center gap-2.5 text-fg" aria-label="Referee home">
          <svg width="26" height="26" viewBox="0 0 32 32" aria-hidden="true">
            <rect width="32" height="32" rx="8" className="fill-accent" />
            <path d="M9 22V10h7.2c2.7 0 4.5 1.6 4.5 4 0 1.8-1 3.1-2.6 3.7L21.5 22h-3.2l-3-4h-3.5v4zm3-7h4c1 0 1.7-.5 1.7-1.3s-.7-1.3-1.7-1.3h-4z" fill="white" />
          </svg>
          <span className="text-[18px] font-medium tracking-[-0.01em]">Referee</span>
        </a>
        <nav className="hidden items-center gap-1 md:flex" aria-label="Main">
          {NAV.map((item) => {
            const active = item.match.includes(route.page);
            return (
              <a
                key={item.label}
                href={href(item.route)}
                aria-current={active ? "page" : undefined}
                className={cx(
                  "rounded-[10px] px-3.5 py-2 text-[14.5px] font-medium transition-colors",
                  active ? "bg-raised text-fg" : "text-fg-2 hover:text-fg",
                )}
              >
                {item.label}
              </a>
            );
          })}
        </nav>
        <div className="ml-auto flex items-center gap-2">
          <div className="hidden text-right leading-tight lg:block" data-testid="chain-label">
            <div className="text-[13.5px] text-fg">{dep.network}</div>
            <div className="num text-[12.5px] text-fg-3">
              {clock.data ? `Block ${integer(clock.data.number)}` : clock.isError ? "RPC unreachable" : "Reading chain"}
            </div>
          </div>
          <ThemeToggle />
          <Connect />
        </div>
      </div>
      <nav className="flex gap-1 overflow-x-auto border-t border-line px-4 py-2 md:hidden" aria-label="Main mobile">
        {NAV.map((item) => {
          const active = item.match.includes(route.page);
          return (
            <a
              key={item.label}
              href={href(item.route)}
              className={cx("whitespace-nowrap rounded-lg px-3 py-1.5 text-[14px] font-medium", active ? "bg-raised text-fg" : "text-fg-2")}
            >
              {item.label}
            </a>
          );
        })}
      </nav>
    </header>
  );
}

export function NetworkBanner() {
  const { chain: expected, dep } = useApp();
  const { chain, isConnected, chainId } = useAccount();
  const { switchChain, isPending, error } = useSwitchChain();
  if (!isConnected || chainId === expected.id) return null;
  return (
    <div className="mx-auto max-w-[1280px] px-6 pt-5">
      <Notice
        tone="warn"
        testId="wrong-network-banner"
        title={`Your wallet is on ${chain?.name ?? `chain ${chainId}`}`}
        action={
          <Button size="sm" onClick={() => switchChain({ chainId: expected.id })} disabled={isPending} testId="switch-network">
            {isPending ? "Check your wallet" : `Switch to ${dep.network}`}
          </Button>
        }
      >
        {error ? "The wallet did not switch. Add the network in your wallet, then try again." : `Referee runs on ${dep.network}. Reading still works; sending needs the right network.`}
      </Notice>
    </div>
  );
}

export function Footer() {
  const { dep, explorer } = useApp();
  const a = dep.addresses;
  const rows: [string, string | undefined][] = [
    ["RefereeHook", a.hook],
    ["RefereeLens", a.lens],
    ["VaultPlanner", a.planner],
    ["VaultFactory", a.factory],
    ["PoolManager", a.manager],
    ["PositionAdapter", a.positions],
    ["Token 0", a.token0],
    ["Token 1", a.token1],
  ];
  return (
    <footer className="mt-20 border-t border-line" data-testid="footer">
      <div className="mx-auto max-w-[1280px] px-6 py-10">
        <div className="grid gap-10 lg:grid-cols-[1fr_2fr]">
          <div>
            <div className="text-[15px] font-medium text-fg">Referee</div>
            <p className="mt-2 max-w-sm text-[14px] leading-[22px] text-fg-2">
              A Uniswap v4 hook that scores each move of a liquidity manager against the range it left, and a vault that pays
              only for moves that beat it. Every number on this site is read from {dep.network}; nothing is cached on a server.
            </p>
            <p className="mt-3 text-[13px] text-fg-3">
              Chain {dep.chain_id}. Deployed at block <span className="num">{integer(dep.deploy_block)}</span>.
              {explorer ? null : " No block explorer on a local chain."}
            </p>
          </div>
          <div>
            <div className="mb-3 text-[13.5px] text-fg-2">Contracts</div>
            <dl className="grid gap-x-8 gap-y-2 sm:grid-cols-2">
              {rows
                .filter((r): r is [string, string] => !!r[1])
                .map(([name, address]) => (
                  <div key={name} className="flex items-baseline justify-between gap-3 border-b border-line pb-2">
                    <dt className="text-[14px] text-fg">{name}</dt>
                    <dd>
                      <Address value={address} />
                    </dd>
                  </div>
                ))}
            </dl>
          </div>
        </div>
      </div>
    </footer>
  );
}
