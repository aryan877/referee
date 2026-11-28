import { useWidth } from "../hooks/useWidth";
import { compact } from "../lib/format";
import type { Range } from "../lib/math";
import { tickToPrice } from "../lib/math";

const FULL = 800_000;

export function RangeBar({ real, twin, tick, realLabel = "Real position", twinLabel = "Twin, the range it left" }: { real: Range[]; twin: Range[]; tick: number; realLabel?: string; twinLabel?: string }) {
  const { ref, width } = useWidth<HTMLDivElement>();
  const finite = (r: Range) => ({ lower: Math.max(r.lower, tick - FULL / 40), upper: Math.min(r.upper, tick + FULL / 40) });
  const all = [...real, ...twin].map(finite);
  const lo = Math.min(tick, ...all.map((r) => r.lower));
  const hi = Math.max(tick, ...all.map((r) => r.upper));
  const span = Math.max(hi - lo, 20);
  const min = lo - span * 0.1;
  const max = hi + span * 0.1;
  const W = width;
  const x = (t: number) => ((t - min) / (max - min)) * W;
  const bar = (r: Range, yPos: number, cls: string, key: string) => {
    const f = finite(r);
    return <rect key={key} x={x(f.lower)} y={yPos} width={Math.max(3, x(f.upper) - x(f.lower))} height={12} rx={3} className={cls} />;
  };
  return (
    <div ref={ref} className="w-full" data-testid="range-bar">
      <svg width={W} height={64} role="img" aria-label="Ranges against the current price">
        <line x1={0} x2={W} y1={52} y2={52} className="stroke-line" />
        {real.map((r, i) => bar(r, 8, "fill-accent", `r${i}`))}
        {twin.map((r, i) => bar(r, 26, "fill-twin", `t${i}`))}
        <line x1={x(tick)} x2={x(tick)} y1={2} y2={52} className="stroke-fg" strokeWidth={1.5} />
        <text x={Math.min(Math.max(x(tick), 40), W - 40)} y={63} textAnchor="middle" className="num fill-fg-2 text-[11.5px]">
          price {compact(tickToPrice(tick), 5)}
        </text>
      </svg>
      <div className="mt-2 flex flex-wrap gap-x-5 gap-y-1 text-[13px] text-fg-2">
        <span className="inline-flex items-center gap-2">
          <span className="inline-block h-2.5 w-5 rounded-sm bg-accent" /> {realLabel}
        </span>
        <span className="inline-flex items-center gap-2">
          <span className="inline-block h-2.5 w-5 rounded-sm bg-twin" /> {twinLabel}
        </span>
        <span className="inline-flex items-center gap-2">
          <span className="inline-block h-3 w-px bg-fg" /> Pool price
        </span>
      </div>
    </div>
  );
}
