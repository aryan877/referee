import { useQueryClient } from "@tanstack/react-query";
import { useCallback, useState } from "react";
import { BaseError, ContractFunctionRevertedError, UserRejectedRequestError, type Abi, type Address, type Hex } from "viem";
import { useAccount, useWriteContract } from "wagmi";
import { useClient } from "./data";

export type TxState =
  | { status: "idle" }
  | { status: "checking"; label: string }
  | { status: "wallet"; label: string }
  | { status: "pending"; label: string; hash: Hex }
  | { status: "confirmed"; label: string; hash: Hex; block: bigint }
  | { status: "failed"; label: string; message: string; hash?: Hex };

const REASONS: Record<string, string> = {
  CommitPending: "Deposits pause while the curator's committed move is pending. Withdrawals stay open.",
  MarkWindow: "Deposits pause during the last minutes of a race, while its mark price is taken. Try again after it closes.",
  Fired: "This curator is fired, so the vault takes no new deposits. Withdrawals stay open.",
  OverCap: "This deposit would take the vault past its capacity. Try a smaller amount.",
  Refused: "The pool price moved too far from this block's opening price. Wait a block and try again.",
  Slippage: "The amounts moved past your limit before the transaction ran. Try again.",
  BadShares: "Enter an amount above zero and no more than you hold.",
  NotFired: "The curator is not fired, or the vault has already been parked.",
  NotLaunched: "This vault has not launched.",
  TransferFailed: "A token transfer failed. Check your balance and approval.",
  NotOpen: "The move window is not open.",
  NotDue: "The race has not reached its end yet.",
  TooEarly: "Too early: the window has not passed yet.",
  Reentered: "The vault refused a nested call.",
};

export function explain(error: unknown): string {
  if (error instanceof BaseError) {
    const rejected = error.walk((e) => e instanceof UserRejectedRequestError);
    if (rejected) return "You rejected the request in your wallet.";
    const reverted = error.walk((e) => e instanceof ContractFunctionRevertedError);
    if (reverted instanceof ContractFunctionRevertedError) {
      const name = reverted.data?.errorName;
      if (name && REASONS[name]) return REASONS[name];
      if (name) return `The contract refused: ${name}.`;
      if (reverted.reason) return `The contract refused: ${reverted.reason}.`;
    }
    if (/insufficient funds/i.test(error.message)) return "Your wallet does not have enough ETH to pay for gas.";
    if (/rate limit|429|too many/i.test(error.message)) return "The RPC is rate limiting requests. Wait a few seconds and try again.";
    return error.shortMessage || error.message;
  }
  if (error instanceof Error) return error.message;
  return String(error);
}

export type Call = { address: Address; abi: Abi; functionName: string; args?: readonly unknown[] };

export function useTx() {
  const client = useClient();
  const queryClient = useQueryClient();
  const { address, chain } = useAccount();
  const { writeContractAsync } = useWriteContract();
  const [state, setState] = useState<TxState>({ status: "idle" });
  const walletChainId = chain?.id;

  const run = useCallback(
    async (label: string, call: Call): Promise<boolean> => {
      if (!address) {
        setState({ status: "failed", label, message: "Connect a wallet first." });
        return false;
      }
      setState({ status: "checking", label });
      let hash: Hex | undefined;
      try {
        const { request } = await client.simulateContract({ ...call, account: address } as Parameters<typeof client.simulateContract>[0]);
        setState({ status: "wallet", label });
        hash = await writeContractAsync({ ...(request as Parameters<typeof writeContractAsync>[0]), chainId: walletChainId ?? client.chain!.id });
        setState({ status: "pending", label, hash });
        const receipt = await client.waitForTransactionReceipt({ hash, pollingInterval: 1_000, timeout: 180_000 });
        if (receipt.status !== "success") throw new Error("The transaction reverted on chain.");
        setState({ status: "confirmed", label, hash, block: receipt.blockNumber });
        await queryClient.invalidateQueries();
        return true;
      } catch (error) {
        setState({ status: "failed", label, message: explain(error), hash });
        return false;
      }
    },
    [address, walletChainId, client, queryClient, writeContractAsync],
  );

  const reset = useCallback(() => setState({ status: "idle" }), []);
  const busy = state.status === "checking" || state.status === "wallet" || state.status === "pending";
  return { state, run, reset, busy };
}
