export const Q96 = 1n << 96n;
export const Q128 = 1n << 128n;
export const WAD = 10n ** 18n;
const MAX_UINT256 = (1n << 256n) - 1n;
const MASK72 = (1n << 72n) - 1n;

const RATIOS: [bigint, bigint][] = [
  [0x2n, 0xfff97272373d413259a46990580e213an],
  [0x4n, 0xfff2e50f5f656932ef12357cf3c7fdccn],
  [0x8n, 0xffe5caca7e10e4e61c3624eaa0941cd0n],
  [0x10n, 0xffcb9843d60f6159c9db58835c926644n],
  [0x20n, 0xff973b41fa98c081472e6896dfb254c0n],
  [0x40n, 0xff2ea16466c96a3843ec78b326b52861n],
  [0x80n, 0xfe5dee046a99a2a811c461f1969c3053n],
  [0x100n, 0xfcbe86c7900a88aedcffc83b479aa3a4n],
  [0x200n, 0xf987a7253ac413176f2b074cf7815e54n],
  [0x400n, 0xf3392b0822b70005940c7a398e4b70f3n],
  [0x800n, 0xe7159475a2c29b7443b29c7fa6e889d9n],
  [0x1000n, 0xd097f3bdfd2022b8845ad8f792aa5825n],
  [0x2000n, 0xa9f746462d870fdf8a65dc1f90e061e5n],
  [0x4000n, 0x70d869a156d2a1b890bb3df62baf32f7n],
  [0x8000n, 0x31be135f97d08fd981231505542fcfa6n],
  [0x10000n, 0x9aa508b5b7a84e1c677de54f3e99bc9n],
  [0x20000n, 0x5d6af8dedb81196699c329225ee604n],
  [0x40000n, 0x2216e584f5fa1ea926041bedfe98n],
  [0x80000n, 0x48a170391f7dc42444e8fa2n],
];

export function sqrtPriceAtTick(tick: number): bigint {
  const abs = BigInt(Math.abs(Math.trunc(tick)));
  let ratio = (abs & 1n) !== 0n ? 0xfffcb933bd6fad37aa2d162d1a594001n : 0x100000000000000000000000000000000n;
  for (const [bit, factor] of RATIOS) if ((abs & bit) !== 0n) ratio = (ratio * factor) >> 128n;
  if (tick > 0) ratio = MAX_UINT256 / ratio;
  return (ratio >> 32n) + (ratio % (1n << 32n) === 0n ? 0n : 1n);
}

export function amountsInRange(sqrtPrice: bigint, lower: number, upper: number, liquidity: bigint): [bigint, bigint] {
  if (liquidity === 0n || lower >= upper) return [0n, 0n];
  const a = sqrtPriceAtTick(lower);
  const b = sqrtPriceAtTick(upper);
  const amount0 = (lo: bigint, hi: bigint) => ((liquidity << 96n) * (hi - lo)) / hi / lo;
  const amount1 = (lo: bigint, hi: bigint) => (liquidity * (hi - lo)) / Q96;
  if (sqrtPrice <= a) return [amount0(a, b), 0n];
  if (sqrtPrice < b) return [amount0(sqrtPrice, b), amount1(a, sqrtPrice)];
  return [0n, amount1(a, b)];
}

export function valueInToken1(amount0: bigint, amount1: bigint, sqrtPrice: bigint): bigint {
  return amount1 + (((amount0 * sqrtPrice) / Q96) * sqrtPrice) / Q96;
}

export type Range = { lower: number; upper: number; liquidity: bigint };

export function holdingAmounts(sqrtPrice: bigint, ranges: Range[]): [bigint, bigint] {
  let a0 = 0n;
  let a1 = 0n;
  for (const r of ranges) {
    const [x, y] = amountsInRange(sqrtPrice, r.lower, r.upper, r.liquidity);
    a0 += x;
    a1 += y;
  }
  return [a0, a1];
}

export function unpackLiquidity(packed: bigint): bigint {
  return (packed & MASK72) << ((packed >> 72n) & 0xffn);
}

export function priceFromSqrt(sqrtPrice: bigint): number {
  const s = Number(sqrtPrice) / 2 ** 96;
  return s * s;
}

export function tickToPrice(tick: number): number {
  return 1.0001 ** tick;
}

export function signed(value: bigint, bits: number): bigint {
  const mod = 1n << BigInt(bits);
  const v = value % mod;
  return v >= mod >> 1n ? v - mod : v;
}

export function decodeSlot0(word: bigint): { sqrtPrice: bigint; tick: number } {
  return {
    sqrtPrice: word & ((1n << 160n) - 1n),
    tick: Number(signed((word >> 160n) & 0xffffffn, 24)),
  };
}

export function wadToNumber(value: bigint): number {
  return Number(value) / 1e18;
}

export function ratio(a: bigint, b: bigint): number {
  if (b === 0n) return 0;
  return Number((a * 1_000_000n) / b) / 1_000_000;
}
