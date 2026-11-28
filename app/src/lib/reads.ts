import { encodeAbiParameters, keccak256, type Address, type Hex, type PublicClient } from "viem";
import { mockErc20Abi, poolManagerAbi, positionAdapterAbi, refereeHookAbi, refereeLensAbi, scoredVaultAbi, vaultPlannerAbi } from "../abi";
import type { Deployment, PoolEntry } from "./deployment";
import { F } from "./flags";
import { decodeSlot0, type Range } from "./math";

const POOL_NAMESPACE = 0x726566657265652e706f6f6cn;
const SEATS_WORD = 40n;
const SEAT_STRIDE = 16n;
const SEAT_IDLE_WORD = 2n;

const multicall3Abi = [
  {
    type: "function",
    name: "getCurrentBlockTimestamp",
    stateMutability: "view",
    inputs: [],
    outputs: [{ name: "timestamp", type: "uint256" }],
  },
] as const;

export type Commitment = { at: number; nonce: number; lowerOffset: number; upperOffset: number; state: number; full: boolean };
export type Window = { pending: boolean; open: boolean; drawnBlock: number; lapseBlock: number };
export type RaceView = {
  start: number;
  end: number;
  markStart: number;
  flags: number;
  nTwin: number;
  twinTicks: readonly number[];
  twinL: readonly bigint[];
  valueOpen: bigint;
  twinShare: number;
  centre: number;
  open: boolean;
};
export type SeatView = {
  owner: Address;
  nPos: number;
  kept: number;
  enrolBlock: number;
  ticks: readonly number[];
  liquidity: readonly bigint[];
  viaPositionManager: boolean;
};

export type VaultStatus = "Racing" | "Waiting" | "Fired";

export type VaultSummary = {
  pool: PoolEntry;
  totalSupply: bigint;
  capacity: bigint;
  drawdown: number;
  fired: boolean;
  parked: boolean;
  commitment: Commitment;
  window: Window;
  commitPending: boolean;
  curator: Address;
  payKept: bigint;
  escrow: bigint;
  curatorShares: bigint;
  idle0: bigint;
  idle1: bigint;
  ranges: Range[];
  race: RaceView;
  seat: SeatView;
  cardCount: number;
  series: { cum: number; mark: number };
  sqrtPrice: bigint;
  tick: number;
  value: bigint;
  status: VaultStatus;
};

export function poolSlot(poolId: Hex): bigint {
  return BigInt(keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "uint256" }], [poolId, POOL_NAMESPACE])));
}

export function seatIdleSlot(poolId: Hex, seat: number): Hex {
  const slot = poolSlot(poolId) + SEATS_WORD + BigInt(seat) * SEAT_STRIDE + SEAT_IDLE_WORD;
  return `0x${slot.toString(16).padStart(64, "0")}` as Hex;
}

function toRace(r: {
  start: bigint;
  end: bigint;
  markStart: bigint;
  flags: bigint;
  nTwin: bigint;
  twinTicks: readonly number[];
  twinL: readonly bigint[];
  valueOpen: bigint;
  twinShare: bigint;
  centre: number;
}): RaceView {
  const flags = Number(r.flags);
  return {
    start: Number(r.start),
    end: Number(r.end),
    markStart: Number(r.markStart),
    flags,
    nTwin: Number(r.nTwin),
    twinTicks: r.twinTicks,
    twinL: r.twinL,
    valueOpen: r.valueOpen,
    twinShare: Number(r.twinShare),
    centre: r.centre,
    open: (flags & F.OPEN) !== 0,
  };
}

function toSeat(s: {
  owner: Address;
  nPos: bigint;
  kept: bigint;
  enrolBlock: bigint;
  ticks: readonly number[];
  liquidity: readonly bigint[];
  viaPositionManager: boolean;
}): SeatView {
  return {
    owner: s.owner,
    nPos: Number(s.nPos),
    kept: Number(s.kept),
    enrolBlock: Number(s.enrolBlock),
    ticks: s.ticks,
    liquidity: s.liquidity,
    viaPositionManager: s.viaPositionManager,
  };
}

export async function readVaultSummaries(client: PublicClient, dep: Deployment): Promise<VaultSummary[]> {
  const { lens, manager, planner } = dep.addresses;
  const perVault = (p: PoolEntry) => {
    const v = { address: p.vault, abi: scoredVaultAbi } as const;
    return [
      { ...v, functionName: "totalSupply" },
      { ...v, functionName: "capacity" },
      { ...v, functionName: "drawdown" },
      { ...v, functionName: "parked" },
      { ...v, functionName: "commitment" },
      { ...v, functionName: "window" },
      { ...v, functionName: "curator" },
      { ...v, functionName: "payKept" },
      { ...v, functionName: "idle0" },
      { ...v, functionName: "idle1" },
      { ...v, functionName: "position", args: [0n] },
      { ...v, functionName: "position", args: [1n] },
      { ...v, functionName: "commitPending" },
      { ...v, functionName: "balanceOf", args: [p.vault] },
      { address: lens, abi: refereeLensAbi, functionName: "race", args: [p.pool_id, 0n] },
      { address: lens, abi: refereeLensAbi, functionName: "cards", args: [p.vault] },
      { address: lens, abi: refereeLensAbi, functionName: "series", args: [p.vault] },
      { address: lens, abi: refereeLensAbi, functionName: "seat", args: [p.pool_id, 0n] },
      { address: manager, abi: poolManagerAbi, functionName: "extsload", args: [p.slot0] },
    ] as const;
  };
  const contracts = dep.pools.flatMap(perVault);
  const results = await client.multicall({ contracts, allowFailure: false, batchSize: 8192 });
  const stride = perVault(dep.pools[0]!).length;
  const partial = dep.pools.map((pool, i) => {
    const r = results.slice(i * stride, (i + 1) * stride) as unknown[];
    const commitment = r[4] as { at: number; nonce: number; lowerOffset: number; upperOffset: number; state: number; full: boolean };
    const win = r[5] as readonly [boolean, boolean, bigint, bigint];
    const p0 = r[10] as { tickLower: number; tickUpper: number; liquidity: bigint };
    const p1 = r[11] as { tickLower: number; tickUpper: number; liquidity: bigint };
    const series = r[16] as readonly [bigint, bigint];
    const slot0 = decodeSlot0(BigInt(r[18] as Hex));
    const drawdown = Number(r[2] as bigint) / 1e18;
    const parked = r[3] as boolean;
    const race = toRace(r[14] as Parameters<typeof toRace>[0]);
    const fired = drawdown >= 0.03;
    return {
      pool,
      totalSupply: r[0] as bigint,
      capacity: r[1] as bigint,
      drawdown,
      fired,
      parked,
      commitment: {
        at: Number(commitment.at),
        nonce: Number(commitment.nonce),
        lowerOffset: Number(commitment.lowerOffset),
        upperOffset: Number(commitment.upperOffset),
        state: Number(commitment.state),
        full: commitment.full,
      },
      window: { pending: win[0], open: win[1], drawnBlock: Number(win[2]), lapseBlock: Number(win[3]) },
      curator: r[6] as Address,
      payKept: r[7] as bigint,
      idle0: r[8] as bigint,
      idle1: r[9] as bigint,
      ranges: [p0, p1]
        .filter((p) => p.liquidity > 0n)
        .map((p) => ({ lower: Number(p.tickLower), upper: Number(p.tickUpper), liquidity: p.liquidity })),
      commitPending: r[12] as boolean,
      escrow: r[13] as bigint,
      race,
      cardCount: Number(r[15] as bigint),
      series: { cum: Number(series[0]) / 1e18, mark: Number(series[1]) / 1e18 },
      seat: toSeat(r[17] as Parameters<typeof toSeat>[0]),
      sqrtPrice: slot0.sqrtPrice,
      tick: slot0.tick,
      status: (fired ? "Fired" : race.open ? "Racing" : "Waiting") as VaultStatus,
    };
  });
  const second = await client.multicall({
    contracts: partial.flatMap((v) => [
      { address: planner, abi: vaultPlannerAbi, functionName: "vaultValue", args: [v.pool.vault, v.sqrtPrice] } as const,
      { address: v.pool.vault, abi: scoredVaultAbi, functionName: "balanceOf", args: [v.curator] } as const,
    ]),
    allowFailure: true,
    batchSize: 8192,
  });
  return partial.map((v, i) => ({
    ...v,
    value: (second[2 * i]?.result as bigint | undefined) ?? 0n,
    curatorShares: (second[2 * i + 1]?.result as bigint | undefined) ?? 0n,
  }));
}

export type Card = {
  index: number;
  start: number;
  end: number;
  horizon: number;
  verdict: number;
  flags: number;
  twinShare: number;
  markTick: number;
  tickAtH: number;
  seat: number;
  lapseDelay: number;
  trade: number;
  cons: number;
  realValue: bigint;
};

const cardCache = new Map<string, Card[]>();

export async function readCards(client: PublicClient, dep: Deployment, owner: Address, count: number): Promise<Card[]> {
  const key = `${dep.chain_id}:${dep.addresses.lens}:${owner.toLowerCase()}`;
  const cached = cardCache.get(key) ?? [];
  const known = cached.length > count ? [] : cached;
  const missing: number[] = [];
  for (let i = known.length; i < count; i++) missing.push(i);
  const fresh: Card[] = [];
  for (let i = 0; i < missing.length; i += 200) {
    const chunk = missing.slice(i, i + 200);
    const rows = await client.multicall({
      contracts: chunk.map((n) => ({
        address: dep.addresses.lens,
        abi: refereeLensAbi,
        functionName: "card",
        args: [owner, BigInt(n)],
      }) as const),
      allowFailure: false,
      batchSize: 8192,
    });
    rows.forEach((c, j) => {
      fresh.push({
        index: chunk[j]!,
        start: Number(c.start),
        end: Number(c.end),
        horizon: Number(c.horizon),
        verdict: Number(c.verdict),
        flags: Number(c.flags),
        twinShare: Number(c.twinShare),
        markTick: c.markTick,
        tickAtH: c.tickAtH,
        seat: Number(c.seat),
        lapseDelay: Number(c.lapseDelay),
        trade: Number(c.trade) / 1e18,
        cons: Number(c.cons) / 1e18,
        realValue: c.realValue,
      });
    });
  }
  const all = [...known, ...fresh];
  cardCache.set(key, all);
  return all;
}

export type RaceDetail = {
  race: RaceView;
  seat: SeatView;
  idle0: bigint;
  idle1: bigint;
  realFees: [bigint, bigint];
  twinTrade: [bigint, bigint];
  twinCons: [bigint, bigint];
  leftOut: [bigint, bigint];
  excluded: [bigint, bigint];
  sqrtPrice: bigint;
  tick: number;
  timestamp: number;
  block: bigint;
};

export type RaceSample = {
  block: bigint;
  timestamp: number;
  sqrtPrice: bigint;
  realFees: [bigint, bigint];
  twinTrade: [bigint, bigint];
  twinCons: [bigint, bigint];
  leftOut: [bigint, bigint];
  excluded: [bigint, bigint];
};

function sampleCalls(dep: Deployment, poolId: Hex, slot0: Hex, seat: number) {
  const s = BigInt(seat);
  const lens = { address: dep.addresses.lens, abi: refereeLensAbi } as const;
  return [
    { ...lens, functionName: "realFees", args: [poolId, s] },
    { ...lens, functionName: "twinTrade", args: [poolId, s] },
    { ...lens, functionName: "twinCons", args: [poolId, s] },
    { ...lens, functionName: "leftOutCredit", args: [poolId, s] },
    { ...lens, functionName: "excludedFees", args: [poolId, s] },
    { address: dep.addresses.manager, abi: poolManagerAbi, functionName: "extsload", args: [slot0] },
  ] as const;
}

function multicallAddress(client: PublicClient): Address | undefined {
  return client.chain?.contracts?.multicall3?.address;
}

export async function readSample(
  client: PublicClient,
  dep: Deployment,
  poolId: Hex,
  slot0: Hex,
  seat: number,
  blockNumber?: bigint,
): Promise<RaceSample> {
  const mc = multicallAddress(client);
  const contracts = [
    ...sampleCalls(dep, poolId, slot0, seat),
    ...(mc ? [{ address: mc, abi: multicall3Abi, functionName: "getCurrentBlockTimestamp" } as const] : []),
  ];
  const r = (await client.multicall({ contracts, allowFailure: false, blockNumber, batchSize: 8192 })) as unknown[];
  const pair = (x: unknown) => x as readonly [bigint, bigint];
  const timestamp = mc ? Number(r[6] as bigint) : Number((await client.getBlock({ blockNumber })).timestamp);
  return {
    block: blockNumber ?? (await client.getBlockNumber()),
    timestamp,
    realFees: [...pair(r[0])] as [bigint, bigint],
    twinTrade: [...pair(r[1])] as [bigint, bigint],
    twinCons: [...pair(r[2])] as [bigint, bigint],
    leftOut: [...pair(r[3])] as [bigint, bigint],
    excluded: [...pair(r[4])] as [bigint, bigint],
    sqrtPrice: decodeSlot0(BigInt(r[5] as Hex)).sqrtPrice,
  };
}

export async function readRaceDetail(
  client: PublicClient,
  dep: Deployment,
  poolId: Hex,
  slot0: Hex,
  seat: number,
): Promise<RaceDetail> {
  const block = await client.getBlock();
  const s = BigInt(seat);
  const lens = { address: dep.addresses.lens, abi: refereeLensAbi } as const;
  const r = (await client.multicall({
    contracts: [
      { ...lens, functionName: "race", args: [poolId, s] },
      { ...lens, functionName: "seat", args: [poolId, s] },
      { address: dep.addresses.hook, abi: refereeHookAbi, functionName: "extsload", args: [seatIdleSlot(poolId, seat)] },
      ...sampleCalls(dep, poolId, slot0, seat),
    ],
    allowFailure: false,
    blockNumber: block.number,
    batchSize: 8192,
  })) as unknown[];
  const pair = (x: unknown) => [...(x as readonly [bigint, bigint])] as [bigint, bigint];
  const idleWord = BigInt(r[2] as Hex);
  const slot = decodeSlot0(BigInt(r[8] as Hex));
  return {
    race: toRace(r[0] as Parameters<typeof toRace>[0]),
    seat: toSeat(r[1] as Parameters<typeof toSeat>[0]),
    idle0: idleWord & ((1n << 128n) - 1n),
    idle1: idleWord >> 128n,
    realFees: pair(r[3]),
    twinTrade: pair(r[4]),
    twinCons: pair(r[5]),
    leftOut: pair(r[6]),
    excluded: pair(r[7]),
    sqrtPrice: slot.sqrtPrice,
    tick: slot.tick,
    timestamp: Number(block.timestamp),
    block: block.number,
  };
}

export type Wallet = {
  shares: bigint;
  balance0: bigint;
  balance1: bigint;
  allowance0: bigint;
  allowance1: bigint;
  eth: bigint;
};

export async function readWallet(client: PublicClient, dep: Deployment, vault: Address, user: Address): Promise<Wallet> {
  const t0 = { address: dep.addresses.token0, abi: mockErc20Abi } as const;
  const t1 = { address: dep.addresses.token1, abi: mockErc20Abi } as const;
  const [shares, balance0, balance1, allowance0, allowance1] = await client.multicall({
    contracts: [
      { address: vault, abi: scoredVaultAbi, functionName: "balanceOf", args: [user] },
      { ...t0, functionName: "balanceOf", args: [user] },
      { ...t1, functionName: "balanceOf", args: [user] },
      { ...t0, functionName: "allowance", args: [user, vault] },
      { ...t1, functionName: "allowance", args: [user, vault] },
    ],
    allowFailure: false,
    batchSize: 8192,
  });
  const eth = await client.getBalance({ address: user });
  return { shares, balance0, balance1, allowance0, allowance1, eth };
}

export type TokenMeta = { symbol0: string; symbol1: string; decimals0: number; decimals1: number; mintable: boolean };

export async function readTokens(client: PublicClient, dep: Deployment): Promise<TokenMeta> {
  const t0 = { address: dep.addresses.token0, abi: mockErc20Abi } as const;
  const t1 = { address: dep.addresses.token1, abi: mockErc20Abi } as const;
  const [symbol0, symbol1, decimals0, decimals1] = await client.multicall({
    contracts: [
      { ...t0, functionName: "symbol" },
      { ...t1, functionName: "symbol" },
      { ...t0, functionName: "decimals" },
      { ...t1, functionName: "decimals" },
    ],
    allowFailure: false,
  });
  return { symbol0, symbol1, decimals0, decimals1, mintable: true };
}

export function slot0Of(poolId: Hex): Hex {
  return keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "uint256" }], [poolId, 6n]));
}

export type OutsideOwner = {
  owner: Address;
  poolId: Hex | null;
  seat: number | null;
  seatView: SeatView | null;
  cardCount: number;
  series: { cum: number; mark: number };
  nfts: bigint[];
};

const ZERO_ID = "0x0000000000000000000000000000000000000000000000000000000000000000";

export async function readOutside(client: PublicClient, dep: Deployment, owner: Address): Promise<OutsideOwner> {
  const lens = { address: dep.addresses.lens, abi: refereeLensAbi } as const;
  const [poolId, count, series] = await client.multicall({
    contracts: [
      { ...lens, functionName: "poolOf", args: [owner] },
      { ...lens, functionName: "cards", args: [owner] },
      { ...lens, functionName: "series", args: [owner] },
    ],
    allowFailure: false,
  });
  let nfts: bigint[] = [];
  if (dep.addresses.positions) {
    try {
      const book = await client.readContract({ address: dep.addresses.positions, abi: positionAdapterAbi, functionName: "book", args: [owner] });
      nfts = [book[0], book[1]].filter((x) => x !== 0n);
    } catch {
      nfts = [];
    }
  }
  let seat: number | null = null;
  let seatView: SeatView | null = null;
  const seated = poolId !== ZERO_ID;
  if (seated) {
    const seats = await client.multicall({
      contracts: [0n, 1n, 2n].map((i) => ({ ...lens, functionName: "seat", args: [poolId, i] }) as const),
      allowFailure: false,
    });
    const index = seats.findIndex((s) => s.owner.toLowerCase() === owner.toLowerCase());
    if (index >= 0) {
      seat = index;
      seatView = toSeat(seats[index]!);
    }
  }
  return {
    owner,
    poolId: seated ? poolId : null,
    seat,
    seatView,
    cardCount: Number(count),
    series: { cum: Number(series[0]) / 1e18, mark: Number(series[1]) / 1e18 },
    nfts,
  };
}
