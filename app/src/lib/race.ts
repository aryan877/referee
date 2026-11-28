import { F } from "./flags";
import { holdingAmounts, valueInToken1, type Range } from "./math";
import type { RaceDetail, RaceSample, RaceView, SeatView } from "./reads";

export type RaceStatic = {
  race: RaceView;
  seat: SeatView;
  idle0: bigint;
  idle1: bigint;
};

export type ArmPoint = { t: number; block: bigint; real: number; trade: number; cons: number; sqrtPrice: bigint };

export function seatRanges(seat: SeatView): Range[] {
  const out: Range[] = [];
  for (let k = 0; k < Math.min(seat.nPos, 2); k++) {
    const liquidity = seat.liquidity[k] ?? 0n;
    if (liquidity > 0n) out.push({ lower: seat.ticks[2 * k]!, upper: seat.ticks[2 * k + 1]!, liquidity });
  }
  return out;
}

export function twinRanges(race: RaceView): Range[] {
  const out: Range[] = [];
  for (let k = 0; k < Math.min(race.nTwin, 2); k++) {
    const liquidity = race.twinL[k] ?? 0n;
    if (liquidity > 0n) out.push({ lower: race.twinTicks[2 * k]!, upper: race.twinTicks[2 * k + 1]!, liquidity });
  }
  return out;
}

const keptOf = (seat: SeatView) => BigInt(seat.kept || 1_000_000);

export function armsAt(s: RaceStatic, sample: RaceSample): ArmPoint {
  const kept = keptOf(s.seat);
  const scale = (x: bigint) => (x * kept) / 1_000_000n;
  const leftOut = (s.race.flags & F.LEFT_OUT) !== 0;
  const [r0, r1] = holdingAmounts(sample.sqrtPrice, seatRanges(s.seat));
  let real = valueInToken1(r0 + s.idle0 + scale(sample.realFees[0]), r1 + s.idle1 + scale(sample.realFees[1]), sample.sqrtPrice);
  if (leftOut) {
    const excluded = valueInToken1(scale(sample.excluded[0]), scale(sample.excluded[1]), sample.sqrtPrice);
    real = real > excluded ? real - excluded : 0n;
  }
  const [t0, t1] = holdingAmounts(sample.sqrtPrice, twinRanges(s.race));
  const trade = valueInToken1(
    t0 + scale(sample.twinTrade[0] + (leftOut ? sample.leftOut[0] : 0n)),
    t1 + scale(sample.twinTrade[1] + (leftOut ? sample.leftOut[1] : 0n)),
    sample.sqrtPrice,
  );
  const cons = valueInToken1(t0 + scale(sample.twinCons[0]), t1 + scale(sample.twinCons[1]), sample.sqrtPrice);
  return { t: sample.timestamp, block: sample.block, real: Number(real), trade: Number(trade), cons: Number(cons), sqrtPrice: sample.sqrtPrice };
}

export function standing(p: ArmPoint): { vsTrade: number; vsCons: number; call: "win" | "loss" | "nocall" } {
  const larger = Math.max(p.real, p.cons) || 1;
  const vsTrade = (p.real - p.trade) / larger;
  const vsCons = (p.real - p.cons) / larger;
  const call = p.real > p.cons ? "win" : p.real < p.trade ? "loss" : "nocall";
  return { vsTrade, vsCons, call };
}

export function detailAsSample(d: RaceDetail): RaceSample {
  return {
    block: d.block,
    timestamp: d.timestamp,
    sqrtPrice: d.sqrtPrice,
    realFees: d.realFees,
    twinTrade: d.twinTrade,
    twinCons: d.twinCons,
    leftOut: d.leftOut,
    excluded: d.excluded,
  };
}
