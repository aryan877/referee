// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {TickBitmap} from "@uniswap/v4-core/src/libraries/TickBitmap.sol";
import {BitMath} from "@uniswap/v4-core/src/libraries/BitMath.sol";
import {RangeMath} from "./RangeMath.sol";
import {Step, StepCredit, TwinRanges} from "../types/RefereeTypes.sol";

library CreditMath {
    function scaleUp(uint256 x, uint256 num, uint256 den) internal pure returns (uint256) {
        if (num == den || x == 0) return x;
        return FullMath.mulDivRoundingUp(x, num, den);
    }

    /// @notice The twin's two credits on one fee part: `trade`, its share with the twin in the real position's place,
    ///         rounded down, and `cons`, the larger of that and its share of the pool as it stood, rounded up. `thin` when
    ///         the larger is over 1.5 times `trade`; `capped` is `cons` held to that cap.
    function twinCredits(uint256 fee, uint256 twinLiquidity, uint256 fairLiquidity, uint256 poolLiquidity)
        internal
        pure
        returns (uint256 trade, uint256 cons, uint256 capped, bool thin)
    {
        unchecked {
            uint256 scaled = fee * twinLiquidity;
            trade = scaled / fairLiquidity;
            uint256 poolShare = scaled / poolLiquidity;
            thin = (poolShare > trade ? poolShare : trade) > trade + trade / 2;
            uint256 tradeUp = trade + (scaled % fairLiquidity == 0 ? 0 : 1);
            uint256 poolShareUp = poolShare + (scaled % poolLiquidity == 0 ? 0 : 1);
            cons = poolShareUp > tradeUp ? poolShareUp : tradeUp;
            capped = thin ? trade + (trade + 1) / 2 : cons;
        }
    }

    /// @notice The real position's fee on `fee` above half the other LPs' fee plus the twin's fair share, rounded up; zero
    ///         unless its liquidity is above 1.5 times the twin's plus half the other LPs'.
    function realExcess(
        uint256 fee,
        uint256 twinLiquidity,
        uint256 realLiquidity,
        uint256 otherLiquidity,
        uint256 poolLiquidity
    ) internal pure returns (uint256) {
        if (fee == 0 || 2 * realLiquidity <= 3 * twinLiquidity + otherLiquidity) return 0;
        uint256 aboveShare = FullMath.mulDivRoundingUp(fee, 2 * realLiquidity - otherLiquidity, 2 * poolLiquidity);
        if (twinLiquidity == 0) return aboveShare;
        uint256 twinShare = FullMath.mulDiv(fee, twinLiquidity, otherLiquidity + twinLiquidity);
        return aboveShare > twinShare ? aboveShare - twinShare : 0;
    }

    /// @notice A range's fee growth inside at `tick`, from its boundary ticks' growth outside, as v4's
    ///         `Pool.getFeeGrowthInside` computes it: wrapping, so only differences of it carry meaning.
    function growthInside(
        int24 tick,
        int24 lower,
        int24 upper,
        uint256 outsideLower,
        uint256 outsideUpper,
        uint256 global
    ) internal pure returns (uint256 growth) {
        unchecked {
            if (tick < lower) growth = outsideLower - outsideUpper;
            else if (tick >= upper) growth = outsideUpper - outsideLower;
            else growth = global - outsideLower - outsideUpper;
        }
    }

    function twinRanges(uint256 twinWord) internal pure returns (TwinRanges memory twin) {
        for (uint256 k; k < 2; k++) {
            twin.liquidity[k] = RangeMath.unpackLiquidity(twinWord >> (96 + 80 * k));
            twin.lower[k] = RangeMath.lowerTick(twinWord, k);
            twin.upper[k] = RangeMath.upperTick(twinWord, k);
        }
    }

    /// @notice The step with the owner at its size at the move: its in-range liquidity `liquidityNow` in the pool
    ///         replaced by `liquidityAtMove`, and the fee scaled to that pool, rounded up.
    function atMoveSize(Step memory step, uint256 liquidityNow, uint256 liquidityAtMove)
        internal
        pure
        returns (Step memory)
    {
        uint256 liquidity = (step.liquidity > liquidityNow ? step.liquidity - liquidityNow : 0) + liquidityAtMove;
        if (liquidity > type(uint128).max) liquidity = type(uint128).max;
        return Step(
            step.sqrtPriceStart,
            step.sqrtPriceEnd,
            step.tickStart,
            step.tickEnd,
            uint128(liquidity),
            scaleUp(step.fee, liquidity, step.liquidity),
            step.feeGrowth
        );
    }

    function feeInRange(Step memory step, int24 lower, int24 upper, bool zeroForOne) internal pure returns (uint256) {
        if (lower < TickMath.MIN_TICK) lower = TickMath.MIN_TICK;
        if (upper > TickMath.MAX_TICK) upper = TickMath.MAX_TICK;
        if (lower >= upper) return 0;
        (uint160 sqrtLow, uint160 sqrtHigh) =
            zeroForOne ? (step.sqrtPriceEnd, step.sqrtPriceStart) : (step.sqrtPriceStart, step.sqrtPriceEnd);
        if (sqrtLow == sqrtHigh) return (lower <= step.tickStart && step.tickStart < upper) ? step.fee : 0;
        (int24 tickLow, int24 tickHigh) = zeroForOne ? (step.tickEnd, step.tickStart) : (step.tickStart, step.tickEnd);
        if (tickLow >= lower && tickHigh < upper - 1) return step.fee;
        if (tickHigh + 1 < lower || tickLow >= upper) return 0;
        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(lower);
        uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(upper);
        uint160 overlapLow = sqrtLow > sqrtLower ? sqrtLow : sqrtLower;
        uint160 overlapHigh = sqrtHigh < sqrtUpper ? sqrtHigh : sqrtUpper;
        if (overlapLow >= overlapHigh) return 0;
        if (overlapLow == sqrtLow && overlapHigh == sqrtHigh) return step.fee;
        uint256 fee = FullMath.mulDiv(step.fee, overlapHigh - overlapLow, sqrtHigh - sqrtLow);
        if (zeroForOne) {
            fee = FullMath.mulDiv(fee, sqrtLow, overlapLow);
            fee = FullMath.mulDiv(fee, sqrtHigh, overlapHigh);
            if (fee > step.fee) fee = step.fee;
        }
        return fee;
    }

    function creditTwin(
        Step memory step,
        TwinRanges memory twin,
        uint256 realLiquidity,
        bool zeroForOne,
        StepCredit memory credit
    ) internal pure {
        uint256 others = step.liquidity > realLiquidity ? step.liquidity - realLiquidity : 0;
        for (uint256 k; k < 2; k++) {
            if (twin.liquidity[k] == 0) continue;
            uint256 fee = feeInRange(step, twin.lower[k], twin.upper[k], zeroForOne);
            if (fee == 0) continue;
            uint256 otherTwin = twin.liquidity[1 - k];
            uint256 overlap = otherTwin == 0 ? 0 : _overlap(step, twin, k, zeroForOne, fee);
            uint256 twinLiquidity = twin.liquidity[k];
            _rangeCredit(step, fee - overlap, twin.liquidity[k], others + twinLiquidity, credit, k);
            _rangeCredit(step, overlap, twin.liquidity[k], others + twinLiquidity + otherTwin, credit, k);
            credit.excess += realExcess(fee - overlap, twinLiquidity, realLiquidity, others, step.liquidity);
            credit.covered += fee - overlap;
            if (k == 0) {
                credit.excess += realExcess(overlap, twinLiquidity + otherTwin, realLiquidity, others, step.liquidity);
                credit.covered += overlap;
            }
        }
        if (credit.covered < step.fee) {
            credit.excess += realExcess(step.fee - credit.covered, 0, realLiquidity, others, step.liquidity);
        }
    }

    function _overlap(Step memory step, TwinRanges memory twin, uint256 k, bool zeroForOne, uint256 fee)
        private
        pure
        returns (uint256 overlap)
    {
        int24 lower = twin.lower[k] > twin.lower[1 - k] ? twin.lower[k] : twin.lower[1 - k];
        int24 upper = twin.upper[k] < twin.upper[1 - k] ? twin.upper[k] : twin.upper[1 - k];
        if (lower < upper) overlap = feeInRange(step, lower, upper, zeroForOne);
        if (overlap > fee) overlap = fee;
    }

    function _rangeCredit(
        Step memory step,
        uint256 fee,
        uint256 twinLiquidity,
        uint256 fairLiquidity,
        StepCredit memory credit,
        uint256 k
    ) private pure {
        if (fee == 0) return;
        (uint256 trade, uint256 cons, uint256 capped, bool thin) =
            twinCredits(fee, twinLiquidity, fairLiquidity, step.liquidity);
        unchecked {
            credit.growth[k] += (fee << 128) / fairLiquidity;
            credit.cons += cons;
            credit.trade += trade;
            credit.capped += capped;
        }
        if (thin) credit.thin = true;
    }

    function bitmapWordOf(int24 tick, bool zeroForOne, int24 spacing) internal pure returns (int16 wordPos) {
        int24 compressed = TickBitmap.compress(tick, spacing);
        unchecked {
            if (!zeroForOne) compressed++;
        }
        (wordPos,) = TickBitmap.position(compressed);
    }

    function nextInitialized(int24 tick, bool lte, uint256 word, int24 spacing)
        internal
        pure
        returns (int24 next, bool initialized)
    {
        unchecked {
            int24 compressed = TickBitmap.compress(tick, spacing);
            if (lte) {
                (, uint8 bitPos) = TickBitmap.position(compressed);
                uint256 masked = word & (type(uint256).max >> (uint256(type(uint8).max) - bitPos));
                initialized = masked != 0;
                next = initialized
                    ? (compressed - int24(uint24(bitPos - BitMath.mostSignificantBit(masked)))) * spacing
                    : (compressed - int24(uint24(bitPos))) * spacing;
            } else {
                (, uint8 bitPos) = TickBitmap.position(++compressed);
                uint256 masked = word & ~((1 << bitPos) - 1);
                initialized = masked != 0;
                next = initialized
                    ? (compressed + int24(uint24(BitMath.leastSignificantBit(masked) - bitPos))) * spacing
                    : (compressed + int24(uint24(type(uint8).max - bitPos))) * spacing;
            }
        }
    }
}
