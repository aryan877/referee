import { formatUnits, type Address } from "viem";

const nf = (min: number, max: number) =>
  new Intl.NumberFormat("en-US", { minimumFractionDigits: min, maximumFractionDigits: max });

export function shortAddress(address: string): string {
  return `${address.slice(0, 6)}…${address.slice(-4)}`;
}

export function tokenAmount(value: bigint, decimals = 18, significant = 4): string {
  if (value === 0n) return "0";
  const n = Number(formatUnits(value, decimals));
  return compact(n, significant);
}

export function compact(n: number, significant = 4): string {
  if (!Number.isFinite(n)) return "–";
  if (n === 0) return "0";
  const abs = Math.abs(n);
  if (abs >= 1e6) return nf(0, 2).format(n / 1e6) + "M";
  if (abs >= 1000) return nf(0, 0).format(n);
  if (abs >= 1) return nf(0, Math.max(0, significant - 1 - Math.floor(Math.log10(abs)))).format(n);
  if (abs < 1e-6) return n < 0 ? "> -0.000001" : "< 0.000001";
  const digits = Math.min(8, significant - 1 - Math.floor(Math.log10(abs)));
  return nf(0, digits).format(n);
}

export function percent(fraction: number, digits = 2, signed = false): string {
  if (!Number.isFinite(fraction)) return "–";
  const value = fraction * 100;
  const abs = Math.abs(value);
  const sign = signed && value > 0 ? "+" : value < 0 ? "−" : "";
  if (abs > 0 && abs < 10 ** -digits) return `${sign}<${(10 ** -digits).toFixed(digits)}%`;
  return `${sign}${nf(digits, digits).format(abs)}%`;
}

export function integer(n: number | bigint): string {
  return nf(0, 0).format(typeof n === "bigint" ? Number(n) : n);
}

export function duration(seconds: number): string {
  const s = Math.max(0, Math.round(seconds));
  if (s < 60) return `${s}s`;
  if (s < 3600) {
    const m = Math.floor(s / 60);
    const r = s % 60;
    return r ? `${m}m ${r}s` : `${m}m`;
  }
  if (s < 86400) {
    const h = Math.floor(s / 3600);
    const m = Math.floor((s % 3600) / 60);
    return m ? `${h}h ${m}m` : `${h}h`;
  }
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  return h ? `${d}d ${h}h` : `${d}d`;
}

export function horizonLabel(seconds: number): string {
  if (seconds >= 86400) {
    const d = seconds / 86400;
    return `${d}-day races`;
  }
  if (seconds >= 3600) return `${seconds / 3600}-hour races`;
  return `${Math.round(seconds / 60)}-minute races`;
}

export function feeLabel(pips: number): string {
  return `${nf(2, 2).format(pips / 10000)}%`;
}

export function dateTime(ts: number): string {
  return new Date(ts * 1000).toLocaleString("en-GB", {
    day: "numeric",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
    timeZone: "UTC",
  }) + " UTC";
}

export function timeOfDay(ts: number): string {
  return new Date(ts * 1000).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit", hour12: false, timeZone: "UTC" });
}

export function ago(seconds: number): string {
  if (seconds < 5) return "just now";
  return `${duration(seconds)} ago`;
}

export function sameAddress(a?: string | null, b?: string | null): boolean {
  return !!a && !!b && a.toLowerCase() === b.toLowerCase();
}

export type { Address };
