import { useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { isAddress, type Address as Addr } from "viem";
import { RacePanel } from "../components/RacePanel";
import { Scorecards } from "../components/Scorecards";
import { Address, Button, Empty, ErrorState, PageTitle, Panel, Skeleton, Stat, Tag } from "../components/ui";
import { cx } from "../lib/cx";
import { useCards, useClient, useEvents } from "../hooks/data";
import { useApp } from "../lib/context";
import { percent, sameAddress, shortAddress } from "../lib/format";
import { readOutside, slot0Of } from "../lib/reads";
import { href, navigate } from "../lib/router";
import { record } from "../lib/record";

export function OutsidePage({ owner }: { owner?: string }) {
  const { dep } = useApp();
  const client = useClient();
  const events = useEvents();
  const [lookup, setLookup] = useState("");
  const selected = (owner && isAddress(owner) ? owner : dep.outside[0]?.owner) as Addr | undefined;
  const known = dep.outside.find((o) => sameAddress(o.owner, selected));

  const info = useQuery({
    queryKey: ["outside", dep.chain_id, selected],
    queryFn: () => readOutside(client, dep, selected!),
    enabled: !!selected,
    refetchInterval: 6_000,
  });
  const cards = useCards(selected, info.data?.cardCount);
  const r = record(cards.data);
  const pool = dep.pools.find((p) => info.data?.poolId && p.pool_id.toLowerCase() === info.data.poolId.toLowerCase());

  function go() {
    if (isAddress(lookup.trim())) navigate(href({ page: "outside", owner: lookup.trim() }));
  }

  return (
    <div data-testid="outside-page">
      <PageTitle title="Outside LPs" eyebrow="Scored, never paid">
        Any LP holding Uniswap v4 position NFTs in a Referee pool can enrol them to be scored. Each time it replaces its NFTs, the hook races
        the new ones against the ones it left, on the same swaps as the vault, and writes a scorecard. Nothing is ever paid or clawed back on them.
      </PageTitle>

      <div className="mt-10 flex flex-wrap items-center gap-3">
        {dep.outside.map((o) => (
          <a
            key={o.owner}
            href={href({ page: "outside", owner: o.owner })}
            className={cx(
              "rounded-[20px] px-5 py-3 text-left transition-colors",
              sameAddress(o.owner, selected) ? "bg-accent-soft ring-1 ring-accent/40" : "bg-surface shadow-card hover:bg-sunken",
            )}
          >
            <div className="text-[14.5px] font-semibold text-fg">{o.display}</div>
            <div className="mt-0.5 font-mono text-[13px] text-fg-2">{shortAddress(o.owner)}</div>
          </a>
        ))}
        <form
          className="flex min-w-[280px] flex-1 items-center gap-2 sm:max-w-[520px]"
          onSubmit={(e) => {
            e.preventDefault();
            go();
          }}
        >
          <input
            data-testid="outside-lookup"
            value={lookup}
            onChange={(e) => setLookup(e.target.value)}
            placeholder="Look up an owner address, 0x…"
            className="h-12 w-full rounded-full bg-surface px-5 font-mono text-[14px] text-fg shadow-card outline-none ring-1 ring-transparent placeholder:font-sans placeholder:text-fg-3 focus:ring-accent"
          />
          <Button type="submit" variant="secondary" className="h-12" disabled={!isAddress(lookup.trim())}>
            Look up
          </Button>
        </form>
      </div>

      {!selected ? (
        <div className="mt-8">
          <Empty title="No outside owner in this deployment">Enter an owner address above.</Empty>
        </div>
      ) : info.isError && !info.data ? (
        <div className="mt-8">
          <ErrorState title="Could not read this owner" error={info.error} onRetry={() => info.refetch()} />
        </div>
      ) : !info.data ? (
        <Skeleton className="mt-8 h-64 w-full" />
      ) : (
        <div className="mt-8 space-y-6">
          <Panel>
            <div className="flex flex-wrap items-start justify-between gap-4">
              <div>
                <div className="text-[22px] font-semibold tracking-[-0.015em] text-fg">{known?.display ?? "Outside owner"}</div>
                <div className="mt-1 flex flex-wrap items-center gap-x-4 gap-y-1 text-[14px] text-fg-2">
                  <span>
                    Owner <Address value={info.data.owner} />
                  </span>
                  {pool ? (
                    <span>
                      In the pool of <a className="font-semibold text-fg hover:text-accent-ink" href={href({ page: "vault", address: pool.vault })}>{pool.display}</a>
                    </span>
                  ) : null}
                  {info.data.nfts.length ? <span>NFTs {info.data.nfts.map((n) => `#${n.toString()}`).join(", ")}</span> : null}
                </div>
              </div>
              <Tag tone="neutral" testId="unpaid-tag">
                Scored, unpaid
              </Tag>
            </div>
            <div className="mt-6 grid grid-cols-2 gap-6 lg:grid-cols-4">
              <Stat label="Races scored" value={String(info.data.cardCount)} />
              <Stat
                label="Record"
                value={
                  <span>
                    <span className="text-win">{r.wins}</span>
                    <span className="text-fg-3"> / </span>
                    <span className="text-loss">{r.losses}</span>
                    <span className="text-fg-3"> / </span>
                    {r.noCalls}
                  </span>
                }
                sub="wins, losses, no calls"
              />
              <Stat label="Running record" value={percent(info.data.series.cum, 3, true)} sub="of its holding, summed over races" />
              <Stat label="Seat" value={info.data.seat !== null ? `Seat ${info.data.seat}` : "Not seated"} sub={info.data.seatView?.viaPositionManager ? "read through PositionManager NFTs" : undefined} />
            </div>
            <p className="mt-6 max-w-[820px] text-[13.5px] leading-[20px] text-fg-3">
              An outside owner chooses when it moves and may also own the other liquidity, so its record is evidence only where the other
              liquidity and the flow are independent of it. Referee does not rank outside owners.
            </p>
          </Panel>

          {info.data.poolId && info.data.seat !== null ? (
            <RacePanel
              poolId={info.data.poolId}
              slot0={pool?.slot0 ?? slot0Of(info.data.poolId)}
              seat={info.data.seat}
              owner={info.data.owner}
              events={events.data?.events}
              idleNote="A race opens when the owner replaces its NFTs and anyone's sync sees the change."
            />
          ) : (
            <Empty title="This owner is not seated in a Referee pool">An owner subscribes its NFTs to the PositionAdapter and enrols them to be scored.</Empty>
          )}
          <Scorecards cards={cards.data} owner={info.data.owner} events={events.data?.events} loading={cards.isLoading} unpaid />
        </div>
      )}
    </div>
  );
}
