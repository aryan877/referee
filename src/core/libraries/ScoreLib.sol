// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout} from "./Layout.sol";
import {RangeMath} from "./RangeMath.sol";
import {CloseIn, CloseOut} from "../types/RefereeTypes.sol";

library ScoreLib {
    int256 internal constant MARK_TICKS = 200;
    uint256 internal constant WAD = 1e18;
    uint256 internal constant GAIN_PER_FEE = 5;
    uint256 internal constant FEES_PER_LEFT_OUT = 20;

    /// @notice Marks both arms of a race at the latched TWAP and returns the verdict, flags and each result as a fraction
    ///         of the larger arm: the holding per opening unit is all a race needs.
    function close(CloseIn memory input) public pure returns (CloseOut memory output) {
        output.flags = uint24(input.raceWord >> Layout.RACE_FLAGS_SHIFT);
        uint160 sqrtMark = _markPrice(input, output);
        output.realValue = _realValue(input, sqrtMark);
        (output.tradeValue, output.consValue) = _twinValues(input, output.flags, sqrtMark);
        (output.verdict, output.delta) = verdict(
            output.realValue, output.tradeValue, output.consValue, output.flags, _gainCapAtCentre(input, output)
        );
        uint256 larger = output.realValue > output.consValue ? output.realValue : output.consValue;
        output.trade = fraction(output.realValue, output.tradeValue, larger);
        output.cons = fraction(output.realValue, output.consValue, larger);
    }

    /// @notice Win if the conservative result is positive, loss if the trade result is negative, else no call; a VOID
    ///         race is a no call. A shortfall against the conservative twin counts whole, a no call too; a gain counts only
    ///         on a win with no gain-blocking flag, and only up to `gainCap`: five times the race's real fees less twenty
    ///         times the twin's left-out credit, at the move's centre, carried to the mark's scale. All as fractions of the
    ///         larger arm.
    function verdict(uint256 realValue, uint256 tradeValue, uint256 consValue, uint256 flags, uint256 gainCap)
        public
        pure
        returns (uint256 result, int256 delta)
    {
        if (flags & Layout.F_VOID != 0) return (Layout.NO_CALL, 0);
        if (realValue > consValue) result = Layout.WIN;
        else if (realValue < tradeValue) result = Layout.LOSS;
        else result = Layout.NO_CALL;
        uint256 larger = realValue > consValue ? realValue : consValue;
        if (realValue < consValue) return (result, fraction(realValue, consValue, larger));
        if (result == Layout.WIN && flags & Layout.GAIN_BLOCKING_FLAGS == 0) {
            uint256 gain = realValue - consValue;
            delta = fraction(gain < gainCap ? gain : gainCap, 0, larger);
        }
    }

    /// @notice (a - b) / d in 1e18 units, in [-1e18, 1e18]: a loss rounds up, a gain down; zero when d is zero.
    function fraction(uint256 a, uint256 b, uint256 d) public pure returns (int256) {
        if (a == b || d == 0) return 0;
        if (a > b) {
            uint256 x = a - b;
            return x >= d ? int256(WAD) : int256(FullMath.mulDiv(x, WAD, d));
        }
        uint256 y = b - a;
        return y >= d ? -int256(WAD) : -int256(FullMath.mulDivRoundingUp(y, WAD, d));
    }

    /// @notice Arithmetic mean tick over a window from two cumulatives (mod 2^56), rounded toward negative infinity.
    function meanTick(uint256 cumStart, uint256 cumEnd, uint256 window) public pure returns (int24) {
        int256 d;
        unchecked {
            d = int256(int56(uint56(cumEnd) - uint56(cumStart)));
        }
        if (window == 0) window = 1;
        int256 t = d / int256(window);
        if (d < 0 && d % int256(window) != 0) t--;
        if (t < TickMath.MIN_TICK) t = TickMath.MIN_TICK;
        if (t > TickMath.MAX_TICK) t = TickMath.MAX_TICK;
        return int24(t);
    }

    function _markPrice(CloseIn memory input, CloseOut memory output) private pure returns (uint160) {
        uint256 start = uint40(input.raceWord);
        uint256 end = uint40(input.raceWord >> Layout.RACE_END_SHIFT);
        uint256 markStart = uint40(input.raceWord >> Layout.RACE_MARK_START_SHIFT);
        uint256 flags = output.flags;
        uint256 cumMarkStart = flags & Layout.F_MARK_START_LATCHED != 0
            ? uint56(input.latch)
            : Layout.cumulativeAt(input.header, input.tickNow, markStart);
        uint256 cumEnd = flags & Layout.F_FROZEN != 0
            ? uint56(input.latch >> Layout.LATCH_END_SHIFT)
            : Layout.cumulativeAt(input.header, input.tickNow, end);
        uint256 longStart = Layout.longStart(start, end);
        uint256 cumLongStart = flags & Layout.F_LONG_START_LATCHED != 0
            ? uint56(input.openWord >> Layout.OPEN_LONG_CUMULATIVE_SHIFT)
            : Layout.cumulativeAt(input.header, input.tickNow, longStart);
        output.markTick = meanTick(cumMarkStart, cumEnd, input.markWindow);
        int256 longTick = meanTick(cumLongStart, cumEnd, end - longStart);
        output.tickAtEnd = flags & Layout.F_FROZEN != 0
            ? int256(int24(uint24(input.openWord >> Layout.OPEN_TICK_AT_END_SHIFT)))
            : input.tickNow;
        int256 shortTick = _shortTick(input, flags, end, markStart, cumEnd);
        if (
            RangeMath.beyond(shortTick, output.markTick, MARK_TICKS)
                || RangeMath.beyond(output.markTick, longTick, MARK_TICKS)
        ) {
            output.flags |= Layout.F_MARK;
        }
        return TickMath.getSqrtPriceAtTick(int24(output.markTick));
    }

    function _shortTick(CloseIn memory input, uint256 flags, uint256 end, uint256 markStart, uint256 cumEnd)
        private
        pure
        returns (int256)
    {
        uint256 shortWindow = Layout.shortWindow(end - markStart);
        uint256 cumShortStart = flags & Layout.F_SHORT_START_LATCHED != 0
            ? uint56(input.latch >> Layout.LATCH_SHORT_SHIFT)
            : Layout.cumulativeAt(input.header, input.tickNow, end - shortWindow);
        return meanTick(cumShortStart, cumEnd, shortWindow);
    }

    function _realValue(CloseIn memory input, uint160 sqrtPrice) private pure returns (uint256) {
        uint256 kept = uint24(input.seatWord >> Layout.SEAT_KEPT_PIPS_SHIFT);
        uint256 value = RangeMath.valueAt(
            sqrtPrice,
            uint96(input.positionsWord),
            input.liquidity,
            uint8(input.seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT),
            uint128(input.idleWord) + (input.credit0 >> 128) * kept / 1e6,
            (input.idleWord >> 128) + (input.credit1 >> 128) * kept / 1e6
        );
        if (uint24(input.raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_LEFT_OUT == 0) return value;
        uint256 excludedValue = RangeMath.valueInToken1(
            FullMath.mulDiv(uint120(input.excludedWord), kept, 1e6),
            FullMath.mulDiv(uint120(input.excludedWord >> 120), kept, 1e6),
            sqrtPrice
        );
        return value > excludedValue ? value - excludedValue : 0;
    }

    function _gainCapAtCentre(CloseIn memory input, CloseOut memory output) private pure returns (uint256) {
        if (output.realValue <= output.consValue || output.flags & Layout.GAIN_BLOCKING_FLAGS != 0) return 0;
        uint160 sqrtCentre = TickMath.getSqrtPriceAtTick(_centre(input));
        uint256 larger = _realValue(input, sqrtCentre);
        (, uint256 cons) = _twinValues(input, output.flags, sqrtCentre);
        if (cons > larger) larger = cons;
        if (larger == 0) return 0;
        uint256 cap = _gainCap(input, sqrtCentre);
        return cap >= larger ? output.realValue : FullMath.mulDiv(cap, output.realValue, larger);
    }

    function _centre(CloseIn memory input) private pure returns (int24) {
        int256 tick = int24(uint24(input.latch >> Layout.LATCH_CENTRE_SHIFT));
        if (tick < TickMath.MIN_TICK) tick = TickMath.MIN_TICK;
        if (tick > TickMath.MAX_TICK) tick = TickMath.MAX_TICK;
        return int24(tick);
    }

    function _gainCap(CloseIn memory input, uint160 sqrtPrice) private pure returns (uint256) {
        bool hasLeftOut = uint24(input.raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_LEFT_OUT != 0;
        uint256 excluded = hasLeftOut ? input.excludedWord : 0;
        uint256 leftOut = hasLeftOut ? input.leftOutWord : 0;
        uint256 kept = uint24(input.seatWord >> Layout.SEAT_KEPT_PIPS_SHIFT);
        return RangeMath.valueInToken1(
            _capAmount(input.credit0 >> 128, uint120(excluded) + FEES_PER_LEFT_OUT * uint120(leftOut), kept),
            _capAmount(
                input.credit1 >> 128, uint120(excluded >> 120) + FEES_PER_LEFT_OUT * uint120(leftOut >> 120), kept
            ),
            sqrtPrice
        );
    }

    function _capAmount(uint256 real, uint256 excluded, uint256 kept) private pure returns (uint256) {
        return real > excluded ? (real - excluded) * GAIN_PER_FEE * kept / 1e6 : 0;
    }

    function _twinValues(CloseIn memory input, uint256 flags, uint160 sqrtMark)
        private
        pure
        returns (uint256 tradeV, uint256 consV)
    {
        uint256 kept = uint24(input.seatWord >> Layout.SEAT_KEPT_PIPS_SHIFT);
        uint256 liquidity = RangeMath.unpackLiquidity(input.twinWord >> Layout.TWIN_LIQUIDITY0_SHIFT)
            | (RangeMath.unpackLiquidity(input.twinWord >> Layout.TWIN_LIQUIDITY1_SHIFT) << 128);
        uint256 twinCount = uint8(input.raceWord >> Layout.RACE_TWIN_COUNT_SHIFT);
        uint256 trade0;
        uint256 trade1;
        for (uint256 k; k < twinCount && k < 2; k++) {
            uint256 rangeLiquidity = uint128(liquidity >> (128 * k));
            unchecked {
                trade0 = _addSaturating(trade0, FullMath.mulDiv(input.twinGrowth[k] - 1, rangeLiquidity, Layout.Q128));
                trade1 =
                    _addSaturating(trade1, FullMath.mulDiv(input.twinGrowth[2 + k] - 1, rangeLiquidity, Layout.Q128));
            }
        }
        if (flags & Layout.F_LEFT_OUT != 0) {
            trade0 = _addSaturating(trade0, uint120(input.leftOutWord));
            trade1 = _addSaturating(trade1, uint120(input.leftOutWord >> 120));
        }
        uint256 cons0;
        uint256 cons1;
        unchecked {
            cons0 = FullMath.mulDiv(uint128(input.credit0) - 1, kept, 1e6);
            cons1 = FullMath.mulDiv(uint128(input.credit1) - 1, kept, 1e6);
        }
        (uint256 a0, uint256 a1) = RangeMath.amountsOf(sqrtMark, uint96(input.twinWord), liquidity, twinCount);
        tradeV = RangeMath.valueInToken1(
            _addSaturating(a0, FullMath.mulDiv(trade0, kept, 1e6)),
            _addSaturating(a1, FullMath.mulDiv(trade1, kept, 1e6)),
            sqrtMark
        );
        consV = RangeMath.valueInToken1(_addSaturating(a0, cons0), _addSaturating(a1, cons1), sqrtMark);
    }

    function _addSaturating(uint256 a, uint256 b) private pure returns (uint256) {
        unchecked {
            uint256 sum = a + b;
            return sum < a ? type(uint256).max : sum;
        }
    }
}
