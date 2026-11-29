import { duration } from "./format";
import { F } from "./flags";
import type { VaultSummary } from "./reads";

export function statusDetail(v: VaultSummary, now: number | undefined, block: number | undefined): string {
  if (v.status === "Fired") return v.parked ? "Parked as idle claims" : "Anyone may fire it now";
  if (v.status === "Racing") {
    if (now === undefined) return v.race.flags & F.LAPSE ? "Lapse race" : "Race running";
    const left = v.race.end - now;
    if (left <= 0) return "Race over, ready to close";
    if (now >= v.race.markStart) return `Mark window, ${duration(left)} left`;
    return `${duration(left)} left${v.race.flags & F.LAPSE ? ", lapse race" : ""}`;
  }
  if (v.commitPending || v.window.pending) {
    if (v.window.open) return "Move window open";
    if (block !== undefined && v.window.lapseBlock && block >= v.window.lapseBlock) return "Commit lapsed";
    return "Move committed, waiting for its window";
  }
  return "No move pending";
}

export type DepositGate = { open: boolean; reason?: string };

export function depositGate(v: VaultSummary, now: number | undefined): DepositGate {
  if (v.fired) return { open: false, reason: "This curator is fired. The vault takes no new deposits; withdrawals stay open." };
  if (v.commitPending) return { open: false, reason: "Deposits pause while the curator's committed move is pending, until it moves or the commit lapses." };
  if (v.race.open && now !== undefined && now >= v.race.markStart && now < v.race.end)
    return { open: false, reason: "Deposits pause during the race's mark window, its last few minutes, until the race closes." };
  if (v.totalSupply >= v.capacity)
    return {
      open: false,
      reason: "The vault is full. A new curator manages at most ten times its own seed, and each pay share it earns and keeps opens room for a hundred more. Room also opens when holders withdraw.",
    };
  return { open: true };
}
