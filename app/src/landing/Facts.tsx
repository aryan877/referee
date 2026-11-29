import { cx } from "../lib/cx";

const RULES = [
  {
    figure: "20%",
    title: "Paid only for wins",
    text: "of a counted gain goes to the manager, vesting over 13 weeks. A race never pays more than the fees it earned.",
    tone: "text-fg",
  },
  {
    figure: "0.3195%",
    title: "Clawed back after a loss",
    text: "of the vault was paid on a live win, then taken back in full when the next race lost. Both are on chain.",
    tone: "text-loss",
  },
  {
    figure: "3%",
    title: "Fired for falling behind",
    text: "below its best record and the manager is fired for good. Anyone can park the vault, and withdrawals never stop.",
    tone: "text-fg",
  },
  {
    figure: "10×",
    title: "Grows only with a record",
    text: "its own seed is all a new manager can take in. Each pay share it earns and keeps opens room for a hundred more.",
    tone: "text-fg",
  },
];

export function Rules() {
  return (
    <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4" data-testid="rules">
      {RULES.map((r) => (
        <div key={r.title} className="flex flex-col rounded-[28px] bg-surface p-7 shadow-card">
          <div className="text-[15px] font-semibold text-fg">{r.title}</div>
          <div className={cx("num display mt-8 text-[46px] leading-none", r.tone)}>{r.figure}</div>
          <p className="mt-3 text-[14.5px] leading-[22px] text-fg-2">{r.text}</p>
        </div>
      ))}
    </div>
  );
}

const PROOF = [
  { figure: "760", text: "Foundry tests pass: unit, fuzz and invariant" },
  { figure: "342 / 342", text: "planted bugs caught by the mutation suite" },
  { figure: "6", text: "Halmos proofs on the deployed libraries" },
  { figure: "22", text: "contracts live and source-verified on Blockscout" },
];

export function Proof() {
  return (
    <div className="flex h-full flex-col rounded-[28px] bg-surface p-7 shadow-card sm:p-8" data-testid="proof">
      <div className="text-[15px] font-semibold text-fg">Checked before it went live</div>
      <div className="mt-1 text-[14px] text-fg-2">From the repository's test suites and the deployment. No outside audit yet.</div>
      <dl className="mt-8 grid flex-1 grid-cols-2 content-evenly gap-x-6 gap-y-8">
        {PROOF.map((p) => (
          <div key={p.text}>
            <dt className="num display text-[38px] leading-none text-fg">{p.figure}</dt>
            <dd className="mt-2.5 text-[14px] leading-[21px] text-fg-2">{p.text}</dd>
          </div>
        ))}
      </dl>
    </div>
  );
}
