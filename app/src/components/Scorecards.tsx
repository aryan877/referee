import { useState } from "react";
import type { Address } from "viem";
import { dateTime, duration, percent } from "../lib/format";
import { F, reasons, verdictKind, verdictLine } from "../lib/flags";
import type { ChainEvent } from "../lib/logs";
import { payByCard } from "../lib/pay";
import type { Card } from "../lib/reads";
import { Button, Empty, ExplorerLink, Panel, SectionTitle, Skeleton, VerdictTag } from "./ui";
import { cx } from "../lib/cx";

const PAGE = 8;

export function Scorecards({
  cards,
  owner,
  events,
  loading,
  unpaid = false,
}: {
  cards: Card[] | undefined;
  owner: Address;
  events: ChainEvent[] | undefined;
  loading: boolean;
  unpaid?: boolean;
}) {
  const [shown, setShown] = useState(PAGE);
  const pay = payByCard(events, owner);
  const list = [...(cards ?? [])].reverse();
  return (
    <Panel padded={false}>
      <div className="px-6 pt-6">
        <SectionTitle
          title="Scorecards"
          sub={unpaid ? "Every closed race of this owner, newest first. Scored like a vault, never paid." : "Every closed race, newest first, as the hook wrote it on chain."}
          aside={cards ? <span className="num text-[14px] text-fg-2">{cards.length} races</span> : null}
        />
      </div>
      {loading && !cards ? (
        <div className="space-y-3 px-6 pb-6">
          {[0, 1, 2].map((i) => (
            <Skeleton key={i} className="h-16 w-full" />
          ))}
        </div>
      ) : list.length === 0 ? (
        <div className="px-6 pb-6">
          <Empty title="No race has closed yet">The first scorecard appears once a race reaches its end and anyone closes it.</Empty>
        </div>
      ) : (
        <ol data-testid="scorecards">
          {list.slice(0, shown).map((c) => {
            const kind = verdictKind(c.verdict, c.flags);
            const p = pay.get(c.index);
            const why = reasons(c.flags & ~F.UNPAID);
            return (
              <li key={c.index} data-testid="scorecard" data-verdict={kind} className="grid gap-4 border-t border-line px-6 py-4 sm:grid-cols-[150px_1fr_auto]">
                <div>
                  <div className="num text-[13px] text-fg-3">Race {c.index + 1}</div>
                  <div className="mt-1">
                    <VerdictTag kind={kind} />
                  </div>
                </div>
                <div className="min-w-0">
                  <div className="text-[14.5px] text-fg">{verdictLine(c.verdict, c.flags)}</div>
                  <div className="num mt-1 text-[13.5px] text-fg-2">
                    Against the twin <span className={cx(c.trade < 0 ? "text-loss" : "text-fg")}>{percent(c.trade, 3, true)}</span>
                    <span className="text-fg-3"> · </span>
                    stricter credit <span className={cx(c.cons > 0 ? "text-win" : "text-fg")}>{percent(c.cons, 3, true)}</span>
                    <span className="text-fg-3"> · </span>
                    {dateTime(c.start)}, {duration(c.horizon)} race
                  </div>
                  {why.length ? (
                    <ul className="mt-2 space-y-1 text-[13.5px] leading-[20px] text-fg-2">
                      {why.map((w) => (
                        <li key={w}>{w}</li>
                      ))}
                    </ul>
                  ) : null}
                </div>
                <div className="num text-[14px] sm:text-right">
                  {unpaid ? (
                    <div className="text-fg-3">Unpaid</div>
                  ) : p && (p.paid > 0 || p.clawed > 0) ? (
                    <>
                      {p.paid > 0 ? <div className="text-win" data-testid="card-paid">Paid {percent(p.paid, 4)}</div> : null}
                      {p.clawed > 0 ? <div className="text-loss" data-testid="card-clawed">Clawed back {percent(p.clawed, 4)}</div> : null}
                      <div className="text-[12.5px] text-fg-3">of the vault</div>
                    </>
                  ) : (
                    <div className="text-fg-3">No pay moved</div>
                  )}
                  {p?.closeTx ? (
                    <div className="mt-1 text-[12.5px]">
                      <ExplorerLink kind="tx" value={p.closeTx}>Close tx</ExplorerLink>
                    </div>
                  ) : null}
                </div>
              </li>
            );
          })}
        </ol>
      )}
      {list.length > shown ? (
        <div className="border-t border-line px-6 py-4">
          <Button variant="secondary" size="sm" onClick={() => setShown((n) => n + PAGE)}>
            Show {Math.min(PAGE, list.length - shown)} older races
          </Button>
        </div>
      ) : null}
    </Panel>
  );
}
