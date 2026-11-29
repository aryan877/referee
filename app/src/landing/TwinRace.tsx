import { useMemo, useRef, useState } from "react";
import { Segmented } from "../components/ui";
import { useInView, useLoop, useReducedMotion } from "../hooks/motion";
import { useWidth } from "../hooks/useWidth";
import { cx } from "../lib/cx";

type Scenario = "helps" | "hurts";

const OLD: [number, number] = [100, 106];
const NEW: [number, number] = [104.5, 110.5];
const MOVE_PRICE = 107.5;
const N = 160;
const LOOP_MS = 12_000;

const PHASES = [
  { name: "Commit", from: 0, to: 0.08 },
  { name: "Drawn window", from: 0.08, to: 0.16 },
  { name: "Move", from: 0.16, to: 0.26 },
  { name: "Race", from: 0.26, to: 0.8 },
  { name: "Close", from: 0.8, to: 1 },
] as const;

const CAPTIONS: Record<(typeof PHASES)[number]["name"], string> = {
  Commit: "The curator commits to a new range before it is allowed to move.",
  "Drawn window": "A block hash draws the block it may move in, so it cannot pick its moment.",
  Move: "The vault moves. The hook keeps the range it left as the twin, which holds no money.",
  Race: "Every swap credits both, inside the swap: the real position from the pool, the twin from the hook.",
  Close: "",
};

const clamp = (v: number, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v));
const ease = (v: number) => v * v * (3 - 2 * v);

function series(scenario: Scenario) {
  const pre: number[] = [];
  for (let i = 0; i <= 40; i++) {
    const u = i / 40;
    pre.push(103 + (MOVE_PRICE - 103) * ease(u) + 0.7 * Math.sin(u * 17) * (1 - u));
  }
  const price: number[] = [];
  const real: number[] = [];
  const fair: number[] = [];
  const strict: number[] = [];
  let feeReal = 0;
  let feeTwin = 0;
  for (let i = 0; i <= N; i++) {
    const u = i / N;
    const wiggle = 1.5 * Math.sin(u * Math.PI * 4.6) + 0.85 * Math.sin(u * Math.PI * 11.4 + 1) + 0.45 * Math.sin(u * Math.PI * 26 + 2);
    const p = scenario === "helps" ? MOVE_PRICE + wiggle * Math.min(1, u * 6) + 0.6 * u : MOVE_PRICE - 5.6 * ease(clamp(u / 0.42)) + wiggle * 0.75 * Math.min(1, u * 6);
    const vol = (1 + 0.6 * Math.abs(Math.sin(u * 37))) / N;
    if (p >= NEW[0] && p <= NEW[1]) feeReal += vol;
    if (p >= OLD[0] && p <= OLD[1]) feeTwin += vol;
    const drift = scenario === "hurts" ? 0.07 * Math.max(0, NEW[0] - p) : 0;
    price.push(p);
    real.push(100 + 2 * feeReal - drift);
    fair.push(100 + 2 * feeTwin);
    strict.push(100 + 2 * feeTwin + 0.16 + 0.32 * feeTwin);
  }
  return { pre, price, real, fair, strict };
}

function line(points: [number, number][]) {
  return points.map(([x, y], i) => `${i ? "L" : "M"}${x.toFixed(1)},${y.toFixed(1)}`).join("");
}

export function TwinRace({ className }: { className?: string }) {
  const box = useRef<HTMLDivElement>(null);
  const inView = useInView(box, "-10% 0px");
  const reduced = useReducedMotion();
  const { ref, width } = useWidth<HTMLDivElement>(1040);
  const [scenario, setScenario] = useState<Scenario>("helps");
  const t = useLoop(LOOP_MS, inView, reduced, scenario);
  const data = useMemo(() => series(scenario), [scenario]);

  const W = width;
  const narrow = W < 640;
  const H = narrow ? 400 : 440;
  const xL = 16;
  const xR = W - 16;
  const xMove = xL + (xR - xL) * (narrow ? 0.2 : 0.17);
  const xMark = xMove + (xR - xMove) * 0.86;
  const top = [26, H * 0.5] as const;
  const bot = [H * 0.5 + 44, H - 30] as const;
  const py = (p: number) => top[1] - ((p - 98.6) / (112.2 - 98.6)) * (top[1] - top[0]);
  const vMax = Math.max(...data.real, ...data.strict) + 0.25;
  const vy = (v: number) => bot[1] - ((v - 99.55) / (vMax - 99.55)) * (bot[1] - bot[0]);
  const rx = (i: number) => xMove + ((xR - xMove) * i) / N;
  const hx = (i: number) => xL + ((xMove - xL) * i) / 40;

  const preDraw = clamp(t / 0.16);
  const move = ease(clamp((t - 0.16) / 0.1));
  const race = clamp((t - 0.26) / 0.54);
  const closing = clamp((t - 0.78) / 0.05);
  const verdict = clamp((t - 0.84) / 0.04);
  const windowGlow = clamp((t - 0.08) / 0.03) * (1 - clamp((t - 0.24) / 0.04));
  const phase = PHASES.find((p) => t >= p.from && t < p.to) ?? PHASES[4];

  const preCount = Math.max(1, Math.round(preDraw * 40));
  const raceCount = Math.round(race * N);
  const priceLine = line([
    ...data.pre.slice(0, preCount + 1).map((p, i) => [hx(i), py(p)] as [number, number]),
    ...(race > 0 ? data.price.slice(0, raceCount + 1).map((p, i) => [rx(i), py(p)] as [number, number]) : []),
  ]);
  const ghostPrice = line([...data.pre.map((p, i) => [hx(i), py(p)] as [number, number]), ...data.price.map((p, i) => [rx(i), py(p)] as [number, number])]);
  const ghost = (arr: number[]) => line(arr.map((v, i) => [rx(i), vy(v)] as [number, number]));
  const head = raceCount > 0 ? [rx(raceCount), py(data.price[raceCount]!)] : [hx(preCount), py(data.pre[preCount]!)];
  const valuePts = (arr: number[]) => arr.slice(0, raceCount + 1).map((v, i) => [rx(i), vy(v)] as [number, number]);
  const band =
    raceCount > 0
      ? line(valuePts(data.strict)) + data.fair.slice(0, raceCount + 1).reverse().map((v, i) => `L${rx(raceCount - i).toFixed(1)},${vy(v).toFixed(1)}`).join("") + "Z"
      : "";

  const win = scenario === "helps";
  const finalReal = data.real[N]! - 100;
  const finalFair = data.fair[N]! - 100;
  const finalStrict = data.strict[N]! - 100;
  const oldY = [py(OLD[1]), py(OLD[0])];
  const newY = [py(NEW[1]), py(NEW[0])];
  const realBandY = [oldY[0]! + (newY[0]! - oldY[0]!) * move, oldY[1]! + (newY[1]! - oldY[1]!) * move];
  const label = narrow
    ? { real: "Real position", twin: "Twin, no money" }
    : { real: "Real position: the new range, funded", twin: "Twin: the range it left, holds no money" };

  return (
    <div ref={box} className={cx("rounded-[28px] bg-surface p-5 shadow-card sm:p-8", className)} data-testid="twin-race">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <Segmented
          testId="twin-scenario"
          value={scenario}
          onChange={setScenario}
          options={[
            { value: "helps", label: "A move that helps" },
            { value: "hurts", label: "A move that hurts" },
          ]}
        />
        <div className="text-[13px] text-fg-3">Illustration. The app draws the real races from the chain.</div>
      </div>

      <div ref={ref} className="mt-6 w-full">
        <svg width={W} height={H} role="img" aria-label="The real position races its twin over the same swaps" className="block overflow-visible">
          <text x={xL} y={14} className="fill-fg-3 text-[12.5px]">Pool price and ranges</text>
          <text x={xL} y={bot[0] - 14} className="fill-fg-3 text-[12.5px]">
            Value with fees, 100 = the holding at the move
          </text>

          <rect x={xL} y={oldY[0]} width={Math.max(0, xMove - xL)} height={oldY[1]! - oldY[0]!} rx={10} className="fill-accent-ink" opacity={0.16 * (1 - move * 0.55)} />
          {move > 0 ? (
            <>
              <rect x={xMove} y={oldY[0]} width={xR - xMove} height={oldY[1]! - oldY[0]!} rx={10} className="fill-twin" opacity={0.12 * move} />
              <rect x={xMove} y={oldY[0]} width={xR - xMove} height={oldY[1]! - oldY[0]!} rx={10} fill="none" className="stroke-twin" strokeDasharray="6 5" strokeWidth={1.5} opacity={move} />
              <text x={xMove + 14} y={oldY[1]! + 19} className="fill-fg-2 text-[13px] font-medium" opacity={move}>
                {label.twin}
              </text>
            </>
          ) : null}
          <rect x={move > 0 ? xMove : xL} y={realBandY[0]} width={move > 0 ? xR - xMove : 0} height={realBandY[1]! - realBandY[0]!} rx={10} className="fill-accent-ink" opacity={0.17 * move} />
          {move > 0 ? (
            <text x={xMove + 14} y={realBandY[0]! - 9} className="fill-accent-ink text-[13px] font-semibold" opacity={move}>
              {label.real}
            </text>
          ) : (
            <text x={xL + 12} y={oldY[1]! - 12} className="fill-accent-ink text-[13px] font-semibold" opacity={0.9}>
              Real position
            </text>
          )}

          <rect x={xMove - 5} y={top[0] - 4} width={10} height={bot[1] - top[0] + 4} rx={5} className="fill-accent" opacity={0.18 * windowGlow} />
          <line x1={xMove} x2={xMove} y1={top[0]} y2={bot[1]} className="stroke-line-strong" strokeDasharray="2 4" />
          <rect x={xMark} y={bot[0]} width={xR - xMark} height={bot[1] - bot[0]} rx={6} className="fill-raised" opacity={closing} />
          <rect x={xMark} y={top[0]} width={xR - xMark} height={top[1] - top[0]} rx={6} className="fill-raised" opacity={closing * 0.7} />

          <path d={ghostPrice} fill="none" className="stroke-fg" strokeWidth={1.5} strokeLinejoin="round" opacity={0.12} />
          <path d={priceLine} fill="none" className="stroke-fg" strokeWidth={1.75} strokeLinejoin="round" strokeLinecap="round" />
          <circle cx={head[0]} cy={head[1]} r={4.5} className="fill-fg" />
          <circle cx={head[0]} cy={head[1]} r={9} className="fill-fg" opacity={0.12} />

          <line x1={xMove} x2={xR} y1={vy(100)} y2={vy(100)} className="stroke-line" />
          <path d={ghost(data.fair)} fill="none" className="stroke-twin" strokeWidth={1.4} strokeDasharray="5 4" opacity={0.3} />
          <path d={ghost(data.real)} fill="none" className="stroke-accent-ink" strokeWidth={2} strokeLinejoin="round" opacity={0.2} />
          {raceCount > 1 ? (
            <>
              <path d={band} className="fill-twin" opacity={0.16} />
              <path d={line(valuePts(data.strict))} fill="none" className="stroke-twin" strokeWidth={1} opacity={0.75} />
              <path d={line(valuePts(data.fair))} fill="none" className="stroke-twin" strokeWidth={1.6} strokeDasharray="5 4" />
              <path d={line(valuePts(data.real))} fill="none" className="stroke-accent-ink" strokeWidth={2.6} strokeLinejoin="round" strokeLinecap="round" />
              <circle cx={rx(raceCount)} cy={vy(data.real[raceCount]!)} r={4.5} className="fill-accent-ink" />
            </>
          ) : null}

          <text x={xMove} y={H - 8} textAnchor="middle" className="fill-fg-3 text-[12.5px]">Move</text>
          <text x={xMark} y={H - 8} textAnchor="middle" className="fill-fg-3 text-[12.5px]" opacity={narrow ? 0 : 1}>Mark window</text>
          <text x={xR} y={H - 8} textAnchor="end" className="fill-fg-3 text-[12.5px]">Close</text>

          {verdict > 0 ? (
            <g opacity={verdict} transform={`translate(${xR - (narrow ? 196 : 300)}, ${bot[0] - 6})`}>
              <rect width={narrow ? 196 : 300} height={narrow ? 52 : 56} rx={16} className="fill-surface" style={{ filter: "drop-shadow(0 6px 18px rgb(10 11 13 / 0.14))" }} />
              <rect x={14} y={14} width={narrow ? 46 : 52} height={narrow ? 24 : 28} rx={narrow ? 12 : 14} className={win ? "fill-win-soft" : "fill-loss-soft"} />
              <text x={14 + (narrow ? 23 : 26)} y={narrow ? 30.5 : 33} textAnchor="middle" className={cx("text-[13px] font-semibold", win ? "fill-win" : "fill-loss")}>
                {win ? "Win" : "Loss"}
              </text>
              <text x={narrow ? 70 : 78} y={narrow ? 31 : 33} className="fill-fg text-[13px] font-medium">
                {narrow ? (win ? "Curator paid" : "Pay clawed back") : win ? "Beat the stricter credit: paid 20%" : "Below fair share: pay clawed back"}
              </text>
            </g>
          ) : null}
        </svg>
      </div>

      <div className="mt-5 flex flex-wrap gap-x-6 gap-y-2 text-[13px] text-fg-2">
        <span className="inline-flex items-center gap-2">
          <span className="inline-block h-[3px] w-5 rounded-full bg-accent-ink" /> Real position, with its fees
          <span className="num font-medium text-fg">{race > 0.99 ? `${finalReal >= 0 ? "+" : "−"}${Math.abs(finalReal).toFixed(2)}%` : ""}</span>
        </span>
        <span className="inline-flex items-center gap-2">
          <span className="inline-block w-5 border-t-[1.6px] border-dashed border-twin" /> Twin, fair-share credit
          <span className="num font-medium text-fg">{race > 0.99 ? `+${finalFair.toFixed(2)}%` : ""}</span>
        </span>
        <span className="inline-flex items-center gap-2">
          <span className="inline-block h-2.5 w-5 rounded-sm bg-twin/30" /> Up to its stricter credit
          <span className="num font-medium text-fg">{race > 0.99 ? `+${finalStrict.toFixed(2)}%` : ""}</span>
        </span>
      </div>

      <div className="mt-7 grid grid-cols-5 gap-2 sm:gap-3" aria-hidden="true">
        {PHASES.map((p) => {
          const fill = clamp((t - p.from) / (p.to - p.from));
          const current = p === phase;
          return (
            <div key={p.name} className="min-w-0">
              <div className="h-1 overflow-hidden rounded-full bg-raised">
                <div className="h-full rounded-full bg-accent" style={{ width: `${fill * 100}%` }} />
              </div>
              <div className={cx("mt-2.5 truncate text-[12.5px] font-semibold sm:text-[14px]", current ? "text-fg" : "text-fg-3")}>{p.name}</div>
            </div>
          );
        })}
      </div>
      <p className="mt-3 min-h-[44px] max-w-[760px] text-[15px] leading-[22px] text-fg-2" aria-live="off">
        {phase.name === "Close"
          ? win
            ? "Close: both sides are marked at the average price over the last window. The move beat the twin's stricter credit, so the curator earns 20% of the gain, vesting over 13 weeks."
            : "Close: both sides are marked at the average price over the last window. The move fell below the twin's fair share, so unvested pay is clawed back."
          : CAPTIONS[phase.name]}
      </p>
    </div>
  );
}
