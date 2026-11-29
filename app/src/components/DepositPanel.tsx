import { ConnectButton } from "@rainbow-me/rainbowkit";
import { useMemo, useState } from "react";
import { formatUnits, maxUint256, parseUnits, type Abi } from "viem";
import { useAccount, useSwitchChain } from "wagmi";
import { mockErc20Abi, scoredVaultAbi } from "../abi";
import { useClient, useNow, useTokens, useWallet } from "../hooks/data";
import { useTx } from "../hooks/useTx";
import { useApp } from "../lib/context";
import { compact, percent, tokenAmount } from "../lib/format";
import { holdingAmounts, ratio } from "../lib/math";
import type { VaultSummary } from "../lib/reads";
import { depositGate } from "../lib/status";
import { TxStatus } from "./TxStatus";
import { Button, Notice, Panel, Row, Segmented } from "./ui";
import { cx } from "../lib/cx";

const vaultAbi = scoredVaultAbi as unknown as Abi;
const erc20 = mockErc20Abi as unknown as Abi;
const SLIP_BPS = 100n;
const FAUCET = 10n ** 18n * 10n;

function withSlip(x: bigint) {
  return x + (x * SLIP_BPS) / 10_000n + 1n;
}

function cleanInput(raw: string) {
  const v = raw.replace(/,/g, ".").replace(/[^0-9.]/g, "");
  const [a, ...rest] = v.split(".");
  return rest.length ? `${a}.${rest.join("").slice(0, 18)}` : (a ?? "");
}

export function DepositPanel({ v }: { v: VaultSummary }) {
  const { dep, chain: expected } = useApp();
  const { address, isConnected, chainId } = useAccount();
  const { switchChain, isPending: switching } = useSwitchChain();
  const tokens = useTokens();
  const wallet = useWallet(v.pool.vault, address);
  const now = useNow();
  const client = useClient();
  const tx = useTx();
  const [tab, setTab] = useState<"deposit" | "withdraw">("deposit");
  const [amount, setAmount] = useState("");
  const [side, setSide] = useState<0 | 1>(0);
  const [pct, setPct] = useState(50);

  const sym0 = tokens.data?.symbol0 ?? "token0";
  const sym1 = tokens.data?.symbol1 ?? "token1";
  const held = useMemo(() => {
    const [a0, a1] = holdingAmounts(v.sqrtPrice, v.ranges);
    return [a0 + v.idle0, a1 + v.idle1] as const;
  }, [v]);
  const inputSide: 0 | 1 = held[side] === 0n ? ((1 - side) as 0 | 1) : side;
  const gate = depositGate(v, now);
  const wrongChain = isConnected && chainId !== expected.id;

  const plan = useMemo(() => {
    let wei = 0n;
    try {
      wei = amount ? parseUnits(amount, 18) : 0n;
    } catch {
      wei = 0n;
    }
    if (wei === 0n || held[inputSide] === 0n || v.totalSupply === 0n) return undefined;
    const shares = (wei * v.totalSupply) / held[inputSide];
    const need0 = withSlip((held[0] * shares) / v.totalSupply);
    const need1 = withSlip((held[1] * shares) / v.totalSupply);
    const room = v.capacity > v.totalSupply ? v.capacity - v.totalSupply : 0n;
    return { shares, need0, need1, overCap: shares > room, room };
  }, [amount, held, inputSide, v]);

  const w = wallet.data;
  const short0 = plan && w ? w.balance0 < plan.need0 : false;
  const short1 = plan && w ? w.balance1 < plan.need1 : false;
  const approve0 = plan && w ? w.allowance0 < plan.need0 : false;
  const approve1 = plan && w ? w.allowance1 < plan.need1 : false;

  const myValue = w && v.totalSupply > 0n ? (v.value * w.shares) / v.totalSupply : 0n;
  const outShares = w ? (w.shares * BigInt(pct)) / 100n : 0n;
  const out0 = v.totalSupply > 0n ? (held[0] * outShares) / v.totalSupply : 0n;
  const out1 = v.totalSupply > 0n ? (held[1] * outShares) / v.totalSupply : 0n;

  function fillMax() {
    if (!w || v.totalSupply === 0n) return;
    const room = v.capacity > v.totalSupply ? v.capacity - v.totalSupply : 0n;
    const roomIn = (held[inputSide] * room) / v.totalSupply;
    const other = inputSide === 0 ? 1 : 0;
    const balIn = inputSide === 0 ? w.balance0 : w.balance1;
    const balOther = other === 0 ? w.balance0 : w.balance1;
    const otherLimited = held[other] === 0n ? balIn : (((balOther * 10_000n) / 10_150n) * held[inputSide]) / held[other];
    let best = (balIn * 10_000n) / 10_150n;
    if (roomIn < best) best = (roomIn * 999n) / 1000n;
    if (otherLimited < best) best = otherLimited;
    setAmount(best > 0n ? formatUnits(best, 18).slice(0, 12) : "0");
  }

  async function mint() {
    if (!address) return;
    const ok = await tx.run(`Mint 10 ${sym0}`, { address: dep.addresses.token0, abi: erc20, functionName: "mint", args: [address, FAUCET] });
    if (ok) await tx.run(`Mint 10 ${sym1}`, { address: dep.addresses.token1, abi: erc20, functionName: "mint", args: [address, FAUCET] });
  }

  async function deposit() {
    if (!plan || !address) return;
    if (approve0) {
      await tx.run(`Approve ${sym0}`, { address: dep.addresses.token0, abi: erc20, functionName: "approve", args: [v.pool.vault, withSlip(plan.need0)] });
      return;
    }
    if (approve1) {
      await tx.run(`Approve ${sym1}`, { address: dep.addresses.token1, abi: erc20, functionName: "approve", args: [v.pool.vault, withSlip(plan.need1)] });
      return;
    }
    let max0 = plan.need0;
    let max1 = plan.need1;
    try {
      const quote = await client.simulateContract({ address: v.pool.vault, abi: scoredVaultAbi, functionName: "deposit", args: [plan.shares, maxUint256, maxUint256], account: address });
      max0 = withSlip(quote.result[0]);
      max1 = withSlip(quote.result[1]);
    } catch {
      // the guarded call below reports the reason
    }
    const ok = await tx.run("Deposit", { address: v.pool.vault, abi: vaultAbi, functionName: "deposit", args: [plan.shares, max0, max1] });
    if (ok) setAmount("");
  }

  async function withdraw() {
    if (!address || outShares === 0n) return;
    let min0 = 0n;
    let min1 = 0n;
    try {
      const quote = await client.simulateContract({ address: v.pool.vault, abi: scoredVaultAbi, functionName: "withdraw", args: [outShares, 0n, 0n], account: address });
      min0 = (quote.result[0] * (10_000n - SLIP_BPS)) / 10_000n;
      min1 = (quote.result[1] * (10_000n - SLIP_BPS)) / 10_000n;
    } catch {
      // the guarded call below reports the reason
    }
    await tx.run("Withdraw", { address: v.pool.vault, abi: vaultAbi, functionName: "withdraw", args: [outShares, min0, min1] });
  }

  let action: { label: string; onClick?: () => void; disabled?: boolean; testId: string };
  if (tab === "deposit") {
    if (!plan) action = { label: "Enter an amount", disabled: true, testId: "deposit-submit" };
    else if (!gate.open) action = { label: "Deposits are paused", disabled: true, testId: "deposit-submit" };
    else if (plan.overCap) action = { label: "Over the vault's capacity", disabled: true, testId: "deposit-submit" };
    else if (short0 || short1) action = { label: `Not enough ${short0 ? sym0 : sym1}`, disabled: true, testId: "deposit-submit" };
    else if (approve0) action = { label: `Approve ${sym0}`, onClick: deposit, testId: "deposit-submit" };
    else if (approve1) action = { label: `Approve ${sym1}`, onClick: deposit, testId: "deposit-submit" };
    else action = { label: "Deposit", onClick: deposit, testId: "deposit-submit" };
  } else {
    if (!w || w.shares === 0n) action = { label: "No shares to withdraw", disabled: true, testId: "withdraw-submit" };
    else action = { label: pct === 100 ? "Withdraw everything" : `Withdraw ${pct}%`, onClick: withdraw, testId: "withdraw-submit" };
  }

  return (
    <Panel className="lg:sticky lg:top-[92px]" padded={false}>
      <div className="px-5 pt-5 sm:px-6 sm:pt-6">
        <Segmented
          testId="panel-tabs"
          className="flex w-full"
          value={tab}
          onChange={(t) => {
            setTab(t);
            tx.reset();
          }}
          options={[
            { value: "deposit", label: "Deposit" },
            { value: "withdraw", label: "Withdraw" },
          ]}
        />
      </div>

      <div className="px-5 pb-5 pt-5 sm:px-6 sm:pb-6">
        {tab === "deposit" ? (
          <>
            <div className={cx("rounded-[20px] bg-sunken px-5 py-4 ring-1 ring-transparent transition-shadow", "focus-within:ring-accent")}>
              <div className="flex items-center justify-between text-[14px] font-medium text-fg-2">
                <span>You deposit</span>
                <div className="flex gap-1">
                  {([0, 1] as const).map((s) => (
                    <button
                      key={s}
                      type="button"
                      onClick={() => setSide(s)}
                      disabled={held[s] === 0n}
                      className={cx("rounded-full px-2.5 py-1 text-[13px] font-semibold", inputSide === s ? "bg-pill text-fg shadow-[0_1px_3px_rgb(10_11_13/0.12)]" : "text-fg-3 hover:text-fg-2")}
                    >
                      {s === 0 ? sym0 : sym1}
                    </button>
                  ))}
                </div>
              </div>
              <input
                data-testid="deposit-amount"
                inputMode="decimal"
                placeholder="0.00"
                value={amount}
                onChange={(e) => setAmount(cleanInput(e.target.value))}
                className="num mt-1.5 w-full bg-transparent text-[36px] font-medium tracking-[-0.025em] text-fg outline-none placeholder:text-fg-3 focus-visible:outline-none"
                aria-label={`Amount of ${inputSide === 0 ? sym0 : sym1} to deposit`}
              />
              <div className="mt-1 flex items-center justify-between gap-3 text-[13px] text-fg-2">
                <span className="num">
                  {w ? `Wallet ${compact(Number(formatUnits(inputSide === 0 ? w.balance0 : w.balance1, 18)))} ${inputSide === 0 ? sym0 : sym1}` : "Both tokens, in the vault's ratio"}
                </span>
                {w ? (
                  <button type="button" data-testid="deposit-max" onClick={fillMax} className="rounded-full bg-raised px-3 py-1 text-[12.5px] font-semibold text-fg hover:bg-line-strong">
                    Max
                  </button>
                ) : null}
              </div>
            </div>

            <div className="mt-3 divide-y divide-line">
              <Row label={`You also deposit, about`} testId="deposit-other">
                {plan ? `${tokenAmount(inputSide === 0 ? plan.need1 : plan.need0)} ${inputSide === 0 ? sym1 : sym0}` : "–"}
              </Row>
              <Row label="Shares minted">{plan ? compact(Number(plan.shares) / 1e18, 5) : "–"}</Row>
              <Row label="Vault capacity used">
                {percent(Math.min(ratio(v.totalSupply, v.capacity), 9.99), 1)}
                <span className="text-fg-3"> of {compact(Number(v.capacity) / 1e18)} shares</span>
              </Row>
              {w ? (
                <Row label="Approved for this vault">
                  {compact(Number(formatUnits(w.allowance0, 18)))} {sym0} · {compact(Number(formatUnits(w.allowance1, 18)))} {sym1}
                </Row>
              ) : null}
              <Row label="Limit on each token">1% over the quote</Row>
            </div>
            {!gate.open ? (
              <div className="mt-3">
                <Notice tone="neutral" testId="deposit-gate">{gate.reason}</Notice>
              </div>
            ) : null}
          </>
        ) : (
          <>
            <div className="rounded-[20px] bg-sunken px-5 py-4">
              <div className="text-[14px] font-medium text-fg-2">You withdraw</div>
              <div className="num mt-1.5 text-[36px] font-medium tracking-[-0.025em] text-fg" data-testid="withdraw-percent">
                {pct}%<span className="ml-2 text-[15px] text-fg-3">of your shares</span>
              </div>
              <input
                type="range"
                min={1}
                max={100}
                value={pct}
                onChange={(e) => setPct(Number(e.target.value))}
                className="mt-3 w-full"
                aria-label="Share of your position to withdraw"
              />
              <div className="mt-3 flex gap-2">
                {[25, 50, 75, 100].map((p) => (
                  <button
                    key={p}
                    type="button"
                    data-testid={`withdraw-${p}`}
                    onClick={() => setPct(p)}
                    className={cx("h-9 flex-1 rounded-full text-[13.5px] font-semibold transition-colors", pct === p ? "bg-accent text-white" : "bg-raised text-fg-2 hover:text-fg")}
                  >
                    {p === 100 ? "Max" : `${p}%`}
                  </button>
                ))}
              </div>
            </div>
            <div className="mt-3 divide-y divide-line">
              <Row label="You receive, about">
                {tokenAmount(out0)} {sym0} · {tokenAmount(out1)} {sym1}
              </Row>
              <Row label="Withdrawals">Always open, even if the hook fails</Row>
            </div>
          </>
        )}

        <div className="mt-5">
          {!isConnected ? (
            <ConnectButton.Custom>
              {({ openConnectModal }) => (
                <Button size="lg" onClick={openConnectModal} testId="panel-connect">
                  Connect wallet
                </Button>
              )}
            </ConnectButton.Custom>
          ) : wrongChain ? (
            <Button size="lg" onClick={() => switchChain({ chainId: expected.id })} disabled={switching} testId="panel-switch">
              {switching ? "Check your wallet" : `Switch to ${dep.network}`}
            </Button>
          ) : (
            <Button size="lg" onClick={action.onClick} disabled={action.disabled || tx.busy} testId={action.testId}>
              {tx.busy ? (tx.state.status === "wallet" ? "Confirm in your wallet" : tx.state.status === "pending" ? "Waiting for the block" : "Checking") : action.label}
            </Button>
          )}
          <TxStatus state={tx.state} onDismiss={tx.reset} />
        </div>

        {isConnected && !wrongChain && w ? (
          <div className="mt-6 border-t border-line pt-5">
            <div className="text-[14px] font-medium text-fg-2">Your position</div>
            <div className="num mt-1 text-[24px] font-medium tracking-[-0.02em] text-fg" data-testid="my-position">
              {tokenAmount(myValue)} <span className="text-fg-3">{sym1}</span>
            </div>
            <div className="num text-[13px] text-fg-2">
              {compact(Number(w.shares) / 1e18, 5)} shares, {percent(ratio(w.shares, v.totalSupply), 3)} of the vault
            </div>
            <div className="num mt-3 text-[13px] text-fg-2">
              Wallet {compact(Number(formatUnits(w.balance0, 18)))} {sym0} · {compact(Number(formatUnits(w.balance1, 18)))} {sym1}
              {w.eth === 0n ? <span className="text-warn"> · no ETH for gas</span> : null}
            </div>
            {tokens.data?.mintable ? (
              <button type="button" data-testid="mint-tokens" onClick={mint} disabled={tx.busy} className="mt-3 inline-flex h-9 items-center rounded-full bg-accent-soft px-4 text-[13.5px] font-semibold text-accent-ink transition-colors hover:bg-accent hover:text-white disabled:bg-raised disabled:text-fg-3">
                Mint 10 {sym0} and 10 {sym1} test tokens
              </button>
            ) : null}
          </div>
        ) : null}
      </div>
    </Panel>
  );
}
