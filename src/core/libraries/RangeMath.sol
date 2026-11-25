// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {BitMath} from "@uniswap/v4-core/src/libraries/BitMath.sol";
import {TickBitmap} from "@uniswap/v4-core/src/libraries/TickBitmap.sol";

library RangeMath {
    uint256 internal constant MASK72 = (1 << 72) - 1;
    uint256 internal constant MAX_AMOUNT = (1 << 127) - 1;
    uint256 internal constant SHAPE_SHIFT = 10;

    function lowerTick(uint256 ticks, uint256 k) internal pure returns (int24) {
        return int24(uint24(ticks >> (48 * k)));
    }

    function upperTick(uint256 ticks, uint256 k) internal pure returns (int24) {
        return int24(uint24(ticks >> (48 * k + 24)));
    }

    function packLiquidity(uint256 liquidity) internal pure returns (uint256) {
        if (liquidity <= MASK72) return liquidity;
        uint256 exponent = BitMath.mostSignificantBit(liquidity) - 71;
        return (exponent << 72) | (liquidity >> exponent);
    }

    function unpackLiquidity(uint256 packed) internal pure returns (uint256) {
        return (packed & MASK72) << ((packed >> 72) & 0xff);
    }

    function amountsOf(uint160 sqrtPrice, uint256 ticks, uint256 liquidity, uint256 count)
        internal
        pure
        returns (uint256 amount0, uint256 amount1)
    {
        for (uint256 k; k < count && k < 2; k++) {
            (uint256 range0, uint256 range1) =
                amountsInRange(sqrtPrice, lowerTick(ticks, k), upperTick(ticks, k), uint128(liquidity >> (128 * k)));
            amount0 += range0;
            amount1 += range1;
        }
    }

    function amountsInRange(uint160 sqrtPrice, int24 lower, int24 upper, uint128 liquidity)
        internal
        pure
        returns (uint256 amount0, uint256 amount1)
    {
        if (liquidity == 0 || lower >= upper) return (0, 0);
        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(lower);
        uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(upper);
        if (sqrtPrice <= sqrtLower) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtLower, sqrtUpper, liquidity, false);
        } else if (sqrtPrice < sqrtUpper) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtPrice, sqrtUpper, liquidity, false);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPrice, liquidity, false);
        } else {
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtUpper, liquidity, false);
        }
    }

    function valueInToken1(uint256 amount0, uint256 amount1, uint160 sqrtPrice) internal pure returns (uint256) {
        if (amount0 > MAX_AMOUNT) amount0 = MAX_AMOUNT;
        if (amount1 > MAX_AMOUNT) amount1 = MAX_AMOUNT;
        return amount1
            + FullMath.mulDiv(FullMath.mulDiv(amount0, sqrtPrice, FixedPoint96.Q96), sqrtPrice, FixedPoint96.Q96);
    }

    function valueAt(uint160 sqrtPrice, uint256 ticks, uint256 liquidity, uint256 count, uint256 extra0, uint256 extra1)
        internal
        pure
        returns (uint256)
    {
        (uint256 amount0, uint256 amount1) = amountsOf(sqrtPrice, ticks, liquidity, count);
        unchecked {
            amount0 += extra0;
            amount1 += extra1;
            if (amount0 < extra0) amount0 = type(uint256).max;
            if (amount1 < extra1) amount1 = type(uint256).max;
        }
        return valueInToken1(amount0, amount1, sqrtPrice);
    }

    function floorTick(int24 tick, int24 spacing) internal pure returns (int24) {
        return TickBitmap.compress(tick, spacing) * spacing;
    }

    function clampToUsable(int256 lower, int256 upper, int24 spacing) internal pure returns (int24, int24) {
        int24 minUsable = TickMath.minUsableTick(spacing);
        int24 maxUsable = TickMath.maxUsableTick(spacing);
        if (lower < minUsable) lower = minUsable;
        if (upper > maxUsable) upper = maxUsable;
        if (lower >= upper) {
            (lower, upper) =
                upper <= minUsable + spacing ? (minUsable, minUsable + spacing) : (maxUsable - spacing, maxUsable);
        }
        return (int24(lower), int24(upper));
    }

    function rangeAround(int24 tick, int24 lower, int24 upper, bool full, int24 spacing)
        internal
        pure
        returns (int24, int24)
    {
        if (full) return (TickMath.minUsableTick(spacing), TickMath.maxUsableTick(spacing));
        int256 centre = floorTick(tick, spacing);
        return clampToUsable(centre + lower, centre + upper, spacing);
    }

    function beyond(int256 a, int256 b, int256 band) internal pure returns (bool) {
        return a - b > band || b - a > band;
    }

    function liquidityInRange(uint256 ticks, uint256 liquidity, uint256 count, int24 tick)
        internal
        pure
        returns (uint256 inRange)
    {
        for (uint256 k; k < count && k < 2; k++) {
            if (lowerTick(ticks, k) <= tick && tick < upperTick(ticks, k)) inRange += uint128(liquidity >> (128 * k));
        }
    }

    function total(uint256 liquidity) internal pure returns (uint256) {
        return uint128(liquidity) + (liquidity >> 128);
    }

    function underHalf(uint256 liquidity, uint256 atMove) internal pure returns (bool) {
        return 2 * uint256(uint128(liquidity)) < uint128(atMove) || 2 * (liquidity >> 128) < atMove >> 128;
    }

    function isProportional(uint256 a, uint256 b, uint256 count) internal pure returns (bool) {
        if (count != 0 && (uint128(b) == 0 || (count > 1 && b >> 128 == 0))) return false;
        uint256 a0 = uint128(a);
        uint256 a1 = a >> 128;
        uint256 x = (b >> 128) * a0;
        uint256 y = a1 * uint128(b);
        uint256 d = x > y ? x - y : y - x;
        return d <= a0 + a1 + ((x > y ? x : y) >> SHAPE_SHIFT);
    }

    function packIdle(uint256 amount0, uint256 amount1) internal pure returns (uint256) {
        uint256 max = type(uint128).max;
        return (amount0 > max ? max : amount0) | ((amount1 > max ? max : amount1) << 128);
    }
}
