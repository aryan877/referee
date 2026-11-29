import type { Address, Hex } from "viem";
import { dateTime, duration, integer, percent, sameAddress } from "../lib/format";
import { verdictKind, VERDICT_LABEL } from "../lib/flags";
import type { ChainEvent } from "../lib/logs";
import type { VaultSummary } from "../lib/reads";
import { ExplorerLink, Panel, SectionTitle, Skeleton } from "./ui";
import { cx } from "../lib/cx";

type Phase = { name: string; state: "done" | "active" | "next"; detail: string; tx?: Hex; testId: string };

const WINDOW = 30;

function phases(v: VaultSummary, events: ChainEvent[], block: number | undefined, now: number | undefined): Phase[] | null {
  const vault = v.pool.vault;
  const mine = events.filter((e) => sameAddress(e.address, vault) || sameAddress(e.args.owner as string | undefined, vault));
  const lastCommit = [...mine].reverse().find((e) => e.name === "Committed");
  if (!lastCommit && !v.commitPending && !v.race.open) return null;
  const after = mine.filter((e) => !lastCommit || e.block > lastCommit.block || (e.block === lastCommit.block && e.logIndex > lastCommit.logIndex));
  const executed = after.find((e) => e.name === "Executed");
  const lapsed = after.find((e) => e.name === "Lapsed");
  const redraws = after.filter((e) => e.name === "Redrawn");
  const opened = after.find((e) => e.name === "RaceOpened");
  const closed = after.find((e) => e.name === "RaceClosed");
  const pay = after.filter((e) => e.name === "PayAccrued" || e.name === "PayClawedBack");

  const commitBlock = lastCommit?.block ?? v.commitment.at;
  const pending = v.commitPending;
  const out: Phase[] = [];

  out.push({
    name: "Commit",
    state: "done",
    detail: `Block ${integer(commitBlock)}. The curator names its range before it may move.`,
    tx: lastCommit?.tx,
    testId: "phase-commit",
  });

  let draw: Phase;
  if (pending && !v.window.open && !executed) {
    const from = (redraws.at(-1)?.block ?? commitBlock) + 10;
    draw = {
      name: "Drawn window",
      state: "active",
      detail: `Each block from ${integer(from)} has a 1 in 24 chance to open the window${block !== undefined && block < from ? `; ${integer(from - block)} blocks to wait` : ""}. Lapses at block ${integer(v.window.lapseBlock)}.`,
      testId: "phase-draw",
    };
  } else if (v.window.open && pending) {
    draw = { name: "Drawn window", state: "done", detail: `Drawn block ${integer(v.window.drawnBlock)}; open for ${WINDOW + 1} blocks.`, testId: "phase-draw" };
  } else {
    const n = executed ? Number(executed.args.nStar) : undefined;
    draw = {
      name: "Drawn window",
      state: "done",
      detail: n ? `Drawn block ${integer(n)}${redraws.length ? `, after ${redraws.length} fresh draw${redraws.length > 1 ? "s" : ""}` : ""}.` : lapsed ? "The window passed without a move." : "Drawn from parent block hashes.",
      testId: "phase-draw",
    };
  }
  out.push(draw);

  if (executed) {
    out.push({ name: "Move", state: "done", detail: `Moved in block ${integer(executed.block)}. The hook kept the range it left as the twin.`, tx: executed.tx, testId: "phase-move" });
  } else if (lapsed || (v.race.open && !pending && !executed && lastCommit)) {
    out.push({ name: "Move", state: "done", detail: "Lapsed: no move in the window. Scored against the committed range.", tx: lapsed?.tx, testId: "phase-move" });
  } else if (pending && v.window.open) {
    out.push({
      name: "Move",
      state: "active",
      detail: `Window open from block ${integer(v.window.drawnBlock)} to ${integer(v.window.drawnBlock + WINDOW)}. The curator may move once the price guards pass.`,
      testId: "phase-move",
    });
  } else {
    out.push({ name: "Move", state: "next", detail: "Inside the drawn window, after the price guards pass.", testId: "phase-move" });
  }

  if (v.race.open && (opened || !pending)) {
    const left = now !== undefined ? v.race.end - now : undefined;
    out.push({
      name: "Race",
      state: "active",
      detail: `${dateTime(v.race.start)} to ${dateTime(v.race.end)}${left !== undefined ? (left > 0 ? `, ${duration(left)} left` : ", over") : ""}. Mark window from ${dateTime(v.race.markStart)}.`,
      tx: opened?.tx,
      testId: "phase-race",
    });
  } else if (closed) {
    out.push({ name: "Race", state: "done", detail: `Ran ${duration(v.pool.horizon)} on the same swaps as its twin.`, tx: opened?.tx, testId: "phase-race" });
  } else {
    out.push({ name: "Race", state: "next", detail: `${duration(v.pool.horizon)} on the same swaps as its twin.`, testId: "phase-race" });
  }

  if (closed) {
    const kind = verdictKind(Number(closed.args.verdict), Number(closed.args.flags));
    const paid = pay.filter((e) => e.name === "PayAccrued").reduce((a, e) => a + Number(e.args.fraction as bigint) / 1e18, 0);
    const clawed = pay.filter((e) => e.name === "PayClawedBack").reduce((a, e) => a + Number(e.args.fraction as bigint) / 1e18, 0);
    const money = paid ? `, paid ${percent(paid, 4)} of the vault` : clawed ? `, clawed back ${percent(clawed, 4)}` : "";
    out.push({ name: "Close", state: "done", detail: `${VERDICT_LABEL[kind]}${money}. Written to the scorecard in block ${integer(closed.block)}.`, tx: closed.tx, testId: "phase-close" });
  } else {
    const over = v.race.open && now !== undefined && now >= v.race.end;
    out.push({
      name: "Close",
      state: over ? "active" : "next",
      detail: over ? "The race is over. Anyone can close it; pay or claw-back follows." : "At the end, anyone closes it: win, loss or no call, then pay or claw-back.",
      testId: "phase-close",
    });
  }
  return out;
}

export function Timeline({ v, events, block, now, loading }: { v: VaultSummary; events: ChainEvent[] | undefined; block: number | undefined; now: number | undefined; loading: boolean }) {
  const list = events ? phases(v, events, block, now) : null;
  return (
    <Panel>
      <SectionTitle title="This move" sub="Commit, drawn window, move, race, close. A block hash picks when the curator may move, so it can't time the move." />
      {loading && !events ? (
        <Skeleton className="h-40 w-full" />
      ) : !list ? (
        <p className="text-[14px] text-fg-2" data-testid="timeline-empty">
          The curator has not committed a move yet. Until it does, the vault holds its launch range and no race runs.
        </p>
      ) : (
        <ol className="divide-y divide-line" data-testid="timeline">
          {list.map((p) => (
            <li key={p.name} data-testid={p.testId} data-state={p.state} className="grid gap-x-5 gap-y-1 py-3 first:pt-0 last:pb-0 sm:grid-cols-[180px_1fr_auto]">
              <div className="flex items-center gap-3">
                <span className={cx("h-5 w-[3px] rounded-full", p.state === "done" ? "bg-accent" : p.state === "active" ? "bg-warn" : "bg-raised")} aria-hidden="true" />
                <span className={cx("text-[15px] font-medium", p.state === "next" ? "text-fg-3" : "text-fg")}>{p.name}</span>
                {p.state === "active" ? <span className="text-[13px] font-medium text-warn">now</span> : null}
              </div>
              <div className={cx("num text-[14px] leading-[21px]", p.state === "next" ? "text-fg-3" : "text-fg-2")}>{p.detail}</div>
              <div className="text-[13px] sm:text-right">{p.tx ? <ExplorerLink kind="tx" value={p.tx}>Transaction</ExplorerLink> : null}</div>
            </li>
          ))}
        </ol>
      )}
    </Panel>
  );
}

const LABEL: Record<string, (e: ChainEvent) => string> = {
  Committed: (e) => (e.args.full ? "Committed a full-range move" : `Committed a move to ${Number(e.args.lowerOffset)} to +${Number(e.args.upperOffset)} ticks`),
  Redrawn: () => "Window refused by price: a fresh draw",
  Executed: (e) => `Moved in drawn block ${integer(Number(e.args.nStar))}`,
  Lapsed: () => "Commit lapsed",
  RaceOpened: () => "Race opened",
  RaceClosed: (e) => `Race closed: ${VERDICT_LABEL[verdictKind(Number(e.args.verdict), Number(e.args.flags))]}`,
  PayAccrued: (e) => `Pay accrued: ${percent(Number(e.args.fraction as bigint) / 1e18, 4)} of the vault`,
  PayClawedBack: (e) => `Pay clawed back: ${percent(Number(e.args.fraction as bigint) / 1e18, 4)}`,
  PayVested: () => "Pay vested to the curator",
  Deposited: () => "Deposit",
  Withdrawn: () => "Withdrawal",
  CuratorFired: (e) => `Curator fired at ${percent(Number(e.args.drawdown as bigint) / 1e18, 2)} below its best`,
  Launched: () => "Vault launched",
};

export function Activity({ owner, events }: { owner: Address; events: ChainEvent[] | undefined }) {
  const rows = (events ?? [])
    .filter((e) => LABEL[e.name] && (sameAddress(e.address, owner) || sameAddress(e.args.owner as string | undefined, owner)))
    .slice(-14)
    .reverse();
  return (
    <Panel padded={false}>
      <div className="px-6 pt-6">
        <SectionTitle title="Activity" sub="The latest events from this vault and the hook, read straight from the chain's logs." />
      </div>
      {rows.length === 0 ? (
        <p className="px-6 pb-6 text-[14px] text-fg-2">{events ? "No events yet." : "Reading the chain's logs."}</p>
      ) : (
        <ul data-testid="activity">
          {rows.map((e) => (
            <li key={`${e.tx}-${e.logIndex}`} className="flex items-baseline justify-between gap-4 border-t border-line px-6 py-3 text-[14px]">
              <span className="text-fg">{LABEL[e.name]!(e)}</span>
              <span className="num shrink-0 text-[13px] text-fg-2">
                <ExplorerLink kind="tx" value={e.tx}>block {integer(e.block)}</ExplorerLink>
              </span>
            </li>
          ))}
        </ul>
      )}
    </Panel>
  );
}
