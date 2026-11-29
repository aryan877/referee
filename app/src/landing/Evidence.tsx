import { useRef } from "react";
import { useInView } from "../hooks/motion";
import { cx } from "../lib/cx";
import { integer } from "../lib/format";
import { MONEY } from "./data";

const usd = (n: number) => `$${integer(Math.abs(n))}`;
const signed = (n: number) => (n > 0 ? `+${usd(n)}` : n < 0 ? `−${usd(n)}` : "$0");

export function WashTest() {
  const ref = useRef<HTMLDivElement>(null);
  const shown = useInView(ref, "-15% 0px", true);
  const rows = [
    { label: "Fees the wash actually paid", value: 1, text: "1×", tone: "bg-fg-3", ink: "text-fg" },
    { label: "A dust-probe shadow credits", value: 122, text: "122×", tone: "bg-loss", ink: "text-loss", testId: "wash-shadow" },
    { label: "Referee's twin credits", value: 0, text: "0", tone: "bg-win", ink: "text-win", testId: "wash-twin" },
  ];
  return (
    <div ref={ref} className="rounded-[28px] bg-surface p-6 shadow-card sm:p-8" data-testid="wash-test">
      <div className="text-[14px] font-medium text-fg-2">Forty wash swaps through a range that holds only dust</div>
      <div className="mt-6 space-y-7">
        {rows.map((r, i) => (
          <div key={r.label}>
            <div className="flex items-baseline justify-between gap-4">
              <span className="text-[15px] font-medium text-fg">{r.label}</span>
              <span className={cx("num display text-[40px] leading-none sm:text-[52px]", r.ink)} data-testid={r.testId}>
                {r.text}
              </span>
            </div>
            <div className="mt-3 h-3 overflow-hidden rounded-full bg-raised">
              <div
                className={cx("h-full rounded-full transition-[width] duration-[1400ms] ease-out", r.tone)}
                style={{ width: shown ? `${r.value === 0 ? 0 : Math.max(1.2, (r.value / 122) * 100)}%` : "0%", transitionDelay: `${i * 160}ms` }}
              />
            </div>
          </div>
        ))}
      </div>
      <p className="mt-7 text-[13.5px] leading-[21px] text-fg-3">
        From <span className="font-mono text-fg-2">test_naiveShadow_inflatedByWash</span> and <span className="font-mono text-fg-2">test_twin_unmovedBySameWash</span>.
        Each step's stricter credit is capped at 1.5 times its share, and the race counts no gain.
      </p>
    </div>
  );
}

export function Highlights() {
  const items = [
    { k: "Honest re-centre", a: "$35,935", b: "$723", note: "Its moves left depositors $129,188 behind holding. They keep $35,212 more." },
    { k: "Wash trader, second wallet", a: "$41,280", b: "$597", note: "The wash wallet lost $678,562 to buy that $597." },
    { k: "Perfect foresight", a: "$107,535", b: "$11,112", note: "Its moves left depositors $34,093 ahead, and it was paid." },
  ];
  return (
    <div className="grid gap-4 md:grid-cols-3">
      {items.map((it) => (
        <div key={it.k} className="rounded-[24px] bg-surface p-6 shadow-card">
          <div className="text-[14px] font-semibold text-fg-2">{it.k}</div>
          <div className="mt-5 flex items-end gap-5">
            <div>
              <div className="num display text-[30px] leading-none text-fg-2 line-through decoration-[1.5px]">{it.a}</div>
              <div className="mt-2 text-[13px] text-fg-3">Flat 20% of fees</div>
            </div>
            <div>
              <div className="num display text-[30px] leading-none text-accent-ink">{it.b}</div>
              <div className="mt-2 text-[13px] text-fg-3">Referee paid</div>
            </div>
          </div>
          <div className="mt-5 text-[14.5px] leading-[22px] text-fg">{it.note}</div>
        </div>
      ))}
    </div>
  );
}

function Bar({ value, tone }: { value: number; tone: string }) {
  return (
    <div className="mt-1.5 h-1.5 w-full rounded-full bg-raised">
      <div className={cx("h-full rounded-full", tone)} style={{ width: `${value === 0 ? 0 : Math.max(1.5, (value / 107_535) * 100)}%` }} />
    </div>
  );
}

export function MoneyTable() {
  return (
    <div className="overflow-hidden rounded-[28px] bg-surface shadow-card" data-testid="money-table">
      <div className="overflow-x-auto">
        <table className="w-full min-w-[860px] text-left">
          <thead>
            <tr className="border-b border-line text-[13px] text-fg-2">
              <th className="py-4 pl-7 pr-4 font-medium">Curator</th>
              <th className="px-4 py-4 text-right font-medium">Depositor against doing nothing</th>
              <th className="w-[17%] px-4 py-4 font-medium">Flat 20% of fees</th>
              <th className="w-[17%] px-4 py-4 font-medium">20% above full-range par</th>
              <th className="w-[17%] py-4 pl-4 pr-7 font-medium">Referee paid</th>
            </tr>
          </thead>
          <tbody>
            {MONEY.map((m) => (
              <tr key={m.curator} className="border-b border-line last:border-0">
                <td className="py-4 pl-7 pr-4">
                  <div className="text-[15px] font-semibold text-fg">{m.curator}</div>
                  <div className="num mt-0.5 text-[13px] text-fg-3">W / L / NC {m.record}</div>
                </td>
                <td className={cx("num px-4 py-4 text-right text-[15px] font-medium", m.depositor < 0 ? "text-loss" : m.depositor > 0 ? "text-win" : "text-fg")}>{signed(m.depositor)}</td>
                <td className="px-4 py-4">
                  <div className="num text-[15px] font-medium text-fg">{usd(m.flat)}</div>
                  <Bar value={m.flat} tone="bg-twin" />
                </td>
                <td className="px-4 py-4">
                  <div className="num text-[15px] font-medium text-fg">{usd(m.par)}</div>
                  <Bar value={m.par} tone="bg-twin/60" />
                </td>
                <td className="py-4 pl-4 pr-7">
                  <div className="num text-[15px] font-semibold text-accent-ink">{usd(m.referee)}</div>
                  <Bar value={m.referee} tone="bg-accent" />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <p className="border-t border-line px-7 py-4 text-[13px] leading-[20px] text-fg-3">
        Real swaps of the Ethereum Uniswap v4 ETH/USDC 0.3% pool, 1 June to 31 October 2026, replayed through these contracts with other liquidity
        10 times the vault's. Means over 8 draws; a single run for doing nothing. A depositor who does nothing ends at $1,122,052. From
        evidence/RESULTS.md.
      </p>
    </div>
  );
}
