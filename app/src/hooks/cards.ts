import { useQueries } from "@tanstack/react-query";
import { useApp } from "../lib/context";
import { readCards, type Card, type VaultSummary } from "../lib/reads";
import { useClient } from "./data";

export function useAllCards(vaults: VaultSummary[] | undefined): Map<string, Card[]> {
  const client = useClient();
  const { dep } = useApp();
  const results = useQueries({
    queries: (vaults ?? []).map((v) => ({
      queryKey: ["cards", dep.chain_id, v.pool.vault, v.cardCount],
      queryFn: () => readCards(client, dep, v.pool.vault, v.cardCount),
      placeholderData: (prev: Card[] | undefined) => prev,
    })),
  });
  const map = new Map<string, Card[]>();
  (vaults ?? []).forEach((v, i) => {
    const data = results[i]?.data;
    if (data) map.set(v.pool.vault.toLowerCase(), data);
  });
  return map;
}
