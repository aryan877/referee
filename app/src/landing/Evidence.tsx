import { useRef } from "react";
import { useInView } from "../hooks/motion";
import { cx } from "../lib/cx";

export function WashTest() {
  const ref = useRef<HTMLDivElement>(null);
  const shown = useInView(ref, "-15% 0px", true);
  const rows = [
    { label: "Fees the wash actually paid", value: 1, text: "1×", tone: "bg-fg-3", ink: "text-fg" },
    { label: "A dust-probe shadow credits", value: 122, text: "122×", tone: "bg-loss", ink: "text-loss", testId: "wash-shadow" },
    { label: "Referee's twin credits", value: 0, text: "0", tone: "bg-win", ink: "text-win", testId: "wash-twin" },
  ];
  return (
    <div ref={ref} className="h-full rounded-[28px] bg-surface p-7 shadow-card sm:p-8" data-testid="wash-test">
      <div className="text-[15px] font-semibold text-fg">Wash trading can't buy a score</div>
      <div className="mt-1 text-[14px] text-fg-2">Forty wash swaps through a range that holds only dust</div>
      <div className="mt-8 space-y-7">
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
