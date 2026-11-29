import type { Deployment } from "./deployment";
import { F, verdictKind, type VerdictKind } from "./flags";
import { sameAddress, shortAddress } from "./format";
import type { ChainEvent } from "./logs";

export type FeedItem = {
  key: string;
  name: string;
  detail: string;
  kind: VerdictKind;
  unpaid: boolean;
  paid: number;
  clawed: number;
  block: number;
  timestamp?: number;
};

function nameOf(dep: Deployment, owner: string): [string, string] {
  const pool = dep.pools.find((p) => sameAddress(p.vault, owner));
  if (pool) {
    const i = pool.display.indexOf(", ");
    return i < 0 ? [pool.display, ""] : [pool.display.slice(0, i), pool.display.slice(i + 2)];
  }
  const outside = dep.outside.find((o) => sameAddress(o.owner, owner));
  if (outside) return [outside.display, "Outside LP"];
  return [shortAddress(owner), ""];
}

export function verdictFeed(events: ChainEvent[] | undefined, dep: Deployment): FeedItem[] {
  if (!events) return [];
  const list: FeedItem[] = [];
  const last = new Map<string, FeedItem>();
  for (const e of events) {
    if (e.name === "RaceClosed") {
      const owner = String(e.args.owner);
      const flags = Number(e.args.flags as bigint);
      const [name, detail] = nameOf(dep, owner);
      const item: FeedItem = {
        key: `${e.tx}-${e.logIndex}`,
        name,
        detail,
        kind: verdictKind(Number(e.args.verdict as bigint), flags),
        unpaid: (flags & F.UNPAID) !== 0,
        paid: 0,
        clawed: 0,
        block: e.block,
        timestamp: e.timestamp,
      };
      list.push(item);
      last.set(owner.toLowerCase(), item);
    } else if (e.name === "PayAccrued" || e.name === "PayClawedBack") {
      const item = last.get(e.address.toLowerCase());
      if (!item) continue;
      const fraction = Number(e.args.fraction as bigint) / 1e18;
      if (e.name === "PayAccrued") item.paid += fraction;
      else item.clawed += fraction;
    }
  }
  return list.reverse();
}
