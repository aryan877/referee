import { isAddress } from "viem";
import { CloseRace, FirePanel } from "../components/Actions";
import { DepositPanel } from "../components/DepositPanel";
import { RacePanel } from "../components/RacePanel";
import { Scorecards } from "../components/Scorecards";
import { Activity, Timeline } from "../components/Timeline";
import { useCards, useChainClock, useEvents, useNow, useTokens, useVaults } from "../hooks/data";
import { useTx } from "../hooks/useTx";
import { TxStatus } from "../components/TxStatus";
import { Address, Empty, ErrorState, Meter, Panel, Skeleton, Stat, Tag, VerdictTag } from "../components/ui";
import { verdictKind, verdictLine } from "../lib/flags";
import { compact, feeLabel, horizonLabel, percent, sameAddress, tokenAmount } from "../lib/format";
import { ratio } from "../lib/math";
import { record } from "../lib/record";
import { statusDetail } from "../lib/status";

export function VaultPage({ address }: { address: string }) {
  const vaults = useVaults();
  const tokens = useTokens();
  const events = useEvents();
  const clock = useChainClock();
  const now = useNow();
  const v = vaults.data?.find((x) => sameAddress(x.pool.vault, address));
  const cards = useCards(v?.pool.vault, v?.cardCount);
  const closeTx = useTx();
  const sym1 = tokens.data?.symbol1 ?? "token1";

  if (!isAddress(address)) return <Empty title="That isn't a vault address">Go back to the vault list and pick one.</Empty>;
  if (vaults.isError && !vaults.data) return <ErrorState title="Could not read the vault" error={vaults.error} onRetry={() => vaults.refetch()} />;
  if (!vaults.data) {
    return (
      <div>
        <Skeleton className="h-12 w-96" />
        <Skeleton className="mt-8 h-24 w-full" />
        <Skeleton className="mt-6 h-96 w-full" />
      </div>
    );
  }
  if (!v) return <Empty title="This vault isn't in the deployment">Go back to the vault list and pick one.</Empty>;

  const r = record(cards.data);
  const used = ratio(v.totalSupply, v.capacity);
  const raceOver = v.race.open && now !== undefined && now >= v.race.end;
  const tone = v.status === "Fired" ? "loss" : v.status === "Racing" ? "accent" : "neutral";
  const payShare = ratio(v.payKept, v.totalSupply);

  return (
    <div data-testid="vault-page">
      <a href="/app" className="inline-flex items-center gap-1.5 text-[14.5px] font-semibold text-fg-2 hover:text-fg">
        <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
          <path d="M10 3.5 5.5 8l4.5 4.5" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
        </svg>
        Vaults
      </a>
      <div className="mt-4 flex flex-wrap items-start justify-between gap-6">
        <div className="min-w-0">
          <h1 className="display text-[36px] leading-[42px] text-fg sm:text-[46px] sm:leading-[52px]" data-testid="vault-title">
            {v.pool.display}
          </h1>
          <div className="mt-4 flex flex-wrap items-center gap-x-5 gap-y-2 text-[14px] text-fg-2">
            <Tag tone={tone} testId="vault-status">
              {v.status}
            </Tag>
            <span>{statusDetail(v, now, clock.data?.number)}</span>
            <span>
              Vault <Address value={v.pool.vault} />
            </span>
            <span>
              Curator <Address value={v.curator} />
            </span>
            <span>
              {horizonLabel(v.pool.horizon)}, {feeLabel(v.pool.fee)} pool fee
            </span>
          </div>
        </div>
      </div>

      <div className="mt-10 grid grid-cols-2 gap-x-8 gap-y-7 rounded-[24px] bg-surface p-6 shadow-card sm:p-7 lg:grid-cols-5" data-testid="vault-stats">
        <Stat label="Assets" value={tokenAmount(v.value)} unit={sym1} sub={`${compact(Number(v.totalSupply) / 1e18)} shares`} testId="stat-assets" hint={`Everything the vault holds, valued in ${sym1}`} />
        <Stat
          label="Record"
          value={
            cards.data ? (
              <span>
                <span className="text-win">{r.wins}</span>
                <span className="text-fg-3"> / </span>
                <span className="text-loss">{r.losses}</span>
                <span className="text-fg-3"> / </span>
                {r.noCalls}
              </span>
            ) : (
              "–"
            )
          }
          sub={cards.data ? `wins, losses, no calls${r.blockedWins ? `; ${r.blockedWins} ${r.blockedWins === 1 ? "win" : "wins"} not counted` : ""}` : "reading scorecards"}
          testId="stat-record"
          hint="Races won, lost and no call against the twin, the range the curator left"
        />
        <div data-testid="stat-drawdown" title="How far the curator's record sits below its best. Each loss adds at most 1%. At 3% it is fired">
          <Stat label="Drawdown" value={percent(v.drawdown, 2)} unit="of 3%" />
          <div className="mt-3 max-w-[180px]">
            <Meter value={Math.min(v.drawdown, 0.03)} max={0.03} tone={v.fired ? "loss" : v.drawdown > 0.02 ? "warn" : "accent"} label="Drawdown against the fire line" />
          </div>
        </div>
        <div data-testid="stat-capacity" title="How much of the deposit cap is in use. Past ten times its seed, the cap grows only as the curator earns and keeps pay">
          <Stat label="Capacity used" value={percent(Math.min(used, 9.99), 0)} unit={used >= 1 ? "full" : undefined} />
          <div className="mt-3 max-w-[180px]">
            <Meter value={Math.min(used, 1)} max={1} tone="accent" label="Capacity used" />
          </div>
        </div>
        <Stat label="Curator pay kept" value={percent(payShare, 3)} sub={`of the vault, ${compact(Number(v.payKept) / 1e18, 4)} shares`} testId="stat-pay" hint="Pay the curator has earned and still holds. A loss claws back the part that hasn't vested" />
      </div>

      <div className="mt-6 grid items-start gap-6 lg:grid-cols-[minmax(0,1fr)_400px]">
        <div className="min-w-0 space-y-6">
          <RacePanel
            poolId={v.pool.pool_id}
            slot0={v.pool.slot0}
            seat={0}
            owner={v.pool.vault}
            events={events.data?.events}
            idleNote={
              v.fired
                ? "The curator is fired, so no race will open again."
                : v.commitPending
                  ? "The curator has committed a move. The race starts when it moves inside its drawn window, the blocks a block hash picked for it."
                  : undefined
            }
            action={raceOver ? <CloseRace v={v} tx={closeTx} /> : undefined}
            last={
              cards.data?.length ? (
                <div className="flex flex-wrap items-center gap-3 text-[14px]" data-testid="last-race">
                  <span className="text-fg-2">Last race</span>
                  <VerdictTag kind={verdictKind(cards.data.at(-1)!.verdict, cards.data.at(-1)!.flags)} />
                  <span className="text-fg">{verdictLine(cards.data.at(-1)!.verdict, cards.data.at(-1)!.flags)}</span>
                </div>
              ) : undefined
            }
          />
          {closeTx.state.status !== "idle" ? <TxStatus state={closeTx.state} onDismiss={closeTx.reset} testId="close-status" /> : null}
          <Timeline v={v} events={events.data?.events} block={clock.data?.number} now={now} loading={events.isLoading} />
          <Scorecards cards={cards.data} owner={v.pool.vault} events={events.data?.events} loading={cards.isLoading} />
          {events.isError && !events.data ? <ErrorState title="Could not read the event logs" error={events.error} onRetry={() => events.refetch()} /> : null}
          <Activity owner={v.pool.vault} events={events.data?.events} />
          <Panel>
            <div className="text-[17px] font-semibold text-fg">How this vault pays</div>
            <ul className="mt-3 grid gap-x-8 gap-y-2.5 text-[14.5px] leading-[22px] text-fg-2 sm:grid-cols-2">
              <li>A win pays the curator 20% of the counted gain, as shares that vest over 13 weeks.</li>
              <li>A loss claws back pay that hasn't vested yet, newest week first.</li>
              <li>A gain counts at most five times the fees the race earned, so one race never pays more than its fees.</li>
              <li>At 3% below its best record the curator is fired for good. Withdrawals stay open.</li>
            </ul>
          </Panel>
        </div>
        <div className="order-first space-y-6 lg:order-none">
          <FirePanel v={v} />
          <DepositPanel v={v} />
        </div>
      </div>
    </div>
  );
}
