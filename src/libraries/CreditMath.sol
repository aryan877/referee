// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {TickBitmap} from "@uniswap/v4-core/src/libraries/TickBitmap.sol";
import {BitMath} from "@uniswap/v4-core/src/libraries/BitMath.sol";
import {RangeMath as M} from "./RangeMath.sol";
import {Step, StepCredit, TwinRanges} from "../types/RefereeTypes.sol";

library CreditMath {
    function scaleUp(uint256 x, uint256 num, uint256 den) internal pure returns (uint256) {
        if (num == den || x == 0) return x;
        return FullMath.mulDivRoundingUp(x, num, den);
    }

    /// @notice The twin's two credits on one fee part: `tw`, its share with the twin in the real position's place, rounded
    ///         down, and `cons`, the larger of that and its share of the pool as it stood, rounded up. `thin` when the
    ///         larger is over 1.5 times `tw`; `capd` is `cons` held to that cap.
    function bound(uint256 part, uint256 lk, uint256 denom, uint256 liq)
        internal
        pure
        returns (uint256 tw, uint256 cons, uint256 capd, bool thin)
    {
        unchecked {
            uint256 x = part * lk;
            tw = x / denom;
            uint256 pw = x / liq;
            thin = (pw > tw ? pw : tw) > tw + tw / 2;
            uint256 tu = tw + (x % denom == 0 ? 0 : 1);
            uint256 pu = pw + (x % liq == 0 ? 0 : 1);
            cons = pu > tu ? pu : tu;
            capd = thin ? tw + (tw + 1) / 2 : cons;
        }
    }

    /// @notice The real position's fee on `part` above half the other LPs' fee plus the twin's fair share, rounded up; zero
    ///         unless its liquidity is above 1.5 times the twin's plus half the other LPs'.
    function excess(uint256 part, uint256 lk, uint256 lr, uint256 lo, uint256 liq) internal pure returns (uint256) {
        if (part == 0 || 2 * lr <= 3 * lk + lo) return 0;
        uint256 a = FullMath.mulDivRoundingUp(part, 2 * lr - lo, 2 * liq);
        if (lk == 0) return a;
        uint256 b = FullMath.mulDiv(part, lk, lo + lk);
        return a > b ? a - b : 0;
    }

    /// @notice A range's fee growth inside at `tick`, from its boundary ticks' growth outside, as v4's
    ///         `Pool.getFeeGrowthInside` computes it: wrapping, so only differences of it carry meaning.
    function growthInside(int24 tick, int24 lo, int24 hi, uint256 outLo, uint256 outHi, uint256 global)
        internal
        pure
        returns (uint256 g)
    {
        unchecked {
            if (tick < lo) g = outLo - outHi;
            else if (tick >= hi) g = outHi - outLo;
            else g = global - outLo - outHi;
        }
    }

    function ranges(uint256 rh) internal pure returns (TwinRanges memory t) {
        for (uint256 k; k < 2; k++) {
            t.l[k] = M.dec(rh >> (96 + 80 * k));
            t.lo[k] = M.lo(rh, k);
            t.hi[k] = M.hi(rh, k);
        }
    }

    /// @notice The step with the owner at its size at the move: its in-range liquidity `live` in the pool replaced by
    ///         `open`, and the fee scaled to that pool, rounded up.
    function atOpening(Step memory st, uint256 live, uint256 open) internal pure returns (Step memory) {
        uint256 l = (st.liq > live ? st.liq - live : 0) + open;
        if (l > type(uint128).max) l = type(uint128).max;
        return Step(st.sA, st.sB, st.tA, st.tB, uint128(l), scaleUp(st.fee, l, st.liq), st.g);
    }

    function portion(Step memory st, int24 tl, int24 th, bool zfo) internal pure returns (uint256) {
        if (tl < TickMath.MIN_TICK) tl = TickMath.MIN_TICK;
        if (th > TickMath.MAX_TICK) th = TickMath.MAX_TICK;
        if (tl >= th) return 0;
        (uint160 sLow, uint160 sHigh) = zfo ? (st.sB, st.sA) : (st.sA, st.sB);
        if (sLow == sHigh) return (tl <= st.tA && st.tA < th) ? st.fee : 0;
        (int24 tLow, int24 tHigh) = zfo ? (st.tB, st.tA) : (st.tA, st.tB);
        if (tLow >= tl && tHigh < th - 1) return st.fee;
        if (tHigh + 1 < tl || tLow >= th) return 0;
        uint160 sa = TickMath.getSqrtPriceAtTick(tl);
        uint160 sb = TickMath.getSqrtPriceAtTick(th);
        uint160 ol = sLow > sa ? sLow : sa;
        uint160 oh = sHigh < sb ? sHigh : sb;
        if (ol >= oh) return 0;
        if (ol == sLow && oh == sHigh) return st.fee;
        uint256 x = FullMath.mulDiv(st.fee, oh - ol, sHigh - sLow);
        if (zfo) {
            x = FullMath.mulDiv(x, sLow, ol);
            x = FullMath.mulDiv(x, sHigh, oh);
            if (x > st.fee) x = st.fee;
        }
        return x;
    }

    function twinStep(Step memory st, TwinRanges memory t, uint256 lr, bool zfo, StepCredit memory c) internal pure {
        uint256 lo_ = st.liq > lr ? st.liq - lr : 0;
        for (uint256 k; k < 2; k++) {
            if (t.l[k] == 0) continue;
            uint256 part = portion(st, t.lo[k], t.hi[k], zfo);
            if (part == 0) continue;
            uint256 lm = t.l[1 - k];
            uint256 inter = lm == 0 ? 0 : _overlap(st, t, k, zfo, part);
            uint256 ln = t.l[k];
            _rangeCredit(st, part - inter, t.l[k], lo_ + ln, c, k);
            _rangeCredit(st, inter, t.l[k], lo_ + ln + lm, c, k);
            c.excess += excess(part - inter, ln, lr, lo_, st.liq);
            c.covered += part - inter;
            if (k == 0) {
                c.excess += excess(inter, ln + lm, lr, lo_, st.liq);
                c.covered += inter;
            }
        }
        if (c.covered < st.fee) c.excess += excess(st.fee - c.covered, 0, lr, lo_, st.liq);
    }

    function _overlap(Step memory st, TwinRanges memory t, uint256 k, bool zfo, uint256 part)
        private
        pure
        returns (uint256 inter)
    {
        int24 a = t.lo[k] > t.lo[1 - k] ? t.lo[k] : t.lo[1 - k];
        int24 b = t.hi[k] < t.hi[1 - k] ? t.hi[k] : t.hi[1 - k];
        if (a < b) inter = portion(st, a, b, zfo);
        if (inter > part) inter = part;
    }

    function _rangeCredit(Step memory st, uint256 part, uint256 lk, uint256 denom, StepCredit memory c, uint256 k)
        private
        pure
    {
        if (part == 0) return;
        (uint256 tw, uint256 cons, uint256 capd, bool thin) = bound(part, lk, denom, st.liq);
        unchecked {
            c.growth[k] += (part << 128) / denom;
            c.cons += cons;
            c.trade += tw;
            c.capped += capd;
        }
        if (thin) c.thin = true;
    }

    function wordOf(int24 tick, bool zfo, int24 sp) internal pure returns (int16 wordPos) {
        int24 compressed = TickBitmap.compress(tick, sp);
        unchecked {
            if (!zfo) compressed++;
        }
        (wordPos,) = TickBitmap.position(compressed);
    }

    function nextInitialized(int24 tick, bool lte, uint256 word, int24 sp)
        internal
        pure
        returns (int24 next, bool initialized)
    {
        unchecked {
            int24 compressed = TickBitmap.compress(tick, sp);
            if (lte) {
                (, uint8 bitPos) = TickBitmap.position(compressed);
                uint256 masked = word & (type(uint256).max >> (uint256(type(uint8).max) - bitPos));
                initialized = masked != 0;
                next = initialized
                    ? (compressed - int24(uint24(bitPos - BitMath.mostSignificantBit(masked)))) * sp
                    : (compressed - int24(uint24(bitPos))) * sp;
            } else {
                (, uint8 bitPos) = TickBitmap.position(++compressed);
                uint256 masked = word & ~((1 << bitPos) - 1);
                initialized = masked != 0;
                next = initialized
                    ? (compressed + int24(uint24(BitMath.leastSignificantBit(masked) - bitPos))) * sp
                    : (compressed + int24(uint24(type(uint8).max - bitPos))) * sp;
            }
        }
    }
}
