import { ConnectButton } from "@rainbow-me/rainbowkit";
import { useAccount, useSwitchChain } from "wagmi";
import { Wordmark } from "../brand/Mark";
import { NetworkIcon } from "../brand/Network";
import { useChainClock } from "../hooks/data";
import { useApp, useTheme } from "../lib/context";
import { cx } from "../lib/cx";
import { integer } from "../lib/format";
import { href, type Route } from "../lib/router";
import { buttonClass } from "./button";
import { Address, Button, Notice } from "./ui";

export const GITHUB = "https://github.com/aryan877/referee";

export const WRAP = "mx-auto w-full max-w-[1296px] px-6 lg:px-12";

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

function NavLinks({ route, mobile }: { route: Route; mobile?: boolean }) {
  return (
    <>
      {NAV.map((item) => {
        const active = item.match.includes(route.page);
        return (
          <a
            key={item.label}
            href={href(item.route)}
            aria-current={active ? "page" : undefined}
            className={cx(
              "whitespace-nowrap rounded-full font-semibold transition-colors",
              mobile ? "px-3.5 py-1.5 text-[14px]" : "px-4 py-2 text-[15px]",
              active ? "bg-raised text-fg" : "text-fg-2 hover:text-fg",
            )}
          >
            {item.label}
          </a>
        );
      })}
      <a
        href={GITHUB}
        target="_blank"
        rel="noreferrer noopener"
        className={cx("whitespace-nowrap rounded-full font-semibold text-fg-2 transition-colors hover:text-fg", mobile ? "px-3.5 py-1.5 text-[14px]" : "px-4 py-2 text-[15px]")}
      >
        GitHub
      </a>
    </>
  );
}

export function Header({ route }: { route: Route }) {
  const { dep } = useApp();
  const clock = useChainClock();
  const landing = route.page === "landing";
  return (
    <header className="sticky top-0 z-30 border-b border-line bg-bg/90 backdrop-blur-xl">
      <div className={cx(WRAP, "flex h-[72px] items-center gap-8")}>
        <a href="/" className="flex items-center gap-2 rounded-full" aria-label="Referee home">
          <img src="/brand/ref-face.svg" alt="" width={34} height={34} className="-my-1" draggable={false} />
          <Wordmark height={23} />
        </a>
        <nav className="hidden items-center gap-0.5 md:flex" aria-label="Main">
          <NavLinks route={route} />
        </nav>
        <div className="ml-auto flex items-center gap-2">
          {landing ? null : (
            <div className="mr-2 hidden items-center gap-2.5 rounded-full bg-raised py-1.5 pl-1.5 pr-4 lg:flex" data-testid="chain-label">
              <NetworkIcon size={28} className="rounded-full" />
              <div className="leading-tight">
                <div className="text-[13px] font-semibold text-fg">{dep.network}</div>
                <div className="num text-[12px] text-fg-2">
                  {clock.data ? `Block ${integer(clock.data.number)}` : clock.isError ? "RPC unreachable" : "Reading chain"}
                </div>
              </div>
            </div>
          )}
          <ThemeToggle />
          {landing ? (
            <a href="/app" className={buttonClass("primary", "sm", "h-11 px-6 text-[15px]")} data-testid="nav-launch">
              Launch app
            </a>
          ) : (
            <Connect />
          )}
        </div>
      </div>
      <nav className="flex gap-1 overflow-x-auto px-4 pb-2.5 md:hidden" aria-label="Main mobile">
        <NavLinks route={route} mobile />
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
    <div className={cx(WRAP, "pt-6")}>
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
    <footer className="bg-wash" data-testid="footer">
      <div className={cx(WRAP, "py-16 sm:py-20")}>
        <div className="grid gap-12 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.5fr)] lg:gap-20">
          <div>
            <a href="/" className="inline-flex items-center gap-3" aria-label="Referee home">
              <img src="/brand/ref-face.svg" alt="" width={48} height={48} draggable={false} />
              <Wordmark height={34} />
            </a>
            <p className="mt-5 max-w-[380px] text-[15px] leading-[24px] text-fg-2">
              A Uniswap v4 hook that scores every move an LP manager makes against the range it left, and a vault that pays only for the moves
              that win. Built for the Uniswap Hook Incubator, UHI11.
            </p>
            <div className="mt-7 flex flex-wrap gap-3">
              <a href="/app" className={buttonClass("primary", "sm", "h-11 px-5")}>
                Launch app
              </a>
              <a href={GITHUB} target="_blank" rel="noreferrer noopener" className={buttonClass("secondary", "sm", "h-11 px-5")}>
                Source on GitHub
              </a>
            </div>
            <div className="mt-8 flex items-center gap-2.5 text-[14px] font-semibold text-fg">
              <NetworkIcon size={22} />
              Live on {dep.network}
            </div>
            <p className="mt-3 text-[13px] leading-[20px] text-fg-3">
              Chain {dep.chain_id}. Deployed at block <span className="num">{integer(dep.deploy_block)}</span>
              {explorer ? ", every contract source-verified on Blockscout." : ". No block explorer on a local chain."} Every number in the app is
              read from the chain by your browser. MIT licence.
            </p>
          </div>
          <div>
            <div className="mb-3 text-[15px] font-semibold text-fg">Contracts</div>
            <ContractList />
          </div>
        </div>
      </div>
    </footer>
  );
}
