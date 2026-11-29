import { parseEventLogs, type Address, type Hex, type PublicClient } from "viem";
import { refereeHookAbi, scoredVaultAbi } from "../abi";
import type { Deployment } from "./deployment";

const PAGE = 5_000;
const PAGE_MIN = 50;
const PARALLEL = 4;
const REORG_MARGIN = 64;

const eventAbi = [
  ...scoredVaultAbi.filter((e) => e.type === "event"),
  ...refereeHookAbi.filter((e) => e.type === "event"),
] as const;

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

export class LogStore {
  private next: number;
  private page = PAGE;
  private events: ChainEvent[] = [];
  private running: Promise<ChainEvent[]> | null = null;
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
      this.running = this.run(client, latest).finally(() => {
        this.running = null;
      });
    }
    return this.running;
  }

  private async fetchRange(client: PublicClient, from: number, to: number): Promise<ChainEvent[]> {
    const logs = await client.getLogs({ address: this.addresses, fromBlock: BigInt(from), toBlock: BigInt(to) });
    const parsed = parseEventLogs({ abi: eventAbi, logs, strict: false });
    return parsed.map((l) => {
      const withTime = l as typeof l & { blockTimestamp?: Hex | bigint | number };
      const ts = withTime.blockTimestamp;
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

  private async run(client: PublicClient, latest: number): Promise<ChainEvent[]> {
    while (this.next <= latest) {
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
      if (!advanced || results.some((r) => r.status === "rejected")) {
        const failure = results.find((r) => r.status === "rejected") as PromiseRejectedResult | undefined;
        const cap = rangeCap(failure?.reason);
        if (cap !== undefined && cap < this.page) {
          this.page = cap;
          continue;
        }
        if (this.page <= PAGE_MIN || rateLimited(failure?.reason)) {
          this.save(latest);
          throw failure?.reason instanceof Error ? failure.reason : new Error("The RPC refused every log range.");
        }
        this.page = Math.max(PAGE_MIN, Math.floor(this.page / 2));
      }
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
