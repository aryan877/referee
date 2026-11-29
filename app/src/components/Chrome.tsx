import { ConnectButton } from "@rainbow-me/rainbowkit";
import { useAccount, useSwitchChain } from "wagmi";
import { Wordmark } from "../brand/Mark";
import { useChainClock } from "../hooks/data";
import { useApp, useTheme } from "../lib/context";
import { cx } from "../lib/cx";
import { integer } from "../lib/format";
import { href, type Route } from "../lib/router";
import { Address, Button, Notice } from "./ui";

export const GITHUB = "https://github.com/aryan877/referee";

const NAV: { label: string; route: Route; match: Route["page"][] }[] = [
  { label: "Vaults", route: { page: "vaults" }, match: ["vaults", "vault"] },
  { label: "Outside LPs", route: { page: "outside" }, match: ["outside"] },
  { label: "How it works", route: { page: "how" }, match: ["how"] },
];

export function ThemeToggle() {
  const { theme, setTheme } = useTheme();
  const next = theme === "dark" ? "light" : "dark";
  return (
    <button
      type="button"
      data-testid="theme-toggle"
      onClick={() => setTheme(next)}
      aria-label={`Switch to ${next} mode`}
      title={`Switch to ${next} mode`}
      className="flex h-10 w-10 items-center justify-center rounded-full text-fg-2 transition-colors hover:bg-raised hover:text-fg"
    >
      {theme === "dark" ? (
        <svg width="19" height="19" viewBox="0 0 20 20" aria-hidden="true">
          <circle cx="10" cy="10" r="3.6" fill="currentColor" />
          <path d="M10 1.8v2.1M10 16.1v2.1M18.2 10h-2.1M3.9 10H1.8M15.8 4.2l-1.5 1.5M5.7 14.3l-1.5 1.5M15.8 15.8l-1.5-1.5M5.7 5.7 4.2 4.2" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" />
        </svg>
      ) : (
        <svg width="18" height="18" viewBox="0 0 20 20" aria-hidden="true">
          <path d="M16.6 12.6A7 7 0 0 1 7.4 3.4a7 7 0 1 0 9.2 9.2Z" fill="currentColor" />
        </svg>
      )}
    </button>
  );
}

function Connect() {
  return (
    <ConnectButton.Custom>
      {({ account, chain, openConnectModal, openAccountModal, openChainModal, mounted }) => {
        if (!mounted) return <div className="h-10 w-[140px]" aria-hidden="true" />;
        if (!account || !chain) {
          return (
            <Button testId="connect-wallet" size="sm" className="h-10 px-5" onClick={openConnectModal}>
              Connect wallet
            </Button>
          );
        }
        if (chain.unsupported) {
          return (
            <Button testId="wrong-network" variant="danger" size="sm" className="h-10 px-5" onClick={openChainModal}>
              Wrong network
            </Button>
          );
        }
        return (
          <button
            type="button"
            data-testid="account-button"
            onClick={openAccountModal}
            className="flex h-10 items-center gap-2 rounded-full bg-raised px-4 font-mono text-[13.5px] font-medium text-fg transition-colors hover:bg-line-strong"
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
    <header className="sticky top-0 z-30 border-b border-line bg-bg">
      <div className="mx-auto flex h-[68px] max-w-[1360px] items-center gap-8 px-6">
        <a href="/" className="flex items-center rounded-full" aria-label="Referee home">
          <Wordmark size={24} />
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
                  "rounded-full px-4 py-2 text-[15px] font-semibold transition-colors",
                  active ? "bg-raised text-fg" : "text-fg-2 hover:text-fg",
                )}
              >
                {item.label}
              </a>
            );
          })}
        </nav>
        <div className="ml-auto flex items-center gap-2">
          <div className="mr-2 hidden text-right leading-tight lg:block" data-testid="chain-label">
            <div className="text-[13.5px] font-semibold text-fg">{dep.network}</div>
            <div className="num text-[12.5px] text-fg-2">
              {clock.data ? `Block ${integer(clock.data.number)}` : clock.isError ? "RPC unreachable" : "Reading chain"}
            </div>
          </div>
          <ThemeToggle />
          <Connect />
        </div>
      </div>
      <nav className="flex gap-1 overflow-x-auto px-4 pb-2.5 md:hidden" aria-label="Main mobile">
        {NAV.map((item) => {
          const active = item.match.includes(route.page);
          return (
            <a
              key={item.label}
              href={href(item.route)}
              className={cx("whitespace-nowrap rounded-full px-3.5 py-1.5 text-[14px] font-semibold", active ? "bg-raised text-fg" : "text-fg-2")}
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
    <div className="mx-auto max-w-[1360px] px-6 pt-6">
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
        {error ? "The wallet didn't switch. Add the network in your wallet, then try again." : `Referee runs on ${dep.network}. You can still read everything, but sending needs the right network.`}
      </Notice>
    </div>
  );
}

function contractRows(dep: ReturnType<typeof useApp>["dep"]): [string, string][] {
  const a = dep.addresses;
  const rows: [string, string | undefined][] = [
    ["RefereeHook", a.hook],
    ["RefereeLens", a.lens],
    ["VaultFactory", a.factory],
    ["VaultPlanner", a.planner],
    ["PositionAdapter", a.positions],
    ["PoolManager", a.manager],
    ["Token 0", a.token0],
    ["Token 1", a.token1],
  ];
  return rows.filter((r): r is [string, string] => !!r[1]);
}

export function ContractList() {
  const { dep } = useApp();
  return (
    <dl className="grid gap-x-10 sm:grid-cols-2">
      {contractRows(dep).map(([name, address]) => (
        <div key={name} className="flex items-baseline justify-between gap-3 border-b border-line py-2.5">
          <dt className="text-[14px] text-fg-2">{name}</dt>
          <dd>
            <Address value={address} />
          </dd>
        </div>
      ))}
    </dl>
  );
}

export function Footer() {
  const { dep, explorer } = useApp();
  return (
    <footer className="mt-24 bg-wash" data-testid="footer">
      <div className="mx-auto max-w-[1360px] px-6 py-12">
        <div className="grid gap-10 lg:grid-cols-[1fr_2fr]">
          <div>
            <a href="/" aria-label="Referee home">
              <Wordmark size={22} />
            </a>
            <p className="mt-4 max-w-sm text-[14px] leading-[22px] text-fg-2">
              Referee is a Uniswap v4 hook that races each move of a liquidity manager against the range it left, and a vault that pays only for
              moves that beat it. Every number here is read from {dep.network} by your browser, with no server in between.
            </p>
            <p className="mt-3 text-[13px] text-fg-3">
              Chain {dep.chain_id}, deployed at block <span className="num">{integer(dep.deploy_block)}</span>.
              {explorer ? null : " No block explorer on a local chain."}
            </p>
            <a href={GITHUB} target="_blank" rel="noreferrer noopener" className="mt-4 inline-block text-[14px] font-semibold text-fg hover:text-accent-ink">
              Source on GitHub
            </a>
          </div>
          <div>
            <div className="mb-2 text-[14px] font-semibold text-fg">Contracts</div>
            <ContractList />
          </div>
        </div>
      </div>
    </footer>
  );
}
