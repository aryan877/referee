import { parseEventLogs, type Address, type Hex, type Log, type PublicClient } from "viem";
import { refereeHookAbi, scoredVaultAbi } from "../abi";
import type { Deployment } from "./deployment";

const PAGE = 5_000;
const PAGE_MIN = 50;
const PARALLEL = 2;
const REORG_MARGIN = 64;
const RATE_RETRIES = 6;
const ROUNDS_PER_SYNC = 40;

const eventAbi = [
  ...scoredVaultAbi.filter((e) => e.type === "event"),
  ...refereeHookAbi.filter((e) => e.type === "event"),
] as const;

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

export type ChainEvent = {
  name: string;
  address: Address;
  block: number;
  logIndex: number;
  tx: Hex;
  timestamp?: number;
  args: Record<string, unknown>;
};

type Stored = { next: number; events: ChainEvent[] };

type RawLog = {
  address: Address;
  topics: [Hex, ...Hex[]];
  data: Hex;
  blockHash: Hex;
  blockNumber: Hex;
  logIndex: Hex;
  transactionHash: Hex;
  transactionIndex: Hex;
  blockTimestamp?: Hex;
};

type Snapshot = { chain_id: number; hook: string; next: number; logs: RawLog[] };

function storageKey(dep: Deployment) {
  return `referee-logs-v1:${dep.chain_id}:${dep.addresses.hook.toLowerCase()}:${dep.deploy_block}`;
}

function serialize(state: Stored): string {
  return JSON.stringify(state, (_, v) => (typeof v === "bigint" ? { $b: v.toString() } : v));
}

function deserialize(raw: string): Stored {
  return JSON.parse(raw, (_, v) => (v && typeof v === "object" && "$b" in v ? BigInt(v.$b as string) : v)) as Stored;
}

function errorText(reason: unknown): string {
  return reason instanceof Error ? `${reason.message} ${(reason as { details?: string }).details ?? ""}` : String(reason);
}

function rateLimited(reason: unknown): boolean {
  return /429|rate limit|too many requests|exceeded its request/i.test(errorText(reason));
}

function rangeCap(reason: unknown): number | undefined {
  const m = errorText(reason).match(/greater than (\d+) max|limited to (\d+) blocks?|up to a (\d+) block range|max(?:imum)? block range(?: is| of)? (\d+)/i);
  const n = m ? Number(m[1] ?? m[2] ?? m[3] ?? m[4]) : NaN;
  return Number.isFinite(n) && n >= PAGE_MIN ? n : undefined;
}

function toEvents(logs: Log[]): ChainEvent[] {
  return parseEventLogs({ abi: eventAbi, logs, strict: false }).map((l) => {
    const ts = (l as typeof l & { blockTimestamp?: Hex | bigint | number }).blockTimestamp;
    return {
      name: l.eventName ?? "unknown",
      address: l.address,
      block: Number(l.blockNumber),
      logIndex: Number(l.logIndex),
      tx: l.transactionHash,
      timestamp: ts === undefined || ts === null ? undefined : Number(ts),
      args: (l.args ?? {}) as Record<string, unknown>,
    };
  });
}

function fromRaw(raw: RawLog): Log {
  return {
    address: raw.address,
    topics: raw.topics,
    data: raw.data,
    blockHash: raw.blockHash,
    blockNumber: BigInt(raw.blockNumber),
    logIndex: Number(raw.logIndex),
    transactionHash: raw.transactionHash,
    transactionIndex: Number(raw.transactionIndex),
    removed: false,
    ...(raw.blockTimestamp === undefined ? {} : { blockTimestamp: BigInt(raw.blockTimestamp) }),
  } as Log;
}

export class LogStore {
  private next: number;
  private page = PAGE;
  private events: ChainEvent[] = [];
  private running: Promise<ChainEvent[]> | null = null;
  private snapshotTried = false;
  private readonly persist: boolean;

  constructor(private readonly dep: Deployment) {
    this.next = dep.deploy_block;
    this.persist = dep.chain_id !== 31337 && typeof localStorage !== "undefined";
    if (this.persist) {
      try {
        const raw = localStorage.getItem(storageKey(dep));
        if (raw) {
          const stored = deserialize(raw);
          this.next = Math.max(stored.next, dep.deploy_block);
          this.events = stored.events.filter((e) => e.block < this.next);
        }
      } catch {
        localStorage.removeItem(storageKey(dep));
      }
    }
  }

  get addresses(): Address[] {
    return [this.dep.addresses.hook, ...this.dep.pools.map((p) => p.vault)];
  }

  sync(client: PublicClient, latest: number): Promise<ChainEvent[]> {
    if (!this.running) {
      this.running = this.loadSnapshot()
        .then(() => this.run(client, latest))
        .finally(() => {
          this.running = null;
        });
    }
    return this.running;
  }

  private async loadSnapshot(): Promise<void> {
    if (this.snapshotTried || !this.persist || this.next > this.dep.deploy_block) return;
    this.snapshotTried = true;
    try {
      const res = await fetch(`${import.meta.env.BASE_URL}logs-snapshot.json`, { cache: "no-cache" });
      if (!res.ok) return;
      const snap = (await res.json()) as Snapshot;
      if (snap.chain_id !== this.dep.chain_id || snap.hook.toLowerCase() !== this.dep.addresses.hook.toLowerCase()) return;
      if (this.next > this.dep.deploy_block || snap.next <= this.next) return;
      this.events = toEvents(snap.logs.map(fromRaw));
      this.next = snap.next;
    } catch {
      return;
    }
  }

  private async fetchRange(client: PublicClient, from: number, to: number): Promise<ChainEvent[]> {
    const logs = await client.getLogs({ address: this.addresses, fromBlock: BigInt(from), toBlock: BigInt(to) });
    return toEvents(logs as Log[]);
  }

  private async run(client: PublicClient, latest: number): Promise<ChainEvent[]> {
    let throttled = 0;
    let rounds = 0;
    while (this.next <= latest && rounds++ < ROUNDS_PER_SYNC) {
      const ranges: [number, number][] = [];
      let from = this.next;
      for (let i = 0; i < PARALLEL && from <= latest; i++) {
        const to = Math.min(from + this.page - 1, latest);
        ranges.push([from, to]);
        from = to + 1;
      }
      const results = await Promise.allSettled(ranges.map(([a, b]) => this.fetchRange(client, a, b)));
      let advanced = false;
      for (let i = 0; i < results.length; i++) {
        const result = results[i]!;
        if (result.status === "rejected") break;
        this.events.push(...result.value);
        this.next = ranges[i]![1] + 1;
        advanced = true;
      }
      const failure = results.find((r) => r.status === "rejected") as PromiseRejectedResult | undefined;
      if (!failure) continue;
      const cap = rangeCap(failure.reason);
      if (cap !== undefined && cap < this.page) {
        this.page = cap;
        continue;
      }
      if (rateLimited(failure.reason)) {
        if (advanced) throttled = 0;
        if (++throttled > RATE_RETRIES) {
          this.save(latest);
          throw failure.reason instanceof Error ? failure.reason : new Error("The RPC is rate limiting log reads.");
        }
        await sleep(800 * 2 ** Math.min(throttled, 4));
        continue;
      }
      if (this.page <= PAGE_MIN) {
        this.save(latest);
        throw failure.reason instanceof Error ? failure.reason : new Error("The RPC refused every log range.");
      }
      this.page = Math.max(PAGE_MIN, Math.floor(this.page / 2));
    }
    this.events.sort((a, b) => a.block - b.block || a.logIndex - b.logIndex);
    this.save(latest);
    return this.events;
  }

  private save(latest: number) {
    if (!this.persist) return;
    const safe = latest - REORG_MARGIN;
    if (safe <= this.dep.deploy_block) return;
    try {
      localStorage.setItem(
        storageKey(this.dep),
        serialize({ next: Math.min(this.next, safe + 1), events: this.events.filter((e) => e.block <= safe) }),
      );
    } catch {
      localStorage.removeItem(storageKey(this.dep));
    }
  }
}
