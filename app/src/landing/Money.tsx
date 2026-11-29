import { useRef } from "react";
import { useInView } from "../hooks/motion";
import { cx } from "../lib/cx";
import { integer } from "../lib/format";
import { MONEY } from "./data";

const usd = (n: number) => `$${integer(Math.abs(n))}`;
const signed = (n: number) => (n > 0 ? `+${usd(n)}` : n < 0 ? `−${usd(n)}` : "$0");
const MAX = Math.max(...MONEY.map((m) => m.flat));

function Grow({ pct, shown, tone, delay = 0, className }: { pct: number; shown: boolean; tone: string; delay?: number; className?: string }) {
  return (
    <div className={cx("overflow-hidden rounded-full bg-raised", className)}>
      <div
        className={cx("h-full rounded-full transition-[width] duration-[1300ms] ease-[cubic-bezier(0.2,0.7,0.2,1)]", tone)}
        style={{ width: shown ? `${pct === 0 ? 0 : Math.max(1.2, pct)}%` : "0%", transitionDelay: `${delay}ms` }}
      />
    </div>
  );
}

export function MoneyCompare() {
  const ref = useRef<HTMLDivElement>(null);
  const shown = useInView(ref, "-12% 0px", true);
  const honest = MONEY.find((m) => m.curator === "Honest re-centre")!;
  return (
    <div ref={ref} className="rounded-[32px] bg-surface p-7 shadow-card sm:p-9" data-testid="money-compare">
      <div className="text-[15px] font-semibold text-fg">One honest manager, five months of real swaps</div>
      <div className="mt-1 text-[14px] text-fg-2">It re-centred its range each time the price neared an edge. ETH/USDC, 1 June to 31 October 2026.</div>

      <div className="mt-9 space-y-7">
        <div>
          <div className="flex items-baseline justify-between gap-4">
            <span className="text-[15px] font-medium text-fg-2">A flat 20% of fees paid it</span>
            <span className="num display text-[44px] leading-none text-fg sm:text-[52px]">{usd(honest.flat)}</span>
          </div>
          <Grow pct={100} shown={shown} tone="bg-fg-3" className="mt-3.5 h-3" />
        </div>
        <div>
          <div className="flex items-baseline justify-between gap-4">
            <span className="text-[15px] font-medium text-fg-2">Referee paid it</span>
            <span className="num display text-[44px] leading-none text-accent-ink sm:text-[52px]" data-testid="money-referee">
              {usd(honest.referee)}
            </span>
          </div>
          <Grow pct={(honest.referee / honest.flat) * 100} shown={shown} tone="bg-accent" delay={250} className="mt-3.5 h-3" />
        </div>
      </div>

      <div className="mt-9 grid gap-6 border-t border-line pt-7 sm:grid-cols-2">
        <div>
          <div className="num display text-[30px] leading-none text-win">+{usd(honest.flat - honest.referee)}</div>
          <div className="mt-2 text-[14px] leading-[21px] text-fg-2">stays with depositors instead of going to the manager</div>
        </div>
        <div>
          <div className="num display text-[30px] leading-none text-loss">{signed(honest.depositor)}</div>
          <div className="mt-2 text-[14px] leading-[21px] text-fg-2">is what its moves cost depositors, against a manager that did nothing</div>
        </div>
      </div>
    </div>
  );
}

export function StrategyBars() {
  const ref = useRef<HTMLDivElement>(null);
  const shown = useInView(ref, "-10% 0px", true);
  return (
    <div ref={ref} className="overflow-hidden rounded-[32px] bg-surface shadow-card" data-testid="money-table">
      <div className="hidden grid-cols-[minmax(0,250px)_minmax(0,1fr)_170px] gap-8 border-b border-line px-8 py-4 text-[13px] font-medium text-fg-2 md:grid">
        <span>Manager</span>
        <span className="flex gap-6">
          <span className="inline-flex items-center gap-2">
            <span className="inline-block h-2 w-4 rounded-full bg-fg-3" /> Flat 20% of fees
          </span>
          <span className="inline-flex items-center gap-2">
            <span className="inline-block h-2 w-4 rounded-full bg-accent" /> Referee paid
          </span>
        </span>
        <span className="text-right">Depositors against doing nothing</span>
      </div>
      <ul>
        {MONEY.map((m, i) => (
          <li key={m.curator} className="grid gap-3 border-b border-line px-6 py-5 last:border-0 md:grid-cols-[minmax(0,250px)_minmax(0,1fr)_170px] md:items-center md:gap-8 md:px-8">
            <div>
              <div className="text-[15.5px] font-semibold text-fg">{m.curator}</div>
              <div className="num mt-0.5 text-[13px] text-fg-3">
                {m.record === "0 / 0 / 0" ? "Never moves" : `${m.record} wins, losses, no calls`}
              </div>
            </div>
            <div className="grid gap-2">
              <div className="flex items-center gap-3">
                <Grow pct={(m.flat / MAX) * 100} shown={shown} tone="bg-fg-3" delay={i * 60} className="h-2 flex-1" />
                <span className="num w-[84px] text-right text-[14px] font-medium text-fg-2">{usd(m.flat)}</span>
              </div>
              <div className="flex items-center gap-3">
                <Grow pct={(m.referee / MAX) * 100} shown={shown} tone="bg-accent" delay={i * 60 + 150} className="h-2 flex-1" />
                <span className="num w-[84px] text-right text-[14px] font-semibold text-accent-ink">{usd(m.referee)}</span>
              </div>
            </div>
            <div className={cx("num text-[15px] font-semibold md:text-right", m.depositor < 0 ? "text-loss" : m.depositor > 0 ? "text-win" : "text-fg")}>
              {signed(m.depositor)}
            </div>
          </li>
        ))}
      </ul>
      <p className="border-t border-line px-6 py-5 text-[13px] leading-[20px] text-fg-3 md:px-8">
        Real swaps of the Ethereum Uniswap v4 ETH/USDC 0.3% pool, 1 June to 31 October 2026, replayed through these contracts with other
        liquidity ten times the vault's. Means over 8 draws, one run for the manager that never moves. A depositor with that manager ends at
        $1,122,052. From evidence/RESULTS.md, rebuilt by evidence/run.sh.
      </p>
    </div>
  );
}
