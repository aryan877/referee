export const F = {
  OPEN: 1,
  FROZEN: 2,
  CLOSED: 16,
  THIN: 32,
  CLIPPED: 64,
  APPROX: 128,
  BLIND: 256,
  SELF: 512,
  MARK: 1024,
  UNSEASONED: 2048,
  UNPAID: 8192,
  LAPSE: 32768,
  LEFT_OUT: 524288,
  ABSENT: 1 << 21,
  HELD: 1 << 22,
  VOID: 1 << 23,
} as const;

export const GAIN_BLOCKING = F.BLIND | F.SELF | F.MARK | F.UNSEASONED | F.LAPSE | F.HELD;

export type VerdictKind = "win" | "win-blocked" | "loss" | "nocall" | "lapse";

export const VERDICT_LABEL: Record<VerdictKind, string> = {
  win: "Win",
  "win-blocked": "Win, not counted",
  loss: "Loss",
  nocall: "No call",
  lapse: "Lapse",
};

export function verdictKind(verdict: number, flags: number): VerdictKind {
  if (flags & F.LAPSE) return "lapse";
  if (verdict === 1) return flags & GAIN_BLOCKING ? "win-blocked" : "win";
  if (verdict === 2) return "loss";
  return "nocall";
}

export function verdictLine(verdict: number, flags: number): string {
  const kind = verdictKind(verdict, flags);
  const unpaid = (flags & F.UNPAID) !== 0;
  if (flags & F.LAPSE) {
    return verdict === 2
      ? "Committed, did not move in its window, and the range it kept lost to the range it committed to."
      : "Committed, then did not move in its drawn window. A lapse never counts as a gain.";
  }
  switch (kind) {
    case "win":
      return unpaid ? "Beat the range it left. Outside positions are never paid." : "Beat the range it left by more than the twin's stricter credit.";
    case "win-blocked":
      return "Beat the range it left, but a flag on this race stops the gain from counting.";
    case "loss":
      return "Did worse than the range it left, even against the twin's fair-share credit.";
    default:
      return "Landed between the twin's two credits, so no win is recorded.";
  }
}

const REASONS: [number, string][] = [
  [F.LAPSE, "Lapse: the curator committed but did not move inside its drawn window, so the race was scored against the committed range."],
  [F.UNSEASONED, "First move: the range it left was never scored for a whole race, so beating it cannot earn pay."],
  [F.MARK, "Pushed mark: the price at the race's end strayed from its averages, so a gain cannot count."],
  [F.THIN, "Thin liquidity: on some swaps the other liquidity was too thin to credit the twin fairly, which lowers the most this race could pay."],
  [F.CLIPPED, "Clipped: on some swaps the real position held far more than its fair share, so the extra fees were not counted."],
  [F.APPROX, "Long swap: a swap crossed more ticks than the replay follows step by step; the rest was walked tick by tick."],
  [F.BLIND, "The position changed while the race ran."],
  [F.SELF, "The curator's own trade touched this race."],
  [F.HELD, "The position stopped being a fair comparison during the race."],
  [F.ABSENT, "Absent: under half of the position's liquidity stayed in range, so its seat sits out one mark window."],
  [F.VOID, "Void: the race could not be scored and counts as a no call."],
  [F.UNPAID, "Outside position: scored like a vault, never paid or clawed back."],
];

export function reasons(flags: number): string[] {
  return REASONS.filter(([bit]) => (flags & bit) !== 0).map(([, text]) => text);
}
