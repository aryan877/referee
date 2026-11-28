import { useQuery } from "@tanstack/react-query";
import { useEffect, useState } from "react";
import type { Address, Hex } from "viem";
import { usePublicClient } from "wagmi";
import { useApp } from "../lib/context";
import { detailAsSample } from "../lib/race";
import { readCards, readRaceDetail, readSample, readTokens, readVaultSummaries, readWallet, type RaceSample } from "../lib/reads";

const REFRESH = 5_000;

export function useClient() {
  const client = usePublicClient();
  if (!client) throw new Error("No public client for the configured chain");
  return client;
}

export function useChainClock() {
  const client = useClient();
  const { dep } = useApp();
  return useQuery({
    queryKey: ["clock", dep.chain_id],
    queryFn: async () => {
      const block = await client.getBlock();
      return { number: Number(block.number), timestamp: Number(block.timestamp), fetchedAt: Date.now() };
    },
    refetchInterval: 4_000,
  });
}

export function useNow(): number | undefined {
  const clock = useChainClock();
  const [tick, setTick] = useState(() => Date.now());
  useEffect(() => {
    const id = window.setInterval(() => setTick(Date.now()), 1_000);
    return () => window.clearInterval(id);
  }, []);
  if (!clock.data) return undefined;
  return clock.data.timestamp + Math.max(0, Math.floor((tick - clock.data.fetchedAt) / 1000));
}

export function useVaults() {
  const client = useClient();
  const { dep } = useApp();
  return useQuery({
    queryKey: ["vaults", dep.chain_id],
    queryFn: () => readVaultSummaries(client, dep),
    refetchInterval: REFRESH,
  });
}

export function useTokens() {
  const client = useClient();
  const { dep } = useApp();
  return useQuery({
    queryKey: ["tokens", dep.chain_id],
    queryFn: () => readTokens(client, dep),
    staleTime: Infinity,
  });
}

export function useCards(owner: Address | undefined, count: number | undefined) {
  const client = useClient();
  const { dep } = useApp();
  return useQuery({
    queryKey: ["cards", dep.chain_id, owner, count],
    queryFn: () => readCards(client, dep, owner!, count!),
    enabled: !!owner && count !== undefined,
    placeholderData: (prev) => prev,
  });
}

export function useEvents() {
  const client = useClient();
  const { dep, logs } = useApp();
  return useQuery({
    queryKey: ["events", dep.chain_id],
    queryFn: async () => {
      const latest = Number(await client.getBlockNumber());
      const events = await logs.sync(client, latest);
      return { events: [...events], latest };
    },
    refetchInterval: 8_000,
    retry: 2,
  });
}

const liveSamples = new Map<string, RaceSample[]>();

export function liveKey(chainId: number, poolId: Hex, seat: number, start: number) {
  return `${chainId}:${poolId}:${seat}:${start}`;
}

export function liveFor(key: string): RaceSample[] {
  return liveSamples.get(key) ?? [];
}

export function useRaceDetail(poolId: Hex | undefined, slot0: Hex | undefined, seat: number) {
  const client = useClient();
  const { dep } = useApp();
  return useQuery({
    queryKey: ["race", dep.chain_id, poolId, seat],
    queryFn: async () => {
      const detail = await readRaceDetail(client, dep, poolId!, slot0!, seat);
      if (detail.race.open) {
        const key = liveKey(dep.chain_id, poolId!, seat, detail.race.start);
        const list = liveSamples.get(key) ?? [];
        if (!list.some((s) => s.block === detail.block)) liveSamples.set(key, [...list, detailAsSample(detail)].slice(-240));
      }
      return detail;
    },
    enabled: !!poolId && !!slot0,
    refetchInterval: REFRESH,
  });
}

const SAMPLES = 28;

export function useRaceHistory(
  poolId: Hex | undefined,
  slot0: Hex | undefined,
  seat: number,
  startBlock: number | undefined,
  raceStart: number | undefined,
) {
  const client = useClient();
  const { dep } = useApp();
  return useQuery({
    queryKey: ["race-history", dep.chain_id, poolId, seat, raceStart, startBlock],
    queryFn: async (): Promise<{ samples: RaceSample[]; historical: boolean }> => {
      const latest = Number(await client.getBlockNumber());
      const from = startBlock!;
      if (latest <= from) return { samples: [], historical: true };
      const blocks = new Set<number>();
      for (let i = 0; i < SAMPLES; i++) blocks.add(Math.round(from + ((latest - from) * i) / (SAMPLES - 1)));
      const settled = await Promise.allSettled(
        [...blocks].map((b) => readSample(client, dep, poolId!, slot0!, seat, BigInt(b))),
      );
      const samples = settled.flatMap((s) => (s.status === "fulfilled" ? [s.value] : []));
      return { samples, historical: samples.length >= 2 };
    },
    enabled: !!poolId && !!slot0 && startBlock !== undefined && raceStart !== undefined,
    staleTime: Infinity,
    retry: 1,
  });
}

export function useWallet(vault: Address | undefined, user: Address | undefined) {
  const client = useClient();
  const { dep } = useApp();
  return useQuery({
    queryKey: ["wallet", dep.chain_id, vault, user],
    queryFn: () => readWallet(client, dep, vault!, user!),
    enabled: !!vault && !!user,
    refetchInterval: REFRESH,
  });
}
