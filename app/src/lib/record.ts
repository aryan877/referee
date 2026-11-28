import type { Card } from "./reads";
import { GAIN_BLOCKING } from "./flags";

export type Record = { wins: number; blockedWins: number; losses: number; noCalls: number; races: number };

export function record(cards: Card[] | undefined): Record {
  const r = { wins: 0, blockedWins: 0, losses: 0, noCalls: 0, races: 0 };
  for (const c of cards ?? []) {
    r.races++;
    if (c.verdict === 1) {
      if (c.flags & GAIN_BLOCKING) r.blockedWins++;
      else r.wins++;
    } else if (c.verdict === 2) r.losses++;
    else r.noCalls++;
  }
  return r;
}
