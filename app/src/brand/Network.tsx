import { useApp } from "../lib/context";
import { cx } from "../lib/cx";

const ICONS: Record<number, string> = {
  130: "/brand/unichain-mainnet.svg",
  1301: "/brand/unichain-testnet.svg",
};

export function NetworkIcon({ size = 18, className }: { size?: number; className?: string }) {
  const { dep } = useApp();
  const src = ICONS[dep.chain_id];
  if (!src) return null;
  return <img src={src} width={size} height={size} alt="" aria-hidden="true" className={cx("shrink-0 rounded-[22%]", className)} data-testid="network-icon" />;
}

export function NetworkBadge({ prefix, className }: { prefix?: string; className?: string }) {
  const { dep } = useApp();
  return (
    <span className={cx("inline-flex h-9 items-center gap-2 rounded-full bg-raised pl-1.5 pr-3.5 text-[14px] font-semibold text-fg", className)}>
      <NetworkIcon size={24} className="rounded-full" />
      {prefix ? `${prefix} ` : ""}
      {dep.network}
    </span>
  );
}
