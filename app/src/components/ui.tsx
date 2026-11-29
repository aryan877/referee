import type { ReactNode } from "react";
import { useApp } from "../lib/context";
import { shortAddress } from "../lib/format";
import type { VerdictKind } from "../lib/flags";
import { VERDICT_LABEL } from "../lib/flags";
import { cx } from "../lib/cx";
import { buttonClass, type ButtonSize, type ButtonVariant } from "./button";

export function Panel({ children, className, padded = true, testIdValue }: { children: ReactNode; className?: string; padded?: boolean; testIdValue?: string }) {
  return (
    <section
      data-testid={testIdValue}
      className={cx("rounded-[24px]", !className?.includes("bg-") && "bg-surface", !className?.includes("shadow-") && "shadow-card", padded && "p-6 sm:p-7", className)}
    >
      {children}
    </section>
  );
}

export function SectionTitle({ title, aside, sub }: { title: string; aside?: ReactNode; sub?: ReactNode }) {
  return (
    <div className="mb-5 flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between sm:gap-6">
      <div className="min-w-0">
        <h2 className="text-[20px] font-semibold leading-[28px] tracking-[-0.015em] text-fg">{title}</h2>
        {sub ? <p className="mt-1 text-[14.5px] leading-[22px] text-fg-2">{sub}</p> : null}
      </div>
      {aside ? <div className="shrink-0 sm:text-right">{aside}</div> : null}
    </div>
  );
}

export function PageTitle({ title, eyebrow, children, testId }: { title: ReactNode; eyebrow?: ReactNode; children?: ReactNode; testId?: string }) {
  return (
    <div className="max-w-[720px]">
      {eyebrow ? <div className="mb-5 flex items-center gap-2 text-[15px] font-semibold text-accent-ink">{eyebrow}</div> : null}
      <h1 className="display text-[40px] leading-[1.04] text-fg sm:text-[54px]" data-testid={testId}>
        {title}
      </h1>
      {children ? <div className="mt-5 text-pretty text-[18px] leading-[28px] text-fg-2">{children}</div> : null}
    </div>
  );
}

export function Stat({
  label,
  value,
  unit,
  sub,
  size = "md",
  testId,
  hint,
}: {
  label: string;
  value: ReactNode;
  unit?: string;
  sub?: ReactNode;
  size?: "md" | "lg";
  testId?: string;
  hint?: string;
}) {
  return (
    <div data-testid={testId} title={hint}>
      <div className="text-[14px] font-medium text-fg-2">{label}</div>
      <div
        className={cx(
          "num mt-1.5 font-medium tracking-[-0.025em] text-fg",
          size === "lg" ? "text-[40px] leading-[46px]" : "text-[22px] leading-[28px] sm:text-[28px] sm:leading-[34px]",
        )}
      >
        {value}
        {unit ? <span className="ml-1.5 font-normal text-fg-3">{unit}</span> : null}
      </div>
      {sub ? <div className="mt-1 text-[13.5px] leading-[20px] text-fg-2">{sub}</div> : null}
    </div>
  );
}

const verdictTone: Record<VerdictKind, string> = {
  win: "bg-win-soft text-win",
  "win-blocked": "bg-win-soft text-win",
  loss: "bg-loss-soft text-loss",
  nocall: "bg-nocall-soft text-nocall",
  lapse: "bg-raised text-fg-2",
};

export function VerdictTag({ kind, testId }: { kind: VerdictKind; testId?: string }) {
  return (
    <span data-testid={testId} className={cx("inline-flex h-7 items-center whitespace-nowrap rounded-full px-3 text-[13px] font-semibold", verdictTone[kind])}>
      {VERDICT_LABEL[kind]}
    </span>
  );
}

export type Tone = "neutral" | "accent" | "win" | "loss" | "warn";
const tones: Record<Tone, string> = {
  neutral: "bg-raised text-fg-2",
  accent: "bg-accent-soft text-accent-ink",
  win: "bg-win-soft text-win",
  loss: "bg-loss-soft text-loss",
  warn: "bg-warn-soft text-warn",
};

export function Tag({ children, tone = "neutral", testId }: { children: ReactNode; tone?: Tone; testId?: string }) {
  return (
    <span data-testid={testId} className={cx("inline-flex h-7 items-center whitespace-nowrap rounded-full px-3 text-[13px] font-semibold", tones[tone])}>
      {children}
    </span>
  );
}

export function Button({
  children,
  onClick,
  disabled,
  variant = "primary",
  size = "md",
  className,
  testId,
  type = "button",
}: {
  children: ReactNode;
  onClick?: () => void;
  disabled?: boolean;
  variant?: ButtonVariant;
  size?: ButtonSize;
  className?: string;
  testId?: string;
  type?: "button" | "submit";
}) {
  return (
    <button type={type} data-testid={testId} onClick={onClick} disabled={disabled} className={buttonClass(variant, size, className)}>
      {children}
    </button>
  );
}

export function Meter({ value, max = 1, tone = "accent", marker, label }: { value: number; max?: number; tone?: Tone; marker?: number; label?: string }) {
  const pct = Math.max(0, Math.min(1, max === 0 ? 0 : value / max));
  const fill = { neutral: "bg-fg-3", accent: "bg-accent", win: "bg-win", loss: "bg-loss", warn: "bg-warn" }[tone];
  return (
    <div className="relative h-1.5 w-full overflow-visible rounded-full bg-raised" role="meter" aria-valuenow={value} aria-valuemax={max} aria-label={label}>
      <div className={cx("h-full rounded-full transition-[width] duration-500", fill)} style={{ width: `${pct * 100}%` }} />
      {marker !== undefined ? <div className="absolute -top-1 h-3.5 w-px bg-fg-2" style={{ left: `${Math.min(1, marker / max) * 100}%` }} /> : null}
    </div>
  );
}

export function Skeleton({ className }: { className?: string }) {
  return <div className={cx("skeleton", className)} />;
}

export function Notice({ tone = "neutral", title, children, action, testId }: { tone?: Tone; title?: string; children?: ReactNode; action?: ReactNode; testId?: string }) {
  const bg = { neutral: "bg-raised", accent: "bg-accent-soft", win: "bg-win-soft", loss: "bg-loss-soft", warn: "bg-warn-soft" }[tone];
  return (
    <div data-testid={testId} className={cx("flex flex-wrap items-center justify-between gap-3 rounded-2xl px-4 py-3.5", bg)}>
      <div className="min-w-0 text-[14px] leading-[21px]">
        {title ? <div className="font-semibold text-fg">{title}</div> : null}
        {children ? <div className="text-fg-2">{children}</div> : null}
      </div>
      {action}
    </div>
  );
}

export function ExplorerLink({ kind, value, children, className }: { kind: "address" | "tx" | "block"; value: string; children?: ReactNode; className?: string }) {
  const { explorer } = useApp();
  const text = children ?? (kind === "block" ? value : shortAddress(value));
  if (!explorer) {
    return (
      <span className={cx("font-mono text-[13px] text-fg-2", className)} title={value}>
        {kind === "tx" ? `tx ${shortAddress(value)}` : text}
      </span>
    );
  }
  return (
    <a
      href={`${explorer}/${kind}/${value}`}
      target="_blank"
      rel="noreferrer noopener"
      className={cx("text-accent-ink underline-offset-[3px] hover:underline", className)}
    >
      {text}
    </a>
  );
}

export function Address({ value, label }: { value: string; label?: string }) {
  return (
    <ExplorerLink kind="address" value={value} className="font-mono text-[13px]">
      {label ?? shortAddress(value)}
    </ExplorerLink>
  );
}

export function Row({ label, children, testId }: { label: ReactNode; children: ReactNode; testId?: string }) {
  return (
    <div data-testid={testId} className="flex items-baseline justify-between gap-4 py-2.5 text-[14px]">
      <span className="text-fg-2">{label}</span>
      <span className="num text-right font-medium text-fg">{children}</span>
    </div>
  );
}

export function Segmented<T extends string>({ value, options, onChange, testId, className }: { value: T; options: { value: T; label: string }[]; onChange: (v: T) => void; testId?: string; className?: string }) {
  return (
    <div data-testid={testId} className={cx("inline-flex rounded-full bg-raised p-1", className)} role="tablist">
      {options.map((o) => (
        <button
          key={o.value}
          type="button"
          role="tab"
          aria-selected={value === o.value}
          onClick={() => onChange(o.value)}
          className={cx(
            "h-9 flex-1 whitespace-nowrap rounded-full px-4 text-[14px] font-semibold transition-colors",
            value === o.value ? "bg-pill text-fg shadow-[0_1px_3px_rgb(10_11_13/0.12)]" : "text-fg-2 hover:text-fg",
          )}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}

export function ErrorState({ title, error, onRetry }: { title: string; error: unknown; onRetry?: () => void }) {
  const message = (error instanceof Error ? error.message.split("\n")[0] : String(error)) ?? "";
  const limited = /429|rate|limit|too many/i.test(message);
  return (
    <Notice
      tone="loss"
      title={title}
      testId="error-state"
      action={
        onRetry ? (
          <Button variant="secondary" size="sm" onClick={onRetry}>
            Try again
          </Button>
        ) : undefined
      }
    >
      {limited ? "The public RPC is limiting requests. The page retries on its own, or you can try again now." : message}
    </Notice>
  );
}

export function Empty({ title, children }: { title: string; children?: ReactNode }) {
  return (
    <div className="rounded-2xl bg-sunken px-5 py-9 text-center">
      <div className="text-[15.5px] font-semibold text-fg">{title}</div>
      {children ? <div className="mx-auto mt-1.5 max-w-md text-[14px] leading-[21px] text-fg-2">{children}</div> : null}
    </div>
  );
}
