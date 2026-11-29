import { useMemo, useState } from "react";
import { useWidth } from "../hooks/useWidth";
import { timeOfDay, dateTime } from "../lib/format";
import type { ArmPoint } from "../lib/race";

type Props = {
  points: ArmPoint[];
  start: number;
  end: number;
  markStart: number;
  base: number;
  now: number | undefined;
  lapse: boolean;
};

const H = 260;
const PAD = { top: 16, right: 64, bottom: 30, left: 12 };

function niceTicks(min: number, max: number, count = 4): number[] {
  const span = max - min || 1;
  const step0 = span / count;
  const mag = 10 ** Math.floor(Math.log10(step0));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * mag).find((s) => s >= step0) ?? step0;
  const first = Math.ceil(min / step) * step;
  const out: number[] = [];
  for (let v = first; v <= max + step * 1e-9; v += step) out.push(Number(v.toFixed(10)));
  return out;
}

export function RaceChart({ points, start, end, markStart, base, now, lapse }: Props) {
  const { ref, width } = useWidth<HTMLDivElement>();
  const [hover, setHover] = useState<number | null>(null);
  const innerW = Math.max(120, width - PAD.left - PAD.right);
  const innerH = H - PAD.top - PAD.bottom;

  const model = useMemo(() => {
    const idx = (v: number) => (base > 0 ? (v / base) * 100 : 100);
    const rows = points.map((p) => ({ t: p.t, real: idx(p.real), trade: idx(p.trade), cons: idx(p.cons) }));
    let lo = Infinity;
    let hi = -Infinity;
    for (const r of rows) {
      lo = Math.min(lo, r.real, r.trade, r.cons);
      hi = Math.max(hi, r.real, r.trade, r.cons);
    }
    if (!Number.isFinite(lo)) {
      lo = 99.9;
      hi = 100.1;
    }
    const pad = Math.max((hi - lo) * 0.18, 0.004);
    lo -= pad;
    hi += pad;
    return { rows, lo, hi };
  }, [points, base]);

  const x = (t: number) => PAD.left + ((Math.min(Math.max(t, start), end) - start) / Math.max(1, end - start)) * innerW;
  const y = (v: number) => PAD.top + (1 - (v - model.lo) / (model.hi - model.lo)) * innerH;
  const path = (key: "real" | "trade" | "cons") => model.rows.map((r, i) => `${i ? "L" : "M"}${x(r.t).toFixed(1)},${y(r[key]).toFixed(1)}`).join("");
  const band =
    model.rows.length > 1
      ? model.rows.map((r, i) => `${i ? "L" : "M"}${x(r.t).toFixed(1)},${y(r.cons).toFixed(1)}`).join("") +
        [...model.rows].reverse().map((r) => `L${x(r.t).toFixed(1)},${y(r.trade).toFixed(1)}`).join("") +
        "Z"
      : "";
  const yTicks = niceTicks(model.lo, model.hi);
  const tickCount = width < 520 ? 3 : 5;
  const xTicks = Array.from({ length: tickCount }, (_, i) => start + ((end - start) * i) / (tickCount - 1));
  const last = model.rows.at(-1);
  const hovered = hover !== null ? model.rows[hover] : undefined;

  function onMove(e: React.MouseEvent<SVGSVGElement>) {
    if (!model.rows.length) return;
    const rect = e.currentTarget.getBoundingClientRect();
    const px = e.clientX - rect.left;
    let best = 0;
    let bestD = Infinity;
    model.rows.forEach((r, i) => {
      const d = Math.abs(x(r.t) - px);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    });
    setHover(best);
  }

  return (
    <div ref={ref} className="relative w-full select-none" data-testid="race-chart">
      <svg width={width} height={H} onMouseMove={onMove} onMouseLeave={() => setHover(null)} role="img" aria-label="Real position against its twin over the race">
        <rect x={x(markStart)} y={PAD.top} width={Math.max(0, x(end) - x(markStart))} height={innerH} className="fill-raised" opacity={0.55} />
        <text x={x(markStart) + 6} y={PAD.top + 14} className="fill-fg-3 text-[12.5px]">
          Mark window
        </text>
        {yTicks.map((v) => (
          <g key={v}>
            <line x1={PAD.left} x2={PAD.left + innerW} y1={y(v)} y2={y(v)} className="stroke-line" strokeWidth={1} />
            <text x={PAD.left + innerW + 8} y={y(v) + 4} className="num fill-fg-3 text-[12.5px]">
              {v.toFixed(v % 1 === 0 ? 0 : Math.min(4, Math.max(1, -Math.floor(Math.log10(Math.abs(yTicks[1]! - yTicks[0]! || 1))))))}
            </text>
          </g>
        ))}
        {xTicks.map((t, i) => (
          <text key={i} x={x(t)} y={H - 8} textAnchor={i === 0 ? "start" : i === tickCount - 1 ? "end" : "middle"} className="num fill-fg-3 text-[12.5px]">
            {end - start > 2 * 86400 ? dateTime(t).replace(" UTC", "") : timeOfDay(t)}
          </text>
        ))}
        {band ? <path d={band} className="fill-twin" opacity={0.16} /> : null}
        {model.rows.length > 1 ? (
          <>
            <path d={path("trade")} fill="none" className="stroke-twin" strokeWidth={1.5} strokeDasharray="4 3" />
            <path d={path("cons")} fill="none" className="stroke-twin" strokeWidth={1} opacity={0.6} />
            <path d={path("real")} fill="none" className="stroke-accent-ink" strokeWidth={2.5} strokeLinejoin="round" />
          </>
        ) : null}
        {last ? <circle cx={x(last.t)} cy={y(last.real)} r={4} className="fill-accent-ink" /> : null}
        {now !== undefined && now < end ? (
          <line x1={x(now)} x2={x(now)} y1={PAD.top} y2={PAD.top + innerH} className="stroke-fg-3" strokeWidth={1} strokeDasharray="2 3" />
        ) : null}
        {hovered ? (
          <line x1={x(hovered.t)} x2={x(hovered.t)} y1={PAD.top} y2={PAD.top + innerH} className="stroke-fg-2" strokeWidth={1} />
        ) : null}
      </svg>
      {hovered ? (
        <div
          className="pointer-events-none absolute top-3 rounded-2xl bg-surface px-3.5 py-2.5 text-[12.5px] shadow-float"
          style={{ left: Math.min(Math.max(x(hovered.t) + 10, 0), width - 190) }}
        >
          <div className="num text-fg-2">{dateTime(hovered.t)}</div>
          <div className="num mt-1 text-fg">
            <span className="text-accent-ink">{lapse ? "Kept range" : "Real"}</span> {hovered.real.toFixed(4)}
          </div>
          <div className="num text-fg">
            <span className="text-fg-2">Twin, fair share</span> {hovered.trade.toFixed(4)}
          </div>
          <div className="num text-fg">
            <span className="text-fg-2">Twin, stricter</span> {hovered.cons.toFixed(4)}
          </div>
        </div>
      ) : null}
    </div>
  );
}
