import { useMemo } from "react";
import { useAllCards } from "../hooks/cards";
import { useChainClock, useNow, useTokens, useVaults } from "../hooks/data";
import { useApp } from "../lib/context";
import { compact, duration, feeLabel, integer, percent, shortAddress, tokenAmount } from "../lib/format";
import { ratio } from "../lib/math";
import type { VaultSummary } from "../lib/reads";
import { record, type Record } from "../lib/record";
import { statusDetail } from "../lib/status";
import { Empty, ErrorState, Meter, Skeleton, Tag, type Tone } from "../components/ui";
import { cx } from "../lib/cx";

const FIRE = 0.03;

function statusTone(v: VaultSummary): Tone {
  if (v.status === "Fired") return "loss";
  if (v.status === "Racing") return "accent";
  return "neutral";
}

function RecordCell({ r }: { r: Record | undefined }) {
  if (!r) return <Skeleton className="h-5 w-24" />;
  return (
    <div className="num whitespace-nowrap text-[15px]">
      <span className="text-win">{r.wins}</span>
      <span className="text-fg-3"> / </span>
      <span className="text-loss">{r.losses}</span>
      <span className="text-fg-3"> / </span>
      <span className="text-fg">{r.noCalls}</span>
      {r.blockedWins ? <div className="whitespace-nowrap text-[13px] text-fg-3">{r.blockedWins} {r.blockedWins === 1 ? "win" : "wins"} not counted</div> : null}
    </div>
  );
}

function DrawdownCell({ v }: { v: VaultSummary }) {
  const tone: Tone = v.fired ? "loss" : v.drawdown >= FIRE * 0.66 ? "warn" : "accent";
  return (
    <div className="w-[120px]">
      <div className="num mb-1.5 flex justify-between text-[14px]">
        <span className={cx(v.fired ? "text-loss" : "text-fg")}>{percent(v.drawdown, 2)}</span>
        <span className="text-fg-3">of 3%</span>
      </div>
      <Meter value={Math.min(v.drawdown, FIRE)} max={FIRE} tone={tone} label="Drawdown against the 3% fire line" />
    </div>
  );
}

function CapacityCell({ v }: { v: VaultSummary }) {
  const used = ratio(v.totalSupply, v.capacity);
  return (
    <div className="w-[110px]">
      <div className="num mb-1.5 flex justify-between text-[14px]">
        <span className="text-fg">{percent(Math.min(used, 9.99), 0)}</span>
        <span className={used >= 1 ? "text-warn" : "text-fg-3"}>{used >= 1 ? "full" : "used"}</span>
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
      <div className="flex flex-wrap items-end justify-between gap-6">
        <div className="max-w-[720px]">
          <h1 className="text-[44px] font-light leading-[52px] tracking-[-0.025em] text-fg">Vaults</h1>
          <p className="mt-3 text-[16px] leading-[25px] text-fg-2">
            Each curator is scored on chain, one move at a time, against the range it left. It is paid only for moves that
            beat that range, and fired once its record falls 3% below its best.
          </p>
          {dep.warp ? (
            <p className="mt-2 text-[14px] text-fg-3">Local chain: swap flow is a bot replaying real ETH/USDC swaps, with chain time warped.</p>
          ) : (
            <p className="mt-2 text-[14px] text-fg-3">Swap flow on this testnet comes from a bot replaying real ETH/USDC swaps. Chain time is real; nothing is warped.</p>
          )}
        </div>
        <div className="grid grid-cols-3 gap-6 sm:flex sm:gap-8" data-testid="totals">
          <div>
            <div className="text-[13.5px] text-fg-2">Total assets</div>
            <div className="num mt-1 text-[26px] font-light text-fg">
              {totals ? compact(Number(totals.value) / 1e18) : <Skeleton className="h-8 w-24" />}
              {totals ? <span className="ml-1.5 text-fg-3">{symbol1}</span> : null}
            </div>
          </div>
          <div>
            <div className="text-[13.5px] text-fg-2">Races scored</div>
            <div className="num mt-1 text-[26px] font-light text-fg">{totals ? integer(totals.races) : <Skeleton className="h-8 w-12" />}</div>
          </div>
          <div>
            <div className="text-[13.5px] text-fg-2">Racing now</div>
            <div className="num mt-1 text-[26px] font-light text-fg">
              {totals ? `${totals.racing} of ${vaults.data!.length}` : <Skeleton className="h-8 w-16" />}
            </div>
          </div>
        </div>
      </div>

      <div className="mt-10">
        {vaults.isError && !vaults.data ? (
          <ErrorState title="Could not read the vaults" error={vaults.error} onRetry={() => vaults.refetch()} />
        ) : null}
        {vaults.data && vaults.data.length === 0 ? <Empty title="No vaults in this deployment" /> : null}

        <div className="hidden overflow-hidden rounded-2xl border border-line bg-surface md:block">
          <table className="w-full border-collapse text-left" data-testid="vaults-table">
            <thead>
              <tr className="whitespace-nowrap border-b border-line text-[13px] text-fg-2">
                <th className="py-3.5 pl-6 pr-3 font-normal">Vault</th>
                <th className="px-3 py-3.5 font-normal">Curator</th>
                <th className="px-3 py-3.5 text-right font-normal">Assets</th>
                <th className="px-3 py-3.5 font-normal">Capacity</th>
                <th className="px-3 py-3.5 font-normal">
                  Record <span className="text-fg-3">W / L / NC</span>
                </th>
                <th className="px-3 py-3.5 font-normal">Drawdown</th>
                <th className="py-3.5 pl-3 pr-6 font-normal">Status</th>
              </tr>
            </thead>
            <tbody>
              {vaults.data
                ? vaults.data.map((v) => {
                    const r = cards.has(v.pool.vault.toLowerCase()) ? record(cards.get(v.pool.vault.toLowerCase())) : undefined;
                    return (
                      <tr
                        key={v.pool.vault}
                        data-testid={`vault-row-${v.pool.label}`}
                        className="group cursor-pointer border-b border-line last:border-b-0 hover:bg-raised/60"
                        onClick={() => (window.location.hash = `#/vault/${v.pool.vault}`)}
                      >
                        <td className="py-4 pl-6 pr-3">
                          <a href={`#/vault/${v.pool.vault}`} className="text-[15.5px] font-medium text-fg group-hover:text-accent" onClick={(e) => e.stopPropagation()}>
                            {v.pool.display}
                          </a>
                          <div className="mt-0.5 text-[13.5px] text-fg-2">
                            {feeLabel(v.pool.fee)} pool fee, {duration(v.pool.mark_window)} mark window
                          </div>
                        </td>
                        <td className="whitespace-nowrap px-3 py-4 font-mono text-[13.5px] text-fg-2">{shortAddress(v.curator)}</td>
                        <td className="num whitespace-nowrap px-3 py-4 text-right text-[15px] text-fg">
                          {tokenAmount(v.value)} <span className="text-fg-3">{symbol1}</span>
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
                          <div className="mt-1 text-[13px] text-fg-2">{statusDetail(v, now, clock.data?.number)}</div>
                        </td>
                      </tr>
                    );
                  })
                : Array.from({ length: Math.max(dep.pools.length, 3) }, (_, i) => (
                    <tr key={i} className="border-b border-line last:border-b-0">
                      {Array.from({ length: 7 }, (__, j) => (
                        <td key={j} className={cx("py-5", j === 0 ? "pl-6 pr-3" : j === 6 ? "pl-3 pr-6" : "px-3")}>
                          <Skeleton className={cx("h-5", j === 0 ? "w-48" : "w-20")} />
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
              <a key={v.pool.vault} href={`#/vault/${v.pool.vault}`} className="block rounded-2xl border border-line bg-surface p-5">
                <div className="flex items-start justify-between gap-3">
                  <div>
                    <div className="text-[16px] font-medium text-fg">{v.pool.display}</div>
                    <div className="mt-0.5 text-[13.5px] text-fg-2">
                      {feeLabel(v.pool.fee)} pool fee, {duration(v.pool.mark_window)} mark window
                    </div>
                  </div>
                  <Tag tone={statusTone(v)}>{v.status}</Tag>
                </div>
                <div className="mt-4 grid grid-cols-2 gap-4">
                  <div>
                    <div className="text-[13px] text-fg-2">Assets</div>
                    <div className="num text-[15px] text-fg">
                      {tokenAmount(v.value)} <span className="text-fg-3">{symbol1}</span>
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
                <div className="mt-3 text-[13px] text-fg-2">{statusDetail(v, now, clock.data?.number)}</div>
              </a>
            );
          })}
          {!vaults.data && !vaults.isError ? [0, 1, 2].map((i) => <Skeleton key={i} className="h-44 w-full rounded-2xl" />) : null}
        </div>
      </div>
    </div>
  );
}
