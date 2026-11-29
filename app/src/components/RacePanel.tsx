import { useMemo, type ReactNode } from "react";
import type { Address, Hex } from "viem";
import { liveFor, liveKey, useNow, useRaceDetail, useRaceHistory } from "../hooks/data";
import { useApp } from "../lib/context";
import { duration, percent, sameAddress, dateTime } from "../lib/format";
import { F } from "../lib/flags";
import type { ChainEvent } from "../lib/logs";
import { armsAt, seatRanges, standing, twinRanges, type ArmPoint } from "../lib/race";
import type { RaceSample } from "../lib/reads";
import { RaceChart } from "./RaceChart";
import { RangeBar } from "./RangeBar";
import { Empty, ErrorState, Panel, SectionTitle, Skeleton, Tag } from "./ui";
import { cx } from "../lib/cx";

type Props = {
  poolId: Hex;
  slot0: Hex;
  seat: number;
  owner: Address;
  events: ChainEvent[] | undefined;
  idleNote?: ReactNode;
  action?: ReactNode;
  last?: ReactNode;
};

const CALL_TEXT = { win: "Win", loss: "Loss", nocall: "No call" } as const;

export function RacePanel({ poolId, slot0, seat, owner, events, idleNote, action, last }: Props) {
  const detail = useRaceDetail(poolId, slot0, seat);
  const { dep } = useApp();
  const now = useNow();
  const race = detail.data?.race;
  const open = !!race?.open;

  const startBlock = useMemo(() => {
    if (!race || !events) return undefined;
    const opened = events.filter(
      (e) => e.name === "RaceOpened" && sameAddress(e.args.owner as string, owner) && (e.args.id as string)?.toLowerCase() === poolId.toLowerCase() && Number(e.args.end) === race.end,
    );
    return opened.at(-1)?.block;
  }, [events, owner, poolId, race]);

  const history = useRaceHistory(poolId, slot0, seat, open ? startBlock : undefined, open ? race?.start : undefined);
  const points: ArmPoint[] = useMemo(() => {
    const d = detail.data;
    if (!d || !d.race.open) return [];
    const merged = new Map<string, RaceSample>();
    for (const s of history.data?.samples ?? []) merged.set(s.block.toString(), s);
    for (const s of liveFor(liveKey(dep.chain_id, poolId, seat, d.race.start))) merged.set(s.block.toString(), s);
    const stat = { race: d.race, seat: d.seat, idle0: d.idle0, idle1: d.idle1 };
    return [...merged.values()]
      .filter((s) => s.timestamp >= d.race.start)
      .sort((a, b) => (a.block < b.block ? -1 : 1))
      .map((s) => armsAt(stat, s));
  }, [detail.data, history.data, dep.chain_id, poolId, seat]);

  if (detail.isError && !detail.data) return <ErrorState title="Could not read the race" error={detail.error} onRetry={() => detail.refetch()} />;

  if (!detail.data) {
    return (
      <Panel>
        <Skeleton className="h-6 w-40" />
        <Skeleton className="mt-5 h-[260px] w-full" />
      </Panel>
    );
  }

  const d = detail.data;
  if (!d.race.open) {
    return (
      <Panel>
        <SectionTitle title="Current race" />
        <Empty title="No race is running">{idleNote ?? "A race starts when the curator moves. The hook then keeps the range it left as a twin and credits both on every swap."}</Empty>
        {last ? <div className="mt-4">{last}</div> : null}
      </Panel>
    );
  }

  const lapse = (d.race.flags & F.LAPSE) !== 0;
  const current = points.at(-1);
  const s = current ? standing(current) : undefined;
  const base = d.race.valueOpen > 0n ? Number(d.race.valueOpen) : (points[0]?.real ?? 0);
  const left = now !== undefined ? d.race.end - now : undefined;
  const over = left !== undefined && left <= 0;
  const inMark = now !== undefined && now >= d.race.markStart && !over;
  const progress = now !== undefined ? Math.min(1, Math.max(0, (now - d.race.start) / Math.max(1, d.race.end - d.race.start))) : 0;

  return (
    <Panel>
      <SectionTitle
        title={lapse ? "Current race, a lapse" : "Current race"}
        sub={
          lapse
            ? "The curator committed but did not move in its window. The range it kept races the range it committed to."
            : "The real position against its twin, the range it left, both credited on the same swaps."
        }
        aside={
          <div className="text-right">
            <Tag tone={over ? "warn" : inMark ? "warn" : "accent"} testId="race-clock">
              {over ? "Over, ready to close" : inMark ? "Mark window" : "Racing"}
            </Tag>
            <div className="num mt-1 text-[13px] text-fg-2">
              {left === undefined ? "" : over ? `Ended ${dateTime(d.race.end)}` : `${duration(left)} left of ${duration(d.race.end - d.race.start)}`}
            </div>
          </div>
        }
      />

      <div className="mb-6 h-1.5 w-full overflow-hidden rounded-full bg-raised">
        <div className="h-full rounded-full bg-accent transition-[width] duration-1000" style={{ width: `${progress * 100}%` }} />
      </div>

      <div className="grid gap-6 sm:grid-cols-3" data-testid="race-standing">
        <div title="What the range it left would have earned on the same swaps. Falling below this is a loss">
          <div className="text-[14px] font-medium text-fg-2">Against the twin's fair share</div>
          <div className={cx("num mt-1.5 text-[28px] font-medium tracking-[-0.025em]", s && s.vsTrade < 0 ? "text-loss" : "text-fg")}>
            {s ? percent(s.vsTrade, 3, true) : <Skeleton className="h-8 w-24" />}
          </div>
        </div>
        <div title="A tougher credit for the twin. Beating this is a win, and anything between the two is a no call">
          <div className="text-[14px] font-medium text-fg-2">Against its stricter credit</div>
          <div className={cx("num mt-1.5 text-[28px] font-medium tracking-[-0.025em]", s && s.vsCons > 0 ? "text-win" : "text-fg")}>
            {s ? percent(s.vsCons, 3, true) : <Skeleton className="h-8 w-24" />}
          </div>
        </div>
        <div>
          <div className="text-[14px] font-medium text-fg-2">If it closed at this price</div>
          <div className="mt-1.5">
            {s ? <Tag tone={s.call === "win" ? "win" : s.call === "loss" ? "loss" : "neutral"}>{lapse && s.call === "win" ? "No gain, lapse" : CALL_TEXT[s.call]}</Tag> : <Skeleton className="h-6 w-16" />}
          </div>
          <div className="mt-1 text-[12.5px] text-fg-3">The close uses the average price over the mark window.</div>
        </div>
      </div>

      <div className="mt-6">
        {points.length >= 2 ? (
          <RaceChart points={points} start={d.race.start} end={d.race.end} markStart={d.race.markStart} base={base} now={now} lapse={lapse} />
        ) : (
          <div className="flex h-[260px] items-center justify-center rounded-2xl bg-sunken text-[14px] text-fg-2" data-testid="race-chart-pending">
            {history.isFetching || (!startBlock && !events) ? "Reading the race so far" : "Collecting samples as blocks arrive"}
          </div>
        )}
        <div className="mt-3 flex flex-wrap gap-x-5 gap-y-1 text-[13px] text-fg-2">
          <span className="inline-flex items-center gap-2">
            <span className="inline-block h-[3px] w-5 rounded-full bg-accent-ink" /> {lapse ? "Range it kept" : "Real position"}, with its fees
          </span>
          <span className="inline-flex items-center gap-2">
            <span className="inline-block h-0 w-5 border-t-[1.5px] border-dashed border-twin" /> Twin with its fair-share credit
          </span>
          <span className="inline-flex items-center gap-2">
            <span className="inline-block h-2.5 w-5 bg-twin/30" /> Up to its stricter credit: a win must clear the top
          </span>
        </div>
        <p className="mt-2 text-[12.5px] text-fg-3">
          Value at each block's pool price, 100 = the holding at the move.
          {history.data && !history.data.historical ? " This RPC keeps no history, so the line starts when you opened the page." : ""}
        </p>
      </div>

      <div className="mt-7 border-t border-line pt-6">
        <RangeBar
          real={seatRanges(d.seat)}
          twin={twinRanges(d.race)}
          tick={d.tick}
          realLabel={lapse ? "Range it kept" : "Real position"}
          twinLabel={lapse ? "Twin, the range it committed to" : "Twin, the range it left"}
        />
      </div>
      {action ? <div className="mt-5">{action}</div> : null}
    </Panel>
  );
}
