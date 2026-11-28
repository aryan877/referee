import type { TxState } from "../hooks/useTx";
import { ExplorerLink } from "./ui";
import { cx } from "../lib/cx";

export function TxStatus({ state, onDismiss, testId = "tx-status" }: { state: TxState; onDismiss?: () => void; testId?: string }) {
  if (state.status === "idle") return null;
  const tone =
    state.status === "confirmed"
      ? "border-win/30 bg-win-soft"
      : state.status === "failed"
        ? "border-loss/30 bg-loss-soft"
        : "border-line bg-raised";
  const title = {
    checking: `${state.label}: checking the transaction`,
    wallet: `${state.label}: confirm in your wallet`,
    pending: `${state.label}: waiting for the block`,
    confirmed: `${state.label}: confirmed`,
    failed: `${state.label}: not sent`,
  }[state.status];
  return (
    <div data-testid={testId} data-status={state.status} className={cx("mt-3 rounded-xl border px-4 py-3 text-[14px] leading-[21px]", tone)} role="status" aria-live="polite">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <div className={cx("font-medium", state.status === "confirmed" ? "text-win" : state.status === "failed" ? "text-loss" : "text-fg")}>
            {state.status === "failed" && state.hash ? `${state.label}: failed` : title}
          </div>
          {state.status === "failed" ? <div className="mt-0.5 text-fg-2">{state.message}</div> : null}
          {state.status === "confirmed" ? (
            <div className="mt-0.5 text-fg-2">
              In block <span className="num">{state.block.toString()}</span>.{" "}
              <ExplorerLink kind="tx" value={state.hash}>View transaction</ExplorerLink>
            </div>
          ) : null}
          {state.status === "pending" ? (
            <div className="mt-0.5 text-fg-2">
              Sent. <ExplorerLink kind="tx" value={state.hash}>View transaction</ExplorerLink>
            </div>
          ) : null}
          {state.status === "failed" && state.hash ? (
            <div className="mt-0.5">
              <ExplorerLink kind="tx" value={state.hash}>View transaction</ExplorerLink>
            </div>
          ) : null}
        </div>
        {(state.status === "confirmed" || state.status === "failed") && onDismiss ? (
          <button type="button" onClick={onDismiss} className="shrink-0 text-[13px] text-fg-2 hover:text-fg">
            Dismiss
          </button>
        ) : null}
      </div>
    </div>
  );
}
