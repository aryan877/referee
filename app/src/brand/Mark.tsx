import { useId } from "react";
import { R_HEIGHT, R_WIDTH, rPath } from "./glyph";

const PATH = rPath();

export function RGlyph({ size, className, solid }: { size?: number; className?: string; solid?: boolean }) {
  const id = useId();
  return (
    <svg width={size ? (size * R_WIDTH) / R_HEIGHT : undefined} height={size} viewBox={`0 0 ${R_WIDTH} ${R_HEIGHT}`} className={className} aria-hidden="true">
      {solid ? null : (
        <defs>
          <linearGradient id={id} x1="0" y1="0" x2="0.55" y2="1">
            <stop offset="0" stopColor="#3d7bff" />
            <stop offset="0.55" stopColor="#0052ff" />
            <stop offset="1" stopColor="#0039c7" />
          </linearGradient>
        </defs>
      )}
      <path d={PATH} fillRule="evenodd" fill={solid ? "currentColor" : `url(#${id})`} />
    </svg>
  );
}

export function Wordmark({ size = 26 }: { size?: number }) {
  return (
    <span className="inline-flex items-center gap-2.5">
      <RGlyph size={size} />
      <span className="text-[19px] font-semibold tracking-[-0.02em] text-fg">Referee</span>
    </span>
  );
}
