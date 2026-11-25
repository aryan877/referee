// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {BitMath} from "@uniswap/v4-core/src/libraries/BitMath.sol";
import {TickBitmap} from "@uniswap/v4-core/src/libraries/TickBitmap.sol";

library RangeMath {
    uint256 internal constant M72 = (1 << 72) - 1;
    uint256 internal constant CAP = (1 << 127) - 1;
    uint256 internal constant SHAPE = 10;

    function lo(uint256 ticks, uint256 k) internal pure returns (int24) {
        return int24(uint24(ticks >> (48 * k)));
    }

    function hi(uint256 ticks, uint256 k) internal pure returns (int24) {
        return int24(uint24(ticks >> (48 * k + 24)));
    }

    function enc(uint256 x) internal pure returns (uint256) {
        if (x <= M72) return x;
        uint256 e = BitMath.mostSignificantBit(x) - 71;
        return (e << 72) | (x >> e);
    }

    function dec(uint256 f) internal pure returns (uint256) {
        return (f & M72) << ((f >> 72) & 0xff);
    }

    function holding(uint160 sqrtP, uint256 ticks, uint256 ls, uint256 n)
        internal
        pure
        returns (uint256 a0, uint256 a1)
    {
        for (uint256 k; k < n && k < 2; k++) {
            (uint256 q0, uint256 q1) = amounts(sqrtP, lo(ticks, k), hi(ticks, k), uint128(ls >> (128 * k)));
            a0 += q0;
            a1 += q1;
        }
    }

    function amounts(uint160 sqrtP, int24 tl, int24 th, uint128 l) internal pure returns (uint256 a0, uint256 a1) {
        if (l == 0 || tl >= th) return (0, 0);
        uint160 sa = TickMath.getSqrtPriceAtTick(tl);
        uint160 sb = TickMath.getSqrtPriceAtTick(th);
        if (sqrtP <= sa) {
            a0 = SqrtPriceMath.getAmount0Delta(sa, sb, l, false);
        } else if (sqrtP < sb) {
            a0 = SqrtPriceMath.getAmount0Delta(sqrtP, sb, l, false);
            a1 = SqrtPriceMath.getAmount1Delta(sa, sqrtP, l, false);
        } else {
            a1 = SqrtPriceMath.getAmount1Delta(sa, sb, l, false);
        }
    }

    function value1(uint256 a0, uint256 a1, uint160 sqrtP) internal pure returns (uint256) {
        if (a0 > CAP) a0 = CAP;
        if (a1 > CAP) a1 = CAP;
        return a1 + FullMath.mulDiv(FullMath.mulDiv(a0, sqrtP, FixedPoint96.Q96), sqrtP, FixedPoint96.Q96);
    }

    function valueAt(uint160 sqrtP, uint256 ticks, uint256 ls, uint256 n, uint256 extra0, uint256 extra1)
        internal
        pure
        returns (uint256)
    {
        (uint256 a0, uint256 a1) = holding(sqrtP, ticks, ls, n);
        unchecked {
            a0 += extra0;
            a1 += extra1;
            if (a0 < extra0) a0 = type(uint256).max;
            if (a1 < extra1) a1 = type(uint256).max;
        }
        return value1(a0, a1, sqrtP);
    }

    function floorTick(int24 t, int24 sp) internal pure returns (int24) {
        return TickBitmap.compress(t, sp) * sp;
    }

    /// @dev [lower, upper) clamped to the usable ticks; an empty result becomes the spacing at the nearer end.
    function clampToUsable(int256 lower, int256 upper, int24 sp) internal pure returns (int24, int24) {
        int24 minU = TickMath.minUsableTick(sp);
        int24 maxU = TickMath.maxUsableTick(sp);
        if (lower < minU) lower = minU;
        if (upper > maxU) upper = maxU;
        if (lower >= upper) (lower, upper) = upper <= minU + sp ? (minU, minU + sp) : (maxU - sp, maxU);
        return (int24(lower), int24(upper));
    }

    /// @dev The range at offsets [lower, upper) from `tick` rounded down to the spacing, clamped; or the full range.
    function rangeAround(int24 tick, int24 lower, int24 upper, bool full, int24 sp)
        internal
        pure
        returns (int24, int24)
    {
        if (full) return (TickMath.minUsableTick(sp), TickMath.maxUsableTick(sp));
        int256 c = floorTick(tick, sp);
        return clampToUsable(c + lower, c + upper, sp);
    }

    /// @dev Whether ticks `a` and `b` are more than `band` apart.
    function beyond(int256 a, int256 b, int256 band) internal pure returns (bool) {
        return a - b > band || b - a > band;
    }

    function inRange(uint256 ticks, uint256 ls, uint256 n, int24 tick) internal pure returns (uint256 s) {
        for (uint256 k; k < n && k < 2; k++) {
            if (lo(ticks, k) <= tick && tick < hi(ticks, k)) s += uint128(ls >> (128 * k));
        }
    }

    function sum(uint256 l) internal pure returns (uint256) {
        return uint128(l) + (l >> 128);
    }

    function proportional(uint256 a, uint256 b, uint256 n) internal pure returns (bool) {
        if (n != 0 && (uint128(b) == 0 || (n > 1 && b >> 128 == 0))) return false;
        uint256 a0 = uint128(a);
        uint256 a1 = a >> 128;
        uint256 x = (b >> 128) * a0;
        uint256 y = a1 * uint128(b);
        uint256 d = x > y ? x - y : y - x;
        return d <= a0 + a1 + ((x > y ? x : y) >> SHAPE);
    }

    function packIdle(uint256 a, uint256 b) internal pure returns (uint256) {
        uint256 m = type(uint128).max;
        return (a > m ? m : a) | ((b > m ? m : b) << 128);
    }
}
