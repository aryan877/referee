import { useMemo } from "react";
import { Skeleton } from "../components/ui";
import { useChainClock, useEvents, useVaults } from "../hooks/data";
import { useApp } from "../lib/context";
import { cx } from "../lib/cx";
import { integer, shortAddress } from "../lib/format";
import { href } from "../lib/router";
import { OUTCOMES, SEPOLIA_EXPLORER, type Outcome } from "./data";

export function LiveStats({ compact }: { compact?: boolean }) {
  const { dep, explorer } = useApp();
  const vaults = useVaults();
  const events = useEvents();
  const clock = useChainClock();

  const stats = useMemo(() => {
    const ev = events.data?.events;
    const count = (name: string) => (ev ? ev.filter((e) => e.name === name).length : undefined);
    return [
      { key: "races", label: "Races scored", value: count("RaceClosed") },
      { key: "paid", label: "Wins paid", value: count("PayAccrued") },
      { key: "clawed", label: compact ? "Clawed back" : "Losses clawed back", value: count("PayClawedBack") },
      { key: "fired", label: "Curators fired", value: vaults.data ? vaults.data.filter((v) => v.fired).length : undefined },
      { key: "vaults", label: "Vaults live", value: vaults.data?.length },
    ];
  }, [events.data, vaults.data, compact]);

  const failed = (events.isError && !events.data) || (vaults.isError && !vaults.data);

  return (
    <div data-testid="live-stats">
      <div className={cx("grid", compact ? "grid-cols-3 gap-x-4 gap-y-6 sm:grid-cols-5" : "grid-cols-2 gap-x-6 gap-y-8 sm:grid-cols-3 lg:grid-cols-5")}>
        {stats.map((s) => (
          <div key={s.key} data-testid={`live-${s.key}`}>
            <div className={cx("num display text-fg", compact ? "h-[38px] text-[34px] leading-[38px]" : "h-[52px] text-[44px] leading-[52px] sm:text-[52px]")}>
              {s.value !== undefined ? integer(s.value) : failed ? "–" : <Skeleton className={compact ? "mt-1 h-8 w-12" : "mt-1 h-11 w-20"} />}
            </div>
            <div className={cx("font-medium text-fg-2", compact ? "mt-1.5 text-[13.5px] leading-[18px]" : "mt-2 text-[15px]")}>{s.label}</div>
          </div>
        ))}
      </div>
      <p className={cx("text-fg-3", compact ? "mt-6 text-[13px] leading-[20px]" : "mt-8 text-[14px]")} data-testid="live-source">
        {failed ? (
          <>The public RPC did not answer. The numbers load again on their own.</>
        ) : (
          <>
            Read from {dep.network} by your browser
            {clock.data ? (
              <>
                , at block{" "}
                {explorer ? (
                  <a className="num text-fg-2 underline-offset-[3px] hover:underline" href={`${explorer}/block/${clock.data.number}`} target="_blank" rel="noreferrer noopener">
                    {integer(clock.data.number)}
                  </a>
                ) : (
                  <span className="num text-fg-2">{integer(clock.data.number)}</span>
                )}
              </>
            ) : null}
            . Hook{" "}
            {explorer ? (
              <a className="font-mono text-fg-2 underline-offset-[3px] hover:underline" href={`${explorer}/address/${dep.addresses.hook}`} target="_blank" rel="noreferrer noopener">
                {shortAddress(dep.addresses.hook)}
              </a>
            ) : (
              <span className="font-mono text-fg-2">{shortAddress(dep.addresses.hook)}</span>
            )}
            .
          </>
        )}
      </p>
    </div>
  );
}

const TONE: Record<Outcome["verdict"], string> = {
  win: "bg-win-soft text-win",
  loss: "bg-loss-soft text-loss",
  nocall: "bg-nocall-soft text-nocall",
  lapse: "bg-raised text-fg-2",
  fired: "bg-loss-soft text-loss",
  redraw: "bg-accent-soft text-accent-ink",
  unpaid: "bg-raised text-fg-2",
};

const VERDICT_TEXT: Record<Outcome["verdict"], string> = {
  win: "Win",
  loss: "Loss",
  nocall: "No call",
  lapse: "Lapse",
  fired: "Fired",
  redraw: "Re-drawn",
  unpaid: "Unpaid",
};

export function Outcomes() {
  const { dep } = useApp();
  const live = dep.chain_id === 1301;
  return (
    <div className="overflow-hidden rounded-[28px] bg-surface shadow-card" data-testid="outcomes">
      {OUTCOMES.map((o) => {
        const pool = live ? dep.pools.find((p) => p.label === o.vault) : undefined;
        const vaultHref = live ? (pool ? href({ page: "vault", address: pool.vault }) : o.vault === "book" ? href({ page: "outside" }) : undefined) : undefined;
        return (
          <div key={o.title} className="grid gap-4 border-b border-line px-6 py-5 last:border-0 sm:px-7 lg:grid-cols-[280px_1fr_auto] lg:items-center lg:gap-8">
            <div className="flex items-center gap-3">
              <span className={cx("inline-flex h-7 w-[84px] shrink-0 items-center justify-center rounded-full text-[13px] font-semibold", TONE[o.verdict])}>{VERDICT_TEXT[o.verdict]}</span>
              <div className="min-w-0">
                <div className="text-[15.5px] font-semibold text-fg">{o.title}</div>
                <div className="text-[13px] text-fg-3">
                  {vaultHref ? (
                    <a href={vaultHref} className="font-mono hover:text-accent-ink">
                      {o.vault}
                    </a>
                  ) : (
                    <span className="font-mono">{o.vault}</span>
                  )}{" "}
                  vault
                </div>
              </div>
            </div>
            <p className="text-[14.5px] leading-[22px] text-fg-2">{o.line}</p>
            <div className="flex flex-wrap gap-2 lg:justify-end">
              {o.txs.map((t) => (
                <a
                  key={t.hash}
                  href={`${SEPOLIA_EXPLORER}/tx/${t.hash}`}
                  target="_blank"
                  rel="noreferrer noopener"
                  title={t.hash}
                  className="inline-flex h-9 items-center gap-2 whitespace-nowrap rounded-full bg-raised px-3.5 text-[13px] font-semibold text-fg transition-colors hover:bg-line-strong"
                >
                  {t.label}
                  <span className="font-mono font-normal text-fg-3">{t.hash.slice(0, 6)}</span>
                </a>
              ))}
            </div>
          </div>
        );
      })}
    </div>
  );
}
