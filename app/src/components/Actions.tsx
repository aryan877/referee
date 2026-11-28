import { useQuery } from "@tanstack/react-query";
import { ConnectButton } from "@rainbow-me/rainbowkit";
import type { Abi, Address } from "viem";
import { useAccount } from "wagmi";
import { scoredVaultAbi } from "../abi";
import { useClient } from "../hooks/data";
import { useTx } from "../hooks/useTx";
import { useApp } from "../lib/context";
import { percent } from "../lib/format";
import type { VaultSummary } from "../lib/reads";
import { TxStatus } from "./TxStatus";
import { Button, Panel } from "./ui";

const vaultAbi = scoredVaultAbi as unknown as Abi;
const PROBE = "0x000000000000000000000000000000000000dEaD" as Address;

function useCanFire(v: VaultSummary | undefined) {
  const client = useClient();
  const { dep } = useApp();
  const { address } = useAccount();
  return useQuery({
    queryKey: ["can-fire", dep.chain_id, v?.pool.vault, v?.drawdown, v?.cardCount, v?.parked],
    queryFn: async () => {
      try {
        await client.simulateContract({ address: v!.pool.vault, abi: scoredVaultAbi, functionName: "fire", account: address ?? PROBE });
        return true;
      } catch {
        return false;
      }
    },
    enabled: !!v && !v.parked,
    refetchInterval: 10_000,
  });
}

function ActionButton({ label, testId, onClick, busy, danger }: { label: string; testId: string; onClick: () => void; busy: boolean; danger?: boolean }) {
  const { isConnected, chainId } = useAccount();
  const { chain } = useApp();
  if (!isConnected) {
    return (
      <ConnectButton.Custom>
        {({ openConnectModal }) => (
          <Button variant={danger ? "danger" : "primary"} onClick={openConnectModal} testId={`${testId}-connect`}>
            Connect wallet to {label.toLowerCase()}
          </Button>
        )}
      </ConnectButton.Custom>
    );
  }
  return (
    <Button variant={danger ? "danger" : "primary"} onClick={onClick} disabled={busy || chainId !== chain.id} testId={testId}>
      {busy ? "Waiting" : label}
    </Button>
  );
}

export function FirePanel({ v }: { v: VaultSummary }) {
  const tx = useTx();
  const canFire = useCanFire(v);
  if (v.parked) {
    return (
      <Panel className="border-loss/30" testIdValue="fired-panel">
        <div className="text-[15px] font-medium text-loss">Curator fired, vault parked</div>
        <p className="mt-1.5 text-[14px] leading-[21px] text-fg-2">
          Its record fell {percent(v.drawdown, 2)} below its best. Both ranges left the pool and sit idle as claims. No move or deposit
          can happen again; every holder can still withdraw its share.
        </p>
        {tx.state.status !== "idle" ? <TxStatus state={tx.state} onDismiss={tx.reset} testId="fire-status" /> : null}
      </Panel>
    );
  }
  if (!canFire.data) return null;
  return (
    <Panel className="border-loss/30" testIdValue="fire-panel">
      <div className="text-[15px] font-medium text-fg">This curator can be fired</div>
      <p className="mt-1.5 text-[14px] leading-[21px] text-fg-2">
        Its record is 3% below its best. Anyone can press Fire: the vault settles the last race, then takes both ranges out of the pool
        as idle claims. Holders keep their shares and can withdraw at any time.
      </p>
      <div className="mt-4">
        <ActionButton label="Fire curator" testId="fire-button" danger busy={tx.busy} onClick={() => void tx.run("Fire", { address: v.pool.vault, abi: vaultAbi, functionName: "fire" })} />
      </div>
      <TxStatus state={tx.state} onDismiss={tx.reset} testId="fire-status" />
    </Panel>
  );
}

export function CloseRace({ v }: { v: VaultSummary }) {
  const tx = useTx();
  return (
    <div className="flex flex-wrap items-center justify-between gap-3 rounded-xl bg-raised/60 px-4 py-3">
      <div className="text-[14px] text-fg-2">The race is over. Anyone can close it; the vault then pays the curator or claws pay back.</div>
      <ActionButton label="Close race" testId="close-race" busy={tx.busy} onClick={() => void tx.run("Close race", { address: v.pool.vault, abi: vaultAbi, functionName: "accrue" })} />
      <div className="w-full">
        <TxStatus state={tx.state} onDismiss={tx.reset} testId="close-status" />
      </div>
    </div>
  );
}
