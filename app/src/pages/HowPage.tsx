import type { ReactNode } from "react";
import { PageTitle, Panel, SectionTitle } from "../components/ui";
import { Highlights, MoneyTable, WashTest } from "../landing/Evidence";
import { HookFlow } from "../landing/HookFlow";
import { TwinRace } from "../landing/TwinRace";

const STEPS: [string, string][] = [
  ["Commit", "The curator names its new range first. Deposits pause until it moves or lapses (misses its window)."],
  ["Drawn window", "A block hash picks the block it may move in, 1 in 24 per block from 10 blocks after the commit, so it can't time the move."],
  ["Move", "Inside the 31-block window, once the price guards pass. The vault never trades, and the hook opens a race."],
  ["Race", "From the move to a fixed end: 10 minutes, 1 day or 7 days, set when the pool was created."],
  ["Close", "Anyone can close it. Both sides are marked at the average price over the race's last window, and the verdict is written on chain."],
  ["Pay or claw back", "A win pays 20% of the counted gain, vesting over 13 weeks. A loss claws back unvested pay. At 3% below its best, the curator is fired."],
];

function Block({ title, sub, children }: { title: string; sub: string; children: ReactNode }) {
  return (
    <section>
      <h2 className="display text-[30px] leading-[36px] text-fg sm:text-[34px] sm:leading-[40px]">{title}</h2>
      <p className="mt-3 max-w-[780px] text-[16px] leading-[25px] text-fg-2">{sub}</p>
      <div className="mt-7">{children}</div>
    </section>
  );
}

export function HowPage() {
  return (
    <div className="max-w-[1120px]" data-testid="how-page">
      <PageTitle title="How it works">
        A curator is the manager who moves a vault's Uniswap position from one price range to another. It is usually paid a flat share of the
        fees, whatever its moves did. Referee races each move against the range it left, inside the pool, and pays only for moves that beat it.
      </PageTitle>

      <div className="mt-14 space-y-20">
        <Block title="The twin" sub="When the curator moves, the hook keeps the range it left as a twin. The twin holds no money, and every swap in the pool credits both the same way.">
          <TwinRace />
        </Block>

        <Panel>
          <SectionTitle title="One move, start to finish" sub="The curator can't pick its moment, and nobody needs its permission to close a race." />
          <dl className="grid gap-x-10 gap-y-5 text-[14.5px] leading-[22px] md:grid-cols-2 lg:grid-cols-3">
            {STEPS.map(([t, d]) => (
              <div key={t} className="border-t border-line pt-4">
                <dt className="text-[15.5px] font-semibold text-fg">{t}</dt>
                <dd className="mt-1 text-fg-2">{d}</dd>
              </div>
            ))}
          </dl>
        </Panel>

        <Block
          title="Why it has to be a hook"
          sub="The twin holds no liquidity, so the pool owes it nothing. Every swap in a Referee pool runs the hook, whichever router sends it, so only the hook can credit the twin on every trade. A router or an off-chain scorer would miss the trades sent elsewhere."
        >
          <HookFlow />
          <p className="mt-5 max-w-[860px] text-[14px] leading-[22px] text-fg-2">
            The hook sets no liquidity flags, so it cannot touch deposits or exits; the vault calls it only inside <span className="font-mono">try</span>{" "}
            during a withdrawal. Scoring adds about 20,400 gas to a swap with no race open and 66,400 with one race open.
          </p>
        </Block>

        <Block
          title="The wash test"
          sub="Wash trading is trading with yourself to fake volume. Here, forty wash swaps go through a range that holds only dust. Over five months of replayed swaps, the wash wallet lost $678,562 to earn its curator $597 of net pay."
        >
          <WashTest />
        </Block>

        <Block
          title="What it changes, in money"
          sub="Five months of real ETH/USDC swaps, 1 June to 31 October 2026, replayed through these contracts. No honest, washing, griefed or lazy curator came closer than 1.10% to the 3% firing line."
        >
          <Highlights />
          <div className="mt-4">
            <MoneyTable />
          </div>
        </Block>
      </div>
    </div>
  );
}
