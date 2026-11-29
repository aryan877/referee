import { useRef, type ReactNode } from "react";
import { Logo3D } from "../brand/Logo3D";
import { Wordmark } from "../brand/Mark";
import { ContractList, GITHUB, ThemeToggle } from "../components/Chrome";
import { buttonClass } from "../components/button";
import { useInView } from "../hooks/motion";
import { useApp } from "../lib/context";
import { cx } from "../lib/cx";
import { integer } from "../lib/format";
import { Highlights, MoneyTable, WashTest } from "../landing/Evidence";
import { HookFlow } from "../landing/HookFlow";
import { LiveStats, Outcomes } from "../landing/Live";
import { TwinRace } from "../landing/TwinRace";

const LINKS = [
  { label: "How it works", href: "/#how" },
  { label: "Why a hook", href: "/#hook" },
  { label: "Results", href: "/#results" },
  { label: "Live", href: "/#live" },
];

function Reveal({ children, className }: { children: ReactNode; className?: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const shown = useInView(ref, "0px 0px -8% 0px", true);
  return (
    <div ref={ref} className={cx("reveal", className)} data-shown={shown}>
      {children}
    </div>
  );
}

function Nav() {
  return (
    <header className="sticky top-0 z-30 border-b border-line bg-bg">
      <div className="mx-auto flex h-[72px] max-w-[1240px] items-center gap-10 px-6">
        <a href="/" aria-label="Referee home" className="rounded-full">
          <Wordmark size={26} />
        </a>
        <nav className="hidden items-center gap-1 lg:flex" aria-label="Sections">
          {LINKS.map((l) => (
            <a key={l.href} href={l.href} className="rounded-full px-4 py-2 text-[15px] font-semibold text-fg-2 transition-colors hover:text-fg">
              {l.label}
            </a>
          ))}
          <a href={GITHUB} target="_blank" rel="noreferrer noopener" className="rounded-full px-4 py-2 text-[15px] font-semibold text-fg-2 transition-colors hover:text-fg">
            GitHub
          </a>
        </nav>
        <div className="ml-auto flex items-center gap-2">
          <ThemeToggle />
          <a href="/app" className={buttonClass("primary", "sm", "h-11 px-6 text-[15px]")} data-testid="nav-launch">
            Launch app
          </a>
        </div>
      </div>
    </header>
  );
}

function Hero() {
  const { dep } = useApp();
  return (
    <section className="mx-auto max-w-[1240px] px-6">
      <div className="grid items-center gap-6 pb-8 pt-12 sm:pt-16 lg:grid-cols-[minmax(0,1.12fr)_minmax(0,0.88fr)] lg:gap-10 lg:pb-6 lg:pt-14">
        <div className="rise">
          <div className="text-[15px] font-semibold text-accent-ink">A Uniswap v4 hook, live on {dep.network}</div>
          <h1 className="display mt-5 text-balance text-[44px] leading-[1.04] text-fg sm:text-[62px] xl:text-[72px]" data-testid="hero-title">
            Your LP manager gets paid even when its moves cost you money.
          </h1>
          <p className="mt-6 max-w-[580px] text-[19px] leading-[29px] text-fg-2 sm:text-[20px] sm:leading-[31px]">
            On five months of real ETH/USDC swaps, a flat 20% fee paid a re-centring manager $35,935 while its moves left depositors $129,188
            behind. Referee scores every move inside the pool and paid the same manager $723.
          </p>
          <div className="mt-9 flex flex-wrap items-center gap-3">
            <a href="/app" className={buttonClass("primary", "xl")} data-testid="hero-launch">
              Launch app
            </a>
            <a href="/#how" className={buttonClass("secondary", "xl")}>
              How it works
            </a>
          </div>
        </div>
        <div className="mx-auto w-full max-w-[320px] sm:max-w-[420px] lg:max-w-[540px]">
          <Logo3D />
        </div>
      </div>
      <div className="border-t border-line pb-16 pt-10 sm:pb-20">
        <div className="mb-7 text-[15px] font-semibold text-fg">Live on {dep.network}</div>
        <LiveStats />
      </div>
    </section>
  );
}

function Section({ id, eyebrow, title, lead, children, wash, aside }: { id: string; eyebrow: string; title: string; lead: ReactNode; children: ReactNode; wash?: boolean; aside?: ReactNode }) {
  return (
    <section id={id} className={cx("scroll-mt-[72px] py-20 sm:py-24", wash && "bg-wash")}>
      <div className="mx-auto max-w-[1240px] px-6">
        <Reveal>
          <div className="flex flex-col gap-6 lg:flex-row lg:items-end lg:justify-between">
            <div className="max-w-[780px]">
              <div className="text-[15px] font-semibold text-accent-ink">{eyebrow}</div>
              <h2 className="display mt-4 text-balance text-[38px] leading-[1.08] text-fg sm:text-[52px]">{title}</h2>
              <div className="mt-5 text-[18px] leading-[28px] text-fg-2">{lead}</div>
            </div>
            {aside}
          </div>
        </Reveal>
        <Reveal className="mt-10 sm:mt-12">{children}</Reveal>
      </div>
    </section>
  );
}

function Cta() {
  return (
    <section className="mx-auto max-w-[1240px] px-6 pb-24 pt-4">
      <Reveal>
        <div className="rounded-[36px] bg-accent px-8 py-16 text-center text-white sm:px-16 sm:py-24">
          <h2 className="display mx-auto max-w-[760px] text-[40px] leading-[1.06] sm:text-[60px]">Deposit into the Open vault and watch it race.</h2>
          <p className="mx-auto mt-6 max-w-[620px] text-[18px] leading-[28px] text-white/80">
            Connect a wallet on Unichain Sepolia, mint free test tokens and deposit. You only need a little testnet ETH for gas. Every race,
            scorecard and firing in the app is read straight from the chain.
          </p>
          <a href="/app" className="mt-10 inline-flex h-14 items-center justify-center rounded-full bg-white px-8 text-[16.5px] font-semibold text-[#0052ff] transition-opacity hover:opacity-90" data-testid="cta-launch">
            Launch app
          </a>
        </div>
      </Reveal>
    </section>
  );
}

function LandingFooter() {
  const { dep, explorer } = useApp();
  return (
    <footer className="bg-wash" data-testid="footer">
      <div className="mx-auto max-w-[1240px] px-6 py-16">
        <div className="grid gap-12 lg:grid-cols-[1fr_1.6fr]">
          <div>
            <Wordmark size={24} />
            <p className="mt-5 max-w-[360px] text-[14.5px] leading-[23px] text-fg-2">
              Referee is a Uniswap v4 hook that races each move of a liquidity manager against the range it left, and a vault that pays only for
              moves that beat it. Built for the Uniswap Hook Incubator, UHI11.
            </p>
            <div className="mt-6 flex flex-wrap gap-3">
              <a href="/app" className={buttonClass("primary", "sm")}>
                Launch app
              </a>
              <a href={GITHUB} target="_blank" rel="noreferrer noopener" className={buttonClass("secondary", "sm")}>
                GitHub
              </a>
            </div>
            <p className="mt-6 text-[13px] leading-[20px] text-fg-3">
              {dep.network}, chain {dep.chain_id}. Hook deployed at block <span className="num">{integer(dep.deploy_block)}</span>
              {explorer ? ", every contract source-verified on Blockscout" : ""}. MIT licence.
            </p>
          </div>
          <div>
            <div className="mb-2 text-[15px] font-semibold text-fg">Contracts</div>
            <ContractList />
          </div>
        </div>
      </div>
    </footer>
  );
}

export function Landing() {
  return (
    <div className="min-h-screen" data-testid="landing">
      <Nav />
      <main>
        <Hero />
        <Section
          id="how"
          wash
          eyebrow="How it works"
          title="Every move races the range it left."
          lead={
            <>
              A curator is the manager who moves a vault's liquidity between price ranges. When it moves, the hook (Referee's code, which Uniswap runs
              inside every swap in the pool) keeps the range it left as a twin that holds no money. The same real swaps credit both. When the race
              ends, the curator is paid only if its move beat the twin.
            </>
          }
        >
          <TwinRace />
        </Section>
        <Section
          id="hook"
          eyebrow="Why it has to be a hook"
          title="Only a hook sees every swap."
          lead={
            <>
              The twin holds no liquidity, so the pool owes it nothing and something else has to credit it. Every swap in a Referee pool runs the hook,
              from any router or contract, so the twin is credited on exactly the trades the real position saw. A router or an off-chain scorer sees
              only the trades sent through it.
            </>
          }
        >
          <HookFlow />
        </Section>
        <Section
          id="wash"
          wash
          eyebrow="The wash test"
          title="Wash trading can't buy a score."
          lead={
            <>
              Wash trading is trading with yourself to fake volume. A common way to track a range with no money is a dust probe: a tiny real position
              whose fees are scaled up. Forty wash swaps through it inflate its score 122 times over. Referee credits the twin step by step, so the
              same swaps credit it zero.
            </>
          }
        >
          <WashTest />
        </Section>
        <Section
          id="results"
          eyebrow="Five months of real ETH/USDC swaps"
          title="Depositors keep most of what a flat fee takes."
          lead={
            <>
              Real swaps from 1 June to 31 October 2026, replayed through these contracts. A flat fee pays for fees any LP would have earned, and
              paying above a full-range LP (par) still pays a curator that does nothing $9,175. Referee paid that one $0 and the perfect-foresight
              curator $11,112. Pay is a transfer, so the honest curator's depositors are still $129,188 behind holding.
            </>
          }
        >
          <Highlights />
          <div className="mt-4">
            <MoneyTable />
          </div>
        </Section>
        <Section
          id="live"
          wash
          eyebrow="Live on Unichain Sepolia"
          title="Wins get paid, and losses claw the pay back."
          lead={
            <>
              Pay vests over 13 weeks, so a later loss takes it back. A curator whose record falls 3% below its best is fired, and anyone can park its
              vault. Past ten times its own seed, a curator takes more deposits only by earning and keeping pay. Every row below ran in real time
              against Uniswap's own PoolManager, with a bot replaying the real ETH/USDC tape at four times real speed on test tokens.
            </>
          }
        >
          <Outcomes />
        </Section>
        <div className="pt-20 sm:pt-24">
          <Cta />
        </div>
      </main>
      <LandingFooter />
    </div>
  );
}
