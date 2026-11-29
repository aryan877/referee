import { cx } from "../lib/cx";

const buttonVariant = {
  primary: "bg-accent text-on-accent hover:bg-accent-hover active:bg-accent-hover disabled:bg-raised disabled:text-fg-3",
  secondary: "bg-raised text-fg hover:bg-line-strong disabled:text-fg-3",
  danger: "bg-loss text-white hover:brightness-110 disabled:bg-raised disabled:text-fg-3",
  ghost: "text-fg-2 hover:bg-raised hover:text-fg disabled:text-fg-3",
  inverse: "bg-inverse text-on-inverse hover:opacity-90",
} as const;

const buttonSize = {
  sm: "h-9 px-4 text-[14px]",
  md: "h-11 px-5 text-[15px]",
  lg: "h-14 px-6 text-[16px] w-full",
  xl: "h-14 px-7 text-[16.5px]",
} as const;

export type ButtonVariant = keyof typeof buttonVariant;
export type ButtonSize = keyof typeof buttonSize;

export function buttonClass(variant: ButtonVariant = "primary", size: ButtonSize = "md", className?: string) {
  return cx(
    "inline-flex select-none items-center justify-center gap-2 whitespace-nowrap rounded-full font-semibold tracking-[-0.005em] transition-[background-color,color,opacity,filter] duration-150 disabled:cursor-not-allowed",
    buttonVariant[variant],
    buttonSize[size],
    className,
  );
}
