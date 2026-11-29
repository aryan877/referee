import { useId } from "react";
import { R_HEIGHT, R_WIDTH, rPath } from "./glyph";
import { wordmark } from "./wordmark";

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

const WORD = wordmark();

export function Wordmark({ height = 22, className }: { height?: number; className?: string }) {
  return (
    <svg
      height={height}
      width={(height * WORD.width) / WORD.height}
      viewBox={`0 0 ${WORD.width.toFixed(2)} ${WORD.height.toFixed(2)}`}
      className={className ?? "text-fg"}
      role="img"
      aria-label="Referee"
    >
      <path d={WORD.r} fillRule="evenodd" fill="currentColor" />
      <path d={WORD.rest} fill="currentColor" />
    </svg>
  );
}
