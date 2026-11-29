import type { ReactNode } from "react";
import { PageTitle } from "../components/ui";
import { WashTest } from "../landing/Evidence";
import { Proof, Rules } from "../landing/Facts";
import { HookFlow } from "../landing/HookFlow";
import { MoneyCompare, StrategyBars } from "../landing/Money";
import { TwinRace } from "../landing/TwinRace";

const STEPS: [string, string][] = [
  ["Commit", "The curator names its new range first. Deposits pause until it moves or lapses, which means it missed its window."],
  ["Drawn window", "A block hash picks the block it may move in, 1 in 24 per block from 10 blocks after the commit, so it can't time the move."],
  ["Move", "Inside the 31-block window, once the price guards pass. The vault never trades, and the hook opens a race."],
  ["Race", "From the move to a fixed end: 10 minutes, 1 day or 7 days, set when the pool was created. Every swap credits both sides."],
  ["Close", "Anyone can close it. Both sides are marked at the average price over the race's last window, and the verdict goes on chain."],
  ["Pay or claw back", "A win pays 20% of the counted gain, vesting over 13 weeks. A loss claws back unvested pay. At 3% below its best, the curator is fired."],
];

function Block({ title, sub, children }: { title: string; sub?: ReactNode; children: ReactNode }) {
  return (
    <section>
      <h2 className="display max-w-[760px] text-[32px] leading-[1.1] text-fg sm:text-[40px]">{title}</h2>
      {sub ? <p className="mt-4 max-w-[720px] text-pretty text-[17px] leading-[27px] text-fg-2">{sub}</p> : null}
      <div className="mt-9">{children}</div>
    </section>
  );
}

export function HowPage() {
  return (
    <div data-testid="how-page">
      <PageTitle title="How Referee scores a move" eyebrow="How it works">
        A curator is the manager who moves a vault's Uniswap position from one price range to another. Referee races each move against the range
        it left, inside the pool, and the vault pays only for moves that beat it.
      </PageTitle>

      <div className="mt-20 space-y-28">
        <Block title="The twin" sub="When the curator moves, the hook keeps the range it left as a twin. The twin holds no money, and every swap in the pool credits both the same way.">
          <TwinRace />
        </Block>

        <Block title="One move, start to finish" sub="The curator can't pick its moment, and nobody needs its permission to close a race.">
          <ol className="grid gap-4 md:grid-cols-2 lg:grid-cols-3">
            {STEPS.map(([t, d]) => (
              <li key={t} className="rounded-[28px] bg-surface p-7 shadow-card">
                <div className="text-[17px] font-semibold text-fg">{t}</div>
                <p className="mt-2 text-[14.5px] leading-[22px] text-fg-2">{d}</p>
              </li>
            ))}
          </ol>
        </Block>

        <Block title="The verdict sets the pay" sub="ScoredVault, the reference vault, reads each verdict from the hook and pays from it.">
          <Rules />
        </Block>

        <Block
          title="Why it has to be a hook"
          sub="The twin holds no liquidity, so the pool owes it nothing. Every swap in a Referee pool runs the hook, whichever router sends it, so only the hook can credit the twin on every trade."
        >
          <HookFlow />
          <p className="mt-5 max-w-[860px] text-[14px] leading-[22px] text-fg-2">
            The hook sets no liquidity flags, so it cannot touch deposits or exits; the vault calls it only inside <span className="font-mono">try</span>{" "}
            during a withdrawal. Scoring adds about 20,400 gas to a swap with no race open and 66,400 with one race open.
          </p>
        </Block>

        <Block
          title="The wash test"
          sub="Wash trading is trading with yourself to fake volume. Over five months of replayed swaps, the wash wallet lost $678,562 to earn its curator $597 of net pay."
        >
          <div className="grid gap-4 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,1fr)]">
            <WashTest />
            <Proof />
          </div>
        </Block>

        <Block
          title="What it changes, in money"
          sub="Five months of real ETH/USDC swaps, 1 June to 31 October 2026, replayed through these contracts. No honest, washing, griefed or lazy curator came closer than 1.10% to the 3% firing line."
        >
          <div className="grid gap-4 lg:grid-cols-[minmax(0,560px)_minmax(0,1fr)]">
            <MoneyCompare />
            <div className="flex flex-col justify-center rounded-[32px] bg-surface p-7 shadow-card sm:p-9">
              <div className="text-[15px] font-semibold text-fg">Pay is a transfer</div>
              <p className="mt-3 text-[16px] leading-[26px] text-fg-2">
                Referee stops paying for moves that lose to the range they left. It does not make the moves better, so the honest manager's
                depositors are still behind doing nothing.
              </p>
              <p className="mt-4 text-[16px] leading-[26px] text-fg-2">
                The score compares a move with the range it left, not with holding. The same-width foresight manager was paid $669 while its
                depositors ended $22,787 behind.
              </p>
            </div>
          </div>
          <div className="mt-4">
            <StrategyBars />
          </div>
        </Block>
      </div>
    </div>
  );
}
