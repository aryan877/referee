import { useMemo } from "react";
import { NetworkIcon } from "../brand/Network";
import { buttonClass } from "../components/button";
import { Skeleton } from "../components/ui";
import { useChainClock, useEvents, useNow, useVaults } from "../hooks/data";
import { useApp } from "../lib/context";
import { cx } from "../lib/cx";
import { verdictFeed, type FeedItem } from "../lib/feed";
import type { VerdictKind } from "../lib/flags";
import { ago, integer, percent } from "../lib/format";
import { href } from "../lib/router";
import { statusDetail } from "../lib/status";

const PILL: Record<VerdictKind, [string, string]> = {
  win: ["Win", "bg-win-soft text-win"],
  "win-blocked": ["Win", "bg-win-soft text-win"],
  loss: ["Loss", "bg-loss-soft text-loss"],
  nocall: ["No call", "bg-nocall-soft text-nocall"],
  lapse: ["Lapse", "bg-raised text-fg-2"],
};

function payText(f: FeedItem): { text: string; tone: string } | undefined {
  if (f.paid > 0) return { text: `Paid ${percent(f.paid, 2)}`, tone: "text-win" };
  if (f.clawed > 0) return { text: `${percent(f.clawed, 2)} clawed back`, tone: "text-loss" };
  if (f.unpaid) return { text: "Never paid", tone: "text-fg-3" };
  if (f.kind === "win-blocked") return { text: "Not counted", tone: "text-fg-3" };
  return undefined;
}

export function HeroCard({ rows = 3 }: { rows?: number }) {
  const { dep } = useApp();
  const vaults = useVaults();
  const events = useEvents();
  const clock = useChainClock();
  const now = useNow();

  const feed = useMemo(() => verdictFeed(events.data?.events, dep), [events.data, dep]);
  const racing = vaults.data?.find((v) => v.status === "Racing");
  const open = dep.pools.find((p) => p.label === "open");
  const block = clock.data?.number;
  const progress = racing && now !== undefined ? Math.min(1, Math.max(0, (now - racing.race.start) / Math.max(1, racing.race.end - racing.race.start))) : 0;
  const when = (f: FeedItem) =>
    f.timestamp !== undefined && now !== undefined ? ago(now - f.timestamp) : `Block ${integer(f.block)}`;

  return (
    <div className="w-full rounded-[32px] bg-bg p-2 shadow-float" data-testid="hero-card">
      <div className="flex items-center justify-between px-4 pb-3.5 pt-3.5">
        <span className="inline-flex items-center gap-2 text-[14px] font-semibold text-fg">
          <NetworkIcon size={18} /> {dep.network}
        </span>
        <span className="num text-[12.5px] text-fg-3">{block ? `Block ${integer(block)}` : ""}</span>
      </div>

      <a
        href={racing ? href({ page: "vault", address: racing.pool.vault }) : "/app"}
        className="mx-2 block rounded-[22px] bg-raised/70 px-4 py-3.5 transition-colors hover:bg-raised"
        data-testid="hero-racing"
      >
        <div className="flex items-center justify-between gap-3">
          <span className="text-[12.5px] font-semibold text-accent-ink">{racing ? "Racing now" : "Between races"}</span>
          <span className="num truncate text-[12.5px] text-fg-2">{racing ? statusDetail(racing, now, block) : vaults.data ? "Waiting for a move" : ""}</span>
        </div>
        <div className="mt-1 truncate text-[15px] font-semibold text-fg">
          {racing ? racing.pool.display : vaults.data ? "A race opens when a manager moves" : <Skeleton className="h-5 w-48" />}
        </div>
        <div className="mt-3 h-1 overflow-hidden rounded-full bg-line-strong/40">
          <div className="h-full rounded-full bg-accent transition-[width] duration-1000" style={{ width: `${progress * 100}%` }} />
        </div>
      </a>

      <div className="px-4 pb-1 pt-5 text-[13.5px] font-semibold text-fg">Latest verdicts</div>
      <ul className="px-2" data-testid="hero-feed">
        {(feed.length ? feed.slice(0, rows) : Array.from({ length: rows }, () => undefined)).map((f, i) => {
          if (!f) {
            return (
              <li key={i} className="flex h-[58px] items-center justify-between px-2">
                <Skeleton className="h-4 w-32" />
                <Skeleton className="h-6 w-16 rounded-full" />
              </li>
            );
          }
          const [label, tone] = PILL[f.kind];
          const pay = payText(f);
          return (
            <li key={f.key} className="flex h-[58px] items-center justify-between gap-3 rounded-2xl px-2">
              <div className="min-w-0">
                <div className="truncate text-[14.5px] font-semibold text-fg">{f.name}</div>
                <div className="truncate text-[12.5px] text-fg-3">
                  {f.detail ? `${f.detail}, ` : ""}
                  {when(f)}
                </div>
              </div>
              <div className="flex shrink-0 flex-col items-end gap-0.5">
                <span className={cx("inline-flex h-6 items-center rounded-full px-2.5 text-[12px] font-semibold", tone)}>{label}</span>
                {pay ? <span className={cx("num text-[12px] font-medium", pay.tone)}>{pay.text}</span> : null}
              </div>
            </li>
          );
        })}
      </ul>

      <div className="grid grid-cols-2 gap-2 p-2 pt-3">
        <a href={open ? href({ page: "vault", address: open.vault }) : "/app"} className={buttonClass("primary", "sm", "h-11 text-[14.5px]")}>
          Deposit
        </a>
        <a href="/app" className={buttonClass("secondary", "sm", "h-11 text-[14.5px]")}>
          All vaults
        </a>
      </div>
    </div>
  );
}
