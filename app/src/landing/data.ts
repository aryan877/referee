export const SEPOLIA_EXPLORER = "https://unichain-sepolia.blockscout.com";

export type MoneyRow = {
  curator: string;
  record: string;
  depositor: number;
  flat: number;
  par: number;
  referee: number;
};

export const MONEY: MoneyRow[] = [
  { curator: "Does nothing", record: "0 / 0 / 0", depositor: 0, flat: 12_084, par: 9_175, referee: 0 },
  { curator: "Honest re-centre", record: "12.6 / 7.5 / 0.9", depositor: -129_188, flat: 35_935, par: 33_027, referee: 723 },
  { curator: "Moves every 2 days", record: "36.0 / 38.0 / 1.0", depositor: -109_649, flat: 37_577, par: 34_669, referee: 0 },
  { curator: "Wash, second wallet", record: "12.9 / 6.9 / 1.1", depositor: -105_454, flat: 41_280, par: 37_618, referee: 597 },
  { curator: "Griefer, flash LP in the twin", record: "7.8 / 11.6 / 1.2", depositor: -41_986, flat: 55_133, par: 50_803, referee: 2 },
  { curator: "Perfect foresight, same width", record: "8.0 / 2.0 / 1.0", depositor: -22_787, flat: 37_118, par: 34_210, referee: 669 },
  { curator: "Perfect foresight, tightest range", record: "79.6 / 62.8 / 8.6", depositor: 34_093, flat: 107_535, par: 104_627, referee: 11_112 },
];

export const HOOK_FLAGS: [string, string, string][] = [
  ["beforeSwap", "Reads price, fee growth and the watched positions before every swap, from any router.", "A vault runs only on its own transactions, so it never sees someone else's swap as it happens."],
  ["afterSwap", "Credits the real position and the twin from the fee that swap paid.", "The twin holds no liquidity, so the pool owes it nothing. Crediting it takes code inside the swap."],
  ["afterInitialize", "Binds the pool to its vault's race length and mark window.", "A vault cannot set a rule the pool applies to every later swap."],
  ["beforeDonate", "Refuses donations, so fees during a race come only from swaps both sides are credited on.", "A vault cannot stop someone donating to its pool."],
];

export type Outcome = {
  title: string;
  vault: string;
  verdict: "win" | "loss" | "nocall" | "lapse" | "fired" | "redraw" | "unpaid";
  line: string;
  txs: { label: string; hash: string }[];
};

export const OUTCOMES: Outcome[] = [
  {
    title: "Paid win",
    vault: "scenario",
    verdict: "win",
    line: "The move beat the twin's stricter credit. The vault paid its curator 0.3195% of the vault, vesting over 13 weeks.",
    txs: [
      { label: "Race closed, a win", hash: "0xa16df7a8f2728ef9ed37cbdd4067ffbe00ec2eaaa353b057c4a76209aa6f836b" },
      { label: "Pay accrued", hash: "0x0c3f649268472da909d808e346e94976c97371128fb1e075902489d618e067ff" },
    ],
  },
  {
    title: "Loss, pay clawed back",
    vault: "scenario",
    verdict: "loss",
    line: "The next move fell below the twin's fair share. The same 0.3195% came back out of unvested pay.",
    txs: [
      { label: "Race closed, a loss", hash: "0x9ecb5fe25c9b7735a1da01654d1ba3687cebff660e8d3035077c6e556464f2da" },
      { label: "Pay clawed back", hash: "0x8d17cdc6a29911d301fe88cdd1eaef21dd2dd9c0d6f0d6c55f31d96b7fc4e1fe" },
    ],
  },
  {
    title: "No call",
    vault: "scenario",
    verdict: "nocall",
    line: "Landed between the twin's two credits. Nothing paid, nothing clawed back.",
    txs: [{ label: "Race closed", hash: "0x595be8db543fa189a84580eec4309e4ca91cde62f275b32b120e7c03e07f5afe" }],
  },
  {
    title: "Window refused, re-drawn, moved",
    vault: "scenario",
    verdict: "redraw",
    line: "A pushed price kept every block of the drawn window shut. redraw() drew a fresh window, and the commit moved in it.",
    txs: [
      { label: "redraw()", hash: "0xc1b955a5d2f2d9fd36b2f5ed645f841cbba58d3c6ef409b2bf557b105effe4ee" },
      { label: "Moved", hash: "0x35d3dc454dba8a6244aad579d9ba4717d8d93efe91d9d37fa22c9fbf0dd04c4e" },
    ],
  },
  {
    title: "Lapse",
    vault: "lazy",
    verdict: "lapse",
    line: "The curator committed and never moved. The race scored the range it kept, and a lapse never counts as a gain.",
    txs: [
      { label: "lapse()", hash: "0xc1bf3f303c35013d87b4ffd6d79c138c01537f08ee18ec91f8b55544df7fc920" },
      { label: "Lapse race closed", hash: "0x9d8ed83765e5d5b877b2c4075d1fa1b92d2c270bc6917877be29d5e67db3a051" },
    ],
  },
  {
    title: "Reckless curator fired",
    vault: "reckless",
    verdict: "fired",
    line: "Four losses put its record 3% below its best. A stranger's fire() parked the vault, and the depositor withdrew.",
    txs: [
      { label: "Fourth loss", hash: "0x585a25b5b4464f1dc2dfb3fba6c21aa56f66b9e665cac766ac0fe712937094b5" },
      { label: "fire()", hash: "0xf24780b4a676ef1170046f347766a30bb6b1d1c3f90c45630c6ff80001152967" },
      { label: "Withdrawal", hash: "0x3f64ed1d9293a52d699aab5873c314c85d7be70cb5021db216b78935b94df7da" },
    ],
  },
  {
    title: "Outside NFT scored, unpaid",
    vault: "book",
    verdict: "unpaid",
    line: "An ordinary LP's PositionManager NFT, raced the same way. Scored a win, flagged unpaid: nothing moves on it.",
    txs: [{ label: "Race closed, a win", hash: "0x1ffd02543690b79a859ca4ae2127e039869b6727f172bcd04a2d20758bed5e12" }],
  },
];
