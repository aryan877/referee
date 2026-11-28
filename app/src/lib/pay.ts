import type { Address } from "viem";
import { sameAddress } from "./format";
import type { ChainEvent } from "./logs";

export type CardPay = { paid: number; paidShares: bigint; clawed: number; clawedShares: bigint; closeTx?: string; closeBlock?: number };

export function payByCard(events: ChainEvent[] | undefined, owner: Address): Map<number, CardPay> {
  const out = new Map<number, CardPay>();
  if (!events) return out;
  let closes = -1;
  for (const e of events) {
    if (e.name === "RaceClosed" && sameAddress(e.args.owner as string, owner)) {
      closes++;
      out.set(closes, { paid: 0, paidShares: 0n, clawed: 0, clawedShares: 0n, closeTx: e.tx, closeBlock: e.block });
      continue;
    }
    if (!sameAddress(e.address, owner) || closes < 0) continue;
    const slot = out.get(closes)!;
    if (e.name === "PayAccrued") {
      slot.paid += Number(e.args.fraction as bigint) / 1e18;
      slot.paidShares += e.args.shares as bigint;
    } else if (e.name === "PayClawedBack") {
      slot.clawed += Number(e.args.fraction as bigint) / 1e18;
      slot.clawedShares += e.args.shares as bigint;
    }
  }
  return out;
}
