import { Panel, SectionTitle } from "../components/ui";
import { integer } from "../lib/format";

function TwinDiagram() {
  const ticks = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
  return (
    <svg viewBox="0 0 760 250" className="h-auto w-full" role="img" aria-label="The twin: the range the curator left, held with no money and credited on the same swaps as the real position">
      <line x1="40" x2="720" y1="200" y2="200" className="stroke-line-strong" />
      {ticks.map((t) => (
        <line key={t} x1={40 + t * 68} x2={40 + t * 68} y1="196" y2="204" className="stroke-line-strong" />
      ))}
      <text x="40" y="228" className="fill-fg-3 text-[13px]">lower price</text>
      <text x="720" y="228" textAnchor="end" className="fill-fg-3 text-[13px]">higher price</text>

      <rect x="108" y="128" width="272" height="34" rx="6" className="fill-twin" opacity="0.35" />
      <rect x="108" y="128" width="272" height="34" rx="6" fill="none" className="stroke-twin" strokeDasharray="5 4" />
      <text x="244" y="150" textAnchor="middle" className="fill-fg text-[14px]">Twin: the range it left, no money</text>

      <rect x="312" y="72" width="300" height="34" rx="6" className="fill-accent" />
      <text x="462" y="94" textAnchor="middle" fill="white" className="text-[14px]">Real position: the new range, funded</text>

      <line x1="430" x2="430" y1="40" y2="200" className="stroke-fg" strokeWidth="1.5" />
      <text x="436" y="52" className="fill-fg-2 text-[13px]">pool price</text>

      <path d="M520 30 C 560 30, 600 50, 600 66" fill="none" className="stroke-fg-3" strokeWidth="1.25" />
      <text x="514" y="26" textAnchor="end" className="fill-fg-2 text-[13px]">every swap credits both, step by step</text>
      <path d="M250 112 C 250 60, 380 26, 506 26" fill="none" className="stroke-fg-3" strokeWidth="1.25" strokeDasharray="3 3" />
    </svg>
  );
}

function Bars({ rows, max, unit }: { rows: { label: string; value: number; tone: "accent" | "twin" | "loss" | "win" }[]; max: number; unit: string }) {
  const fill = { accent: "bg-accent", twin: "bg-twin", loss: "bg-loss", win: "bg-win" };
  return (
    <div className="space-y-3">
      {rows.map((r) => (
        <div key={r.label} className="text-[14px]">
          <div className="flex items-baseline justify-between gap-3">
            <span className="text-fg-2">{r.label}</span>
            <span className="num text-fg">
              {unit}
              {integer(r.value)}
            </span>
          </div>
          <div className="mt-1.5 h-2 rounded bg-raised">
            <div className={`h-2 rounded ${fill[r.tone]}`} style={{ width: `${Math.max(r.value > 0 ? 0.8 : 0, (r.value / max) * 100)}%` }} />
          </div>
        </div>
      ))}
    </div>
  );
}

const MONEY = [
  { curator: "Does nothing", flat: 12_084, par: 9_175, referee: 0, depositor: 0 },
  { curator: "Honest re-centre", flat: 35_935, par: 33_027, referee: 723, depositor: -129_188 },
  { curator: "Perfect foresight", flat: 107_535, par: 104_627, referee: 11_112, depositor: 34_093 },
];

const HOOK = [
  ["beforeSwap", "Reads price, fee growth and the watched positions before every swap, from any router.", "A vault only sees its own transactions."],
  ["afterSwap", "Credits the real position and the twin from the fee that swap paid.", "The twin holds no liquidity, so the pool owes it nothing."],
  ["afterInitialize", "Binds the pool to its vault's race length and mark window.", "A vault cannot set a rule the pool applies to every later swap."],
  ["beforeDonate", "Refuses donations, so fees during a race come only from swaps both sides are credited on.", "A vault cannot stop someone donating to its pool."],
];

export function HowPage() {
  return (
    <div className="max-w-[1040px]" data-testid="how-page">
      <h1 className="text-[44px] font-light leading-[52px] tracking-[-0.025em] text-fg">How it works</h1>
      <p className="mt-3 max-w-[760px] text-[17px] leading-[27px] text-fg-2">
        A curator moves a vault's Uniswap position from one range to another, and is usually paid a flat share of the fees whatever its
        moves did. Referee scores each move against the range it left, inside the pool, and pays only for moves that beat it.
      </p>

      <div className="mt-10 space-y-6">
        <Panel>
          <SectionTitle title="The twin" sub="When the curator moves, the hook keeps a copy of the range it left. The copy holds no money." />
          <TwinDiagram />
          <div className="mt-4 grid gap-5 text-[14.5px] leading-[22px] text-fg-2 md:grid-cols-3">
            <p>
              <span className="font-medium text-fg">Matched at the move.</span> The twin starts at the same value as the real position, at the
              move's price.
            </p>
            <p>
              <span className="font-medium text-fg">Same swaps.</span> Every swap credits both, step by step, as a real LP holding that range
              would be paid. A test matches the twin to a real LP in a hookless pool, to the wei.
            </p>
            <p>
              <span className="font-medium text-fg">Scored at the end.</span> Beat the twin's stricter credit: a win. Fall below its fair share:
              a loss. In between: no call.
            </p>
          </div>
        </Panel>

        <Panel>
          <SectionTitle title="One move" sub="The curator cannot pick its moment, and anyone can close a race when it ends." />
          <dl className="grid gap-x-8 gap-y-4 text-[14.5px] leading-[22px] md:grid-cols-2">
            {[
              ["Commit", "The curator names its range first. Deposits pause until it moves or lapses."],
              ["Drawn window", "A block hash draws the block it may move in: 1 in 24 per block, from 10 blocks after the commit."],
              ["Move", "Inside the 31-block window, after price guards pass. The vault never trades; the hook opens a race."],
              ["Race", "From the move to a fixed end: 10 minutes, 1 day or 7 days, set when the pool was created."],
              ["Close", "Both sides are marked at the average price over the race's last window. The verdict is written on chain."],
              ["Pay or claw back", "20% of a counted gain, vesting over 13 weeks. A loss claws back unvested pay. At 3% below its best, the curator is fired."],
            ].map(([t, d]) => (
              <div key={t} className="border-t border-line pt-3">
                <dt className="font-medium text-fg">{t}</dt>
                <dd className="mt-0.5 text-fg-2">{d}</dd>
              </div>
            ))}
          </dl>
        </Panel>

        <Panel>
          <SectionTitle title="The wash test" sub="Forty wash swaps through a range that holds only dust. Same swaps, two ways to keep score." />
          <div className="grid gap-6 md:grid-cols-2">
            <div className="rounded-xl bg-raised/60 p-5">
              <div className="text-[14px] text-fg-2">A shadow priced as fee growth times its liquidity</div>
              <div className="num mt-2 text-[44px] font-light leading-none text-loss">
                122<span className="text-[24px] text-fg-3">×</span>
              </div>
              <div className="mt-2 text-[14px] text-fg-2">what the wash actually paid in fees. The washer manufactures a score.</div>
            </div>
            <div className="rounded-xl bg-raised/60 p-5">
              <div className="text-[14px] text-fg-2">Referee's twin, credited step by step</div>
              <div className="num mt-2 text-[44px] font-light leading-none text-win">0</div>
              <div className="mt-2 text-[14px] text-fg-2">trade credit. Each step's stricter credit is capped at 1.5 times its share, and the race counts no gain.</div>
            </div>
          </div>
          <p className="mt-4 text-[13.5px] text-fg-3">
            From the test pair <span className="font-mono">test_naiveShadow_inflatedByWash</span> and{" "}
            <span className="font-mono">test_twin_unmovedBySameWash</span>. Over five months of replayed swaps, the wash wallet lost $678,562 to earn
            its curator $597 of net pay.
          </p>
        </Panel>

        <Panel>
          <SectionTitle title="Why it has to be a hook" sub="Every swap in a Referee pool runs the hook, whichever router sends it. A router or an off-chain scorer would miss trades sent elsewhere." />
          <div className="overflow-x-auto">
            <table className="w-full min-w-[640px] text-left text-[14.5px] leading-[22px]">
              <thead>
                <tr className="border-b border-line text-[13px] text-fg-2">
                  <th className="py-2.5 pr-4 font-normal">Hook flag</th>
                  <th className="py-2.5 pr-4 font-normal">What Referee does with it</th>
                  <th className="py-2.5 font-normal">What a vault alone could not do</th>
                </tr>
              </thead>
              <tbody>
                {HOOK.map(([flag, does, cannot]) => (
                  <tr key={flag} className="border-b border-line last:border-0">
                    <td className="py-3 pr-4 font-mono text-[13.5px] text-fg">{flag}</td>
                    <td className="py-3 pr-4 text-fg">{does}</td>
                    <td className="py-3 text-fg-2">{cannot}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <p className="mt-4 text-[14px] text-fg-2">
            The hook sets no liquidity flags, so it cannot touch deposits or exits; the vault calls it only inside <span className="font-mono">try</span> during a
            withdrawal. Scoring adds about 20,400 gas to a swap with no race open and 66,400 with one race open.
          </p>
        </Panel>

        <Panel>
          <SectionTitle
            title="What it changes, in money"
            sub="Five months of real ETH/USDC swaps, 1 June to 31 October 2026, replayed through these contracts with other liquidity 10 times the vault. A depositor who does nothing ends at $1,122,052."
          />
          <div className="grid gap-8 md:grid-cols-3">
            {MONEY.map((m) => (
              <div key={m.curator}>
                <div className="text-[15px] font-medium text-fg">{m.curator}</div>
                <div className="num mt-0.5 text-[13.5px] text-fg-2">
                  Depositor against doing nothing {m.depositor > 0 ? "+" : m.depositor < 0 ? "−" : ""}${integer(Math.abs(m.depositor))}
                </div>
                <div className="mt-4">
                  <Bars
                    max={107_535}
                    unit="$"
                    rows={[
                      { label: "Flat 20% of fees", value: m.flat, tone: "twin" },
                      { label: "20% above full range", value: m.par, tone: "twin" },
                      { label: "Referee paid", value: m.referee, tone: "accent" },
                    ]}
                  />
                </div>
              </div>
            ))}
          </div>
          <p className="mt-6 text-[14px] leading-[22px] text-fg-2">
            For re-centring that did not beat holding, a flat fee takes $35,935 and Referee $723: its depositors keep $35,212 more. The
            perfect-foresight curator, whose moves left depositors $34,093 ahead, was paid $11,112. No honest, washing, griefed or lazy curator
            came closer than 1.10% to the 3% firing line. Pay is a transfer: Referee stops paying for moves that did not help, it does not undo them.
          </p>
        </Panel>
      </div>
    </div>
  );
}
