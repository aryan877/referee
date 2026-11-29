import { HOOK_FLAGS } from "./data";

const SOURCES = ["Uniswap's router", "An aggregator", "Any contract"];

function Wires({ from, to }: { from: number[]; to: number[] }) {
  return (
    <svg width="72" height="216" viewBox="0 0 72 216" className="hidden shrink-0 lg:block" aria-hidden="true">
      {from.map((y0) =>
        to.map((y1) => (
          <g key={`${y0}-${y1}`}>
            <path d={`M0 ${y0} C36 ${y0} 36 ${y1} 72 ${y1}`} fill="none" className="stroke-line-strong" strokeWidth="1.5" />
            <path d={`M0 ${y0} C36 ${y0} 36 ${y1} 72 ${y1}`} fill="none" className="flow-dash stroke-accent-ink" strokeWidth="1.5" />
          </g>
        )),
      )}
    </svg>
  );
}

export function HookFlow({ table = true }: { table?: boolean }) {
  return (
    <div className="rounded-[28px] bg-surface p-6 shadow-card sm:p-8" data-testid="hook-flow">
      <div className="flex flex-col items-stretch gap-4 lg:flex-row lg:items-center lg:gap-0">
        <div className="grid gap-3 lg:w-[200px]">
          {SOURCES.map((s) => (
            <div key={s} className="flex h-16 items-center rounded-2xl bg-raised px-5 text-[15px] font-semibold text-fg">
              {s}
            </div>
          ))}
        </div>
        <Wires from={[32, 108, 184]} to={[108]} />
        <div className="flex-1 rounded-[22px] bg-[#0a0b0d] p-5 text-white dark:bg-raised">
          <div className="text-[13px] font-semibold uppercase tracking-[0.06em] opacity-60">PoolManager.swap</div>
          <div className="mt-3 grid gap-2">
            <div className="rounded-xl bg-white/10 px-4 py-3">
              <div className="font-mono text-[14px] font-semibold">beforeSwap</div>
              <div className="mt-0.5 text-[13.5px] opacity-75">Reads price, fee growth and positions</div>
            </div>
            <div className="px-4 py-1 text-[13.5px] opacity-60">The swap runs</div>
            <div className="rounded-xl bg-accent px-4 py-3 text-white">
              <div className="font-mono text-[14px] font-semibold">afterSwap</div>
              <div className="mt-0.5 text-[13.5px] opacity-90">Credits the real position and the twin</div>
            </div>
          </div>
        </div>
        <Wires from={[108]} to={[54, 162]} />
        <div className="grid gap-3 lg:w-[220px]">
          <div className="flex h-[96px] flex-col justify-center rounded-2xl bg-accent-soft px-5">
            <div className="text-[15px] font-semibold text-accent-ink">Real position</div>
            <div className="mt-0.5 text-[13.5px] text-fg-2">Paid by the pool</div>
          </div>
          <div className="flex h-[96px] flex-col justify-center rounded-2xl bg-raised px-5">
            <div className="text-[15px] font-semibold text-fg">Twin</div>
            <div className="mt-0.5 text-[13.5px] text-fg-2">Credited by the hook, holds nothing</div>
          </div>
        </div>
      </div>

      {table ? (
      <div className="mt-8 overflow-x-auto">
        <table className="w-full min-w-[680px] text-left text-[14.5px] leading-[22px]">
          <thead>
            <tr className="border-b border-line text-[13px] text-fg-2">
              <th className="py-3 pr-6 font-medium">Hook flag</th>
              <th className="py-3 pr-6 font-medium">What Referee does with it</th>
              <th className="py-3 font-medium">What a vault alone could not do</th>
            </tr>
          </thead>
          <tbody>
            {HOOK_FLAGS.map(([flag, does, cannot]) => (
              <tr key={flag} className="border-b border-line last:border-0">
                <td className="py-4 pr-6 align-top font-mono text-[14px] font-semibold text-fg">{flag}</td>
                <td className="py-4 pr-6 align-top text-fg">{does}</td>
                <td className="py-4 align-top text-fg-2">{cannot}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      ) : null}
    </div>
  );
}
