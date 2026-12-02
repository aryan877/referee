import { useRef, type ReactNode } from "react";
import { RGlyph } from "../brand/Mark";
import { NetworkBadge, NetworkIcon } from "../brand/Network";
import { WRAP } from "../components/Chrome";
import { buttonClass } from "../components/button";
import { useInView } from "../hooks/motion";
import { useApp } from "../lib/context";
import { cx } from "../lib/cx";
import { WashTest } from "../landing/Evidence";
import { Proof, Rules } from "../landing/Facts";
import { HeroCard } from "../landing/HeroCard";
import { HookFlow } from "../landing/HookFlow";
import { LiveStats, Outcomes } from "../landing/Live";
import { MoneyCompare, StrategyBars } from "../landing/Money";
import { TwinRace } from "../landing/TwinRace";

function Reveal({ children, className, delay = 0 }: { children: ReactNode; className?: string; delay?: number }) {
  const ref = useRef<HTMLDivElement>(null);
  const shown = useInView(ref, "0px 0px -8% 0px", true);
  return (
    <div ref={ref} className={cx("reveal", className)} data-shown={shown} style={delay ? { transitionDelay: `${delay}ms` } : undefined}>
      {children}
    </div>
  );
}

function Heading({ eyebrow, title, lead, center, className }: { eyebrow: ReactNode; title: ReactNode; lead?: ReactNode; center?: boolean; className?: string }) {
  return (
    <Reveal className={cx(center ? "mx-auto max-w-[820px] text-center" : "max-w-[640px]", className)}>
      <div className={cx("flex items-center gap-2 text-[15px] font-semibold text-accent-ink", center && "justify-center")}>{eyebrow}</div>
      <h2 className="display mt-4 text-balance text-[40px] leading-[1.05] text-fg sm:text-[54px]">{title}</h2>
      {lead ? <p className={cx("mt-6 text-pretty text-[18px] leading-[29px] text-fg-2 sm:text-[19px] sm:leading-[30px]", center && "mx-auto max-w-[680px]")}>{lead}</p> : null}
    </Reveal>
  );
}

function Hero() {
  return (
    <section className={cx(WRAP, "grid items-center gap-12 pb-20 pt-12 sm:pt-16 lg:min-h-[calc(100svh-72px)] lg:grid-cols-[minmax(0,1fr)_minmax(0,540px)] lg:gap-14 lg:py-10 xl:gap-16")}>
      <div className="rise">
        <NetworkBadge prefix="Live on" />
        <h1 className="display mt-5 text-[46px] leading-[1.02] text-fg sm:text-[60px] xl:text-[64px]" data-testid="hero-title">
          Pay your LP manager only for moves that beat staying put.
        </h1>
        <p className="mt-7 max-w-[560px] text-pretty text-[19px] leading-[30px] text-fg-2 sm:text-[20px] sm:leading-[31px]" data-testid="hero-sub">
          Referee is a Uniswap v4 hook that races every move against the range the manager left, on the same real swaps. The vault pays for wins
          and claws pay back after losses.
        </p>
        <div className="mt-10 flex flex-wrap items-center gap-3">
          <a href="/app" className={buttonClass("primary", "xl")} data-testid="hero-launch">
            Launch app
          </a>
          <a href="/#how" className={buttonClass("secondary", "xl")}>
            How it works
          </a>
        </div>
        <div className="mt-14 border-t border-line pt-7">
          <LiveStats compact />
        </div>
      </div>

      <div className="rise relative mx-auto w-full max-w-[540px]" style={{ animationDelay: "120ms" }}>
        <div className="relative h-[660px] overflow-hidden rounded-[40px] bg-raised dark:bg-surface max-sm:h-[600px]" data-testid="hero-stage">
          <img
            src="/brand/ref.svg"
            alt="Referee mascot holding up a red card"
            className="absolute right-[17%] top-[2%] w-[46%] select-none"
            draggable={false}
            data-testid="hero-mascot"
          />
          <div className="absolute bottom-5 left-5 w-[min(348px,calc(100%-40px))] sm:bottom-7 sm:left-7">
            <HeroCard />
          </div>
        </div>
      </div>
    </section>
  );
}

function Money() {
  return (
    <section id="money" className="scroll-mt-[72px] bg-wash py-24 sm:py-32">
      <div className={WRAP}>
        <div className="grid items-center gap-12 lg:grid-cols-[minmax(0,1fr)_minmax(0,560px)] lg:gap-14 xl:gap-20">
          <Heading
            eyebrow="Why it matters"
            title="A flat fee pays for moves that lose money."
            lead={
              <>
                We replayed five months of real ETH/USDC swaps through these contracts. One honest manager's moves cost its depositors $129,188
                against doing nothing, and a flat 20% fee still paid it $35,935. Referee paid it $723.
              </>
            }
          />
          <Reveal delay={120}>
            <MoneyCompare />
          </Reveal>
        </div>

        <Reveal className="mt-24 sm:mt-28">
          <div className="mb-8 flex flex-col gap-3 lg:flex-row lg:items-end lg:justify-between lg:gap-12">
            <h3 className="display text-[30px] leading-[1.1] text-fg sm:text-[36px]">Every manager we replayed</h3>
            <p className="max-w-[560px] text-[16px] leading-[25px] text-fg-2">
              Referee paid nothing to the manager that never moves, where a flat fee took $12,084. It paid most, $11,112, to the only one whose
              moves left depositors ahead.
            </p>
          </div>
          <StrategyBars />
        </Reveal>
      </div>
    </section>
  );
}

function How() {
  return (
    <section id="how" className="scroll-mt-[72px] py-24 sm:py-32">
      <div className={WRAP}>
        <Heading
          center
          eyebrow="How it works"
          title="Every move races the range it left."
          lead="When the manager moves, the hook keeps the old range as a twin that holds no money. Every swap in the pool credits both, inside the swap. When the race ends, anyone can close it and the verdict goes on chain."
        />
        <Reveal className="mt-14 sm:mt-16">
          <TwinRace />
        </Reveal>
      </div>
    </section>
  );
}

function Pay() {
  return (
    <section id="pay" className="scroll-mt-[72px] bg-wash py-24 sm:py-32">
      <div className={WRAP}>
        <Heading
          eyebrow="What the vault does with it"
          title="The verdict sets the pay."
          lead="ScoredVault, the reference vault, reads each verdict from the hook and pays from it. The manager never grades its own work."
        />
        <Reveal className="mt-14">
          <Rules />
        </Reveal>
      </div>
    </section>
  );
}

function Hook() {
  return (
    <section id="hook" className="scroll-mt-[72px] py-24 sm:py-32">
      <div className={WRAP}>
        <div className="grid gap-10 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] lg:items-end lg:gap-14">
          <Heading
            eyebrow="Why it has to be a hook"
            title="Every swap passes through the hook."
            className="max-w-none"
          />
          <Reveal>
            <p className="text-pretty text-[18px] leading-[29px] text-fg-2 sm:text-[19px] sm:leading-[30px]">
              The twin holds no money, so the pool owes it nothing. Only code inside every swap can credit it on exactly the trades the real
              position saw. A router or an off-chain scorer sees only the trades sent through it.
            </p>
          </Reveal>
        </div>
        <Reveal className="mt-14">
          <HookFlow table={false} />
        </Reveal>
        <div className="mt-4 grid gap-4 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)]">
          <Reveal>
            <WashTest />
          </Reveal>
          <Reveal delay={100} className="h-full">
            <Proof />
          </Reveal>
        </div>
      </div>
    </section>
  );
}

function Live() {
  const { dep } = useApp();
  return (
    <section id="live" className="scroll-mt-[72px] bg-wash py-24 sm:py-32">
      <div className={WRAP}>
        <Heading
          eyebrow={
            <>
              <NetworkIcon size={20} />
              <span className="text-fg">Live on {dep.network}</span>
            </>
          }
          title="Every outcome has already happened on chain."
          lead="Referee runs in real time against Uniswap's own PoolManager. A bot replays the real ETH/USDC swaps at four times real speed on free test tokens, and no block is warped."
        />
        <Reveal className="mt-14">
          <Outcomes />
        </Reveal>
      </div>
    </section>
  );
}

function Cta() {
  return (
    <section className={cx(WRAP, "py-24 sm:py-32")}>
      <Reveal>
        <div className="relative overflow-hidden rounded-[40px] bg-accent px-8 py-16 text-white sm:px-16 sm:py-24">
          <RGlyph solid className="pointer-events-none absolute right-[7%] top-1/2 hidden h-[72%] w-auto -translate-y-1/2 text-white/[0.09] lg:block" />
          <div className="relative max-w-[640px]">
            <h2 className="display text-balance text-[40px] leading-[1.05] sm:text-[58px]">Deposit into the open vault and watch it race.</h2>
            <p className="mt-6 max-w-[540px] text-[18px] leading-[28px] text-white/80">
              Connect a wallet on Unichain Sepolia, mint free test tokens and deposit. You only need a little testnet ETH for gas.
            </p>
            <div className="mt-10 flex flex-wrap gap-3">
              <a href="/app" className="inline-flex h-14 items-center justify-center rounded-full bg-white px-8 text-[16.5px] font-semibold text-[#0052ff] transition-opacity hover:opacity-90" data-testid="cta-launch">
                Launch app
              </a>
              <a href="/how" className="inline-flex h-14 items-center justify-center rounded-full bg-white/15 px-8 text-[16.5px] font-semibold text-white transition-colors hover:bg-white/25">
                Read how it works
              </a>
            </div>
          </div>
        </div>
      </Reveal>
    </section>
  );
}

export function Landing() {
  return (
    <main>
      <Hero />
      <Money />
      <How />
      <Pay />
      <Hook />
      <Live />
      <Cta />
    </main>
  );
}
