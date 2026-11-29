import { useMemo } from "react";
import { useAllCards } from "../hooks/cards";
import { useChainClock, useNow, useTokens, useVaults } from "../hooks/data";
import { useApp } from "../lib/context";
import { cx } from "../lib/cx";
import { compact, duration, feeLabel, integer, percent, shortAddress, tokenAmount } from "../lib/format";
import { ratio } from "../lib/math";
import type { VaultSummary } from "../lib/reads";
import { record, type Record } from "../lib/record";
import { href, navigate } from "../lib/router";
import { statusDetail } from "../lib/status";
import { Empty, ErrorState, Meter, PageTitle, Skeleton, Tag, type Tone } from "../components/ui";

const FIRE = 0.03;

function statusTone(v: VaultSummary): Tone {
  if (v.status === "Fired") return "loss";
  if (v.status === "Racing") return "accent";
  return "neutral";
}

function shortHorizon(seconds: number): string {
  if (seconds >= 86400) return `${Math.round(seconds / 86400)}d`;
  if (seconds >= 3600) return `${Math.round(seconds / 3600)}h`;
  return `${Math.round(seconds / 60)}m`;
}

function HorizonBadge({ v }: { v: VaultSummary }) {
  return (
    <div
      className={cx(
        "num flex h-11 w-11 shrink-0 items-center justify-center rounded-full text-[13.5px] font-semibold",
        v.fired ? "bg-loss-soft text-loss" : "bg-accent-soft text-accent-ink",
      )}
      title={`${duration(v.pool.horizon)} races`}
    >
      {shortHorizon(v.pool.horizon)}
    </div>
  );
}

function RecordCell({ r }: { r: Record | undefined }) {
  if (!r) return <Skeleton className="h-5 w-24" />;
  return (
    <div className="num whitespace-nowrap text-[15px] font-medium">
      <span className="text-win">{r.wins}</span>
      <span className="text-fg-3"> / </span>
      <span className="text-loss">{r.losses}</span>
      <span className="text-fg-3"> / </span>
      <span className="text-fg">{r.noCalls}</span>
      {r.blockedWins ? <div className="whitespace-nowrap text-[13px] font-normal text-fg-3">{r.blockedWins} {r.blockedWins === 1 ? "win" : "wins"} not counted</div> : null}
    </div>
  );
}

function DrawdownCell({ v }: { v: VaultSummary }) {
  const tone: Tone = v.fired ? "loss" : v.drawdown >= FIRE * 0.66 ? "warn" : "accent";
  return (
    <div className="w-[124px]">
      <div className="num mb-2 flex justify-between text-[14.5px]">
        <span className={cx("font-medium", v.fired ? "text-loss" : "text-fg")}>{percent(v.drawdown, 2)}</span>
        <span className="text-fg-3">of 3%</span>
      </div>
      <Meter value={Math.min(v.drawdown, FIRE)} max={FIRE} tone={tone} label="Drawdown against the 3% fire line" />
    </div>
  );
}

function CapacityCell({ v }: { v: VaultSummary }) {
  const used = ratio(v.totalSupply, v.capacity);
  return (
    <div className="w-[112px]">
      <div className="num mb-2 flex justify-between text-[14.5px]">
        <span className="font-medium text-fg">{percent(Math.min(used, 9.99), 0)}</span>
        <span className={used >= 1 ? "text-fg-2" : "text-fg-3"}>{used >= 1 ? "full" : "used"}</span>
      </div>
      <Meter value={Math.min(used, 1)} max={1} tone="accent" label="Capacity used" />
    </div>
  );
}

export function VaultsPage() {
  const { dep } = useApp();
  const vaults = useVaults();
  const tokens = useTokens();
  const cards = useAllCards(vaults.data);
  const now = useNow();
  const clock = useChainClock();
  const symbol1 = tokens.data?.symbol1 ?? "token1";

  const totals = useMemo(() => {
    if (!vaults.data) return undefined;
    let value = 0n;
    for (const v of vaults.data) value += v.value;
    let races = 0;
    for (const c of cards.values()) races += c.length;
    const racing = vaults.data.filter((v) => v.status === "Racing").length;
    const fired = vaults.data.filter((v) => v.status === "Fired").length;
    return { value, races, racing, fired };
  }, [vaults.data, cards]);

  return (
    <div>
      <div className="flex flex-wrap items-end justify-between gap-8">
        <PageTitle title="Vaults">
          Each curator is scored on chain, one move at a time, against the range it left. It is paid only for moves that beat that range, and fired
          once its record falls 3% below its best. Open a vault to watch its race, or deposit into the Open vault.
          <p className="mt-2 text-[14.5px] leading-[22px] text-fg-3">
            {dep.warp
              ? "Local chain: swap flow is a bot replaying real ETH/USDC swaps, with chain time warped."
              : "Swap flow on this testnet is a bot replaying real ETH/USDC swaps. Chain time is real; nothing is warped."}
          </p>
        </PageTitle>
        <div className="grid grid-cols-2 gap-x-6 gap-y-5 sm:grid-cols-3 sm:gap-12" data-testid="totals">
          <div className="col-span-2 sm:col-span-1">
            <div className="text-[14px] font-medium text-fg-2">Total assets</div>
            <div className="num mt-1.5 text-[30px] font-medium tracking-[-0.025em] text-fg">
              {totals ? compact(Number(totals.value) / 1e18) : <Skeleton className="h-9 w-24" />}
              {totals ? <span className="ml-1.5 text-[20px] font-normal text-fg-3">{symbol1}</span> : null}
            </div>
          </div>
          <div>
            <div className="text-[14px] font-medium text-fg-2">Races scored</div>
            <div className="num mt-1.5 text-[30px] font-medium tracking-[-0.025em] text-fg">{totals ? integer(totals.races) : <Skeleton className="h-9 w-12" />}</div>
          </div>
          <div>
            <div className="text-[14px] font-medium text-fg-2">Racing now</div>
            <div className="num mt-1.5 text-[30px] font-medium tracking-[-0.025em] text-fg">
              {totals ? (
                <>
                  {totals.racing}
                  <span className="text-[20px] font-normal text-fg-3"> of {vaults.data!.length}</span>
                </>
              ) : (
                <Skeleton className="h-9 w-16" />
              )}
            </div>
          </div>
        </div>
      </div>

      <div className="mt-12">
        {vaults.isError && !vaults.data ? (
          <div className="mb-6">
            <ErrorState title="Could not read the vaults" error={vaults.error} onRetry={() => vaults.refetch()} />
          </div>
        ) : null}
        {vaults.data && vaults.data.length === 0 ? <Empty title="No vaults in this deployment yet">A vault appears here as soon as the factory launches one.</Empty> : null}

        <div className="hidden overflow-hidden rounded-[24px] bg-surface shadow-card md:block">
          <table className="w-full border-collapse text-left" data-testid="vaults-table">
            <thead>
              <tr className="whitespace-nowrap border-b border-line text-[13.5px] text-fg-2">
                <th className="py-4 pl-6 pr-3 font-medium">Vault</th>
                <th className="px-3 py-4 font-medium" title="The manager that moves this vault's liquidity between price ranges">Curator</th>
                <th className="px-3 py-4 text-right font-medium">Assets</th>
                <th className="px-3 py-4 font-medium" title="How much of the deposit cap is in use. The cap grows only as the curator earns and keeps pay">Capacity</th>
                <th className="px-3 py-4 font-medium" title="Races won, lost and no call against the twin, the range the curator left">
                  Record <span className="font-normal text-fg-3">W / L / NC</span>
                </th>
                <th className="px-3 py-4 font-medium" title="How far the curator's record sits below its best. At 3% it is fired">Drawdown</th>
                <th className="py-4 pl-3 pr-6 font-medium">Status</th>
              </tr>
            </thead>
            <tbody>
              {vaults.data
                ? vaults.data.map((v) => {
                    const r = cards.has(v.pool.vault.toLowerCase()) ? record(cards.get(v.pool.vault.toLowerCase())) : undefined;
                    const to = href({ page: "vault", address: v.pool.vault });
                    return (
                      <tr
                        key={v.pool.vault}
                        data-testid={`vault-row-${v.pool.label}`}
                        className="group cursor-pointer border-b border-line transition-colors last:border-b-0 hover:bg-sunken"
                        onClick={() => {
                          navigate(to);
                          window.scrollTo({ top: 0 });
                        }}
                      >
                        <td className="py-4 pl-6 pr-3">
                          <div className="flex items-center gap-3.5">
                            <HorizonBadge v={v} />
                            <div className="min-w-0">
                              <a href={to} className="whitespace-nowrap text-[15.5px] font-semibold text-fg group-hover:text-accent-ink" onClick={(e) => e.stopPropagation()}>
                                {v.pool.display}
                              </a>
                              <div className="mt-0.5 whitespace-nowrap text-[13.5px] text-fg-2">
                                {feeLabel(v.pool.fee)} pool fee, {duration(v.pool.mark_window)} mark window
                              </div>
                            </div>
                          </div>
                        </td>
                        <td className="whitespace-nowrap px-3 py-4 font-mono text-[13.5px] text-fg-2">{shortAddress(v.curator)}</td>
                        <td className="num whitespace-nowrap px-3 py-4 text-right text-[15px] font-medium text-fg">
                          {tokenAmount(v.value)} <span className="font-normal text-fg-3">{symbol1}</span>
                        </td>
                        <td className="px-3 py-4">
                          <CapacityCell v={v} />
                        </td>
                        <td className="px-3 py-4">
                          <RecordCell r={r} />
                        </td>
                        <td className="px-3 py-4">
                          <DrawdownCell v={v} />
                        </td>
                        <td className="min-w-[190px] py-4 pl-3 pr-6">
                          <Tag tone={statusTone(v)} testId={`status-${v.pool.label}`}>
                            {v.status}
                          </Tag>
                          <div className="mt-1.5 text-[13px] text-fg-2">{statusDetail(v, now, clock.data?.number)}</div>
                        </td>
                      </tr>
                    );
                  })
                : Array.from({ length: Math.max(dep.pools.length, 3) }, (_, i) => (
                    <tr key={i} className="border-b border-line last:border-b-0">
                      {Array.from({ length: 7 }, (__, j) => (
                        <td key={j} className={cx("py-6", j === 0 ? "pl-6 pr-3" : j === 6 ? "pl-3 pr-6" : "px-3")}>
                          <Skeleton className={cx("h-5", j === 0 ? "w-56" : "w-20")} />
                        </td>
                      ))}
                    </tr>
                  ))}
            </tbody>
          </table>
        </div>

        <div className="grid gap-3 md:hidden" data-testid="vaults-cards">
          {(vaults.data ?? []).map((v) => {
            const r = cards.has(v.pool.vault.toLowerCase()) ? record(cards.get(v.pool.vault.toLowerCase())) : undefined;
            return (
              <a key={v.pool.vault} href={href({ page: "vault", address: v.pool.vault })} className="block rounded-[24px] bg-surface p-5 shadow-card">
                <div className="flex items-start justify-between gap-3">
                  <div className="flex min-w-0 items-center gap-3">
                    <HorizonBadge v={v} />
                    <div className="min-w-0">
                      <div className="text-[16px] font-semibold text-fg">{v.pool.display}</div>
                      <div className="mt-0.5 text-[13.5px] text-fg-2">
                        {feeLabel(v.pool.fee)} pool fee, {duration(v.pool.mark_window)} mark window
                      </div>
                    </div>
                  </div>
                  <Tag tone={statusTone(v)}>{v.status}</Tag>
                </div>
                <div className="mt-5 grid grid-cols-2 gap-4">
                  <div>
                    <div className="text-[13px] text-fg-2">Assets</div>
                    <div className="num text-[15px] font-medium text-fg">
                      {tokenAmount(v.value)} <span className="font-normal text-fg-3">{symbol1}</span>
                    </div>
                  </div>
                  <div>
                    <div className="text-[13px] text-fg-2">Record W / L / NC</div>
                    <RecordCell r={r} />
                  </div>
                  <div>
                    <div className="mb-1 text-[13px] text-fg-2">Capacity</div>
                    <CapacityCell v={v} />
                  </div>
                  <div>
                    <div className="mb-1 text-[13px] text-fg-2">Drawdown</div>
                    <DrawdownCell v={v} />
                  </div>
                </div>
                <div className="mt-4 text-[13px] text-fg-2">{statusDetail(v, now, clock.data?.number)}</div>
              </a>
            );
          })}
          {!vaults.data && !vaults.isError ? [0, 1, 2].map((i) => <Skeleton key={i} className="h-44 w-full rounded-[24px]" />) : null}
        </div>
      </div>
    </div>
  );
}
