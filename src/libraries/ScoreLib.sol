// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout as L} from "./Layout.sol";
import {RangeMath} from "./RangeMath.sol";
import {CloseIn, CloseOut} from "../types/RefereeTypes.sol";

library ScoreLib {
    int256 internal constant MARK_TICKS = 200;
    uint256 internal constant ONE = 1e18;
    uint256 internal constant GAIN_PER_FEE = 5;
    uint256 internal constant FEES_PER_LEFT_OUT = 20;

    /// @notice Marks both arms of a race at the latched TWAP and returns the verdict, flags and each result as a fraction
    ///         of the larger arm: the holding per opening unit is all a race needs.
    function close(CloseIn memory c) public pure returns (CloseOut memory o) {
        o.flags = uint24(c.r0 >> L.R_FLAGS);
        uint160 sqrtM = _mark(c, o);
        o.realV = _real(c, sqrtM);
        (o.tradeV, o.consV) = _twin(c, o.flags, sqrtM);
        (o.verdict, o.delta) = verdict(o.realV, o.tradeV, o.consV, o.flags, _gainCapAtCentre(c, o));
        uint256 d = o.realV > o.consV ? o.realV : o.consV;
        o.trade = fraction(o.realV, o.tradeV, d);
        o.cons = fraction(o.realV, o.consV, d);
    }

    /// @notice Win if the conservative result is positive, loss if the trade result is negative, else no call; a VOID
    ///         race is a no call. A shortfall against the conservative twin counts whole, a no call too; a gain counts only
    ///         on a win with no gain-blocking flag, and only up to `gainCap`: five times the race's real fees less twenty
    ///         times the twin's left-out credit, at the move's centre, carried to the mark's scale. All as fractions of the
    ///         larger arm.
    function verdict(uint256 realV, uint256 tradeV, uint256 consV, uint256 flags, uint256 gainCap)
        public
        pure
        returns (uint256 v, int256 delta)
    {
        if (flags & L.F_VOID != 0) return (L.NO_CALL, 0);
        if (realV > consV) v = L.WIN;
        else if (realV < tradeV) v = L.LOSS;
        else v = L.NO_CALL;
        uint256 d = realV > consV ? realV : consV;
        if (realV < consV) return (v, fraction(realV, consV, d));
        if (v == L.WIN && flags & L.GAIN_BLOCK == 0) {
            uint256 gain = realV - consV;
            delta = fraction(gain < gainCap ? gain : gainCap, 0, d);
        }
    }

    /// @notice (a - b) / d in 1e18 units, in [-1e18, 1e18]: a loss rounds up, a gain down; zero when d is zero.
    function fraction(uint256 a, uint256 b, uint256 d) public pure returns (int256) {
        if (a == b || d == 0) return 0;
        if (a > b) {
            uint256 x = a - b;
            return x >= d ? int256(ONE) : int256(FullMath.mulDiv(x, ONE, d));
        }
        uint256 y = b - a;
        return y >= d ? -int256(ONE) : -int256(FullMath.mulDivRoundingUp(y, ONE, d));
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

    function _cumAt(uint256 h, int256 tickNow, uint256 t) private pure returns (uint256) {
        unchecked {
            return uint56(
                uint256(int256(int56(uint56(h >> L.H_CUM))) + tickNow * (int256(t) - int256(uint256(uint40(h)))))
            );
        }
    }

    function _mark(CloseIn memory c, CloseOut memory o) private pure returns (uint160) {
        uint256 start = uint40(c.r0);
        uint256 end = uint40(c.r0 >> L.R_END);
        uint256 ms = uint40(c.r0 >> L.R_MARK_START);
        uint256 fl = o.flags;
        uint256 cs = fl & L.F_LS != 0 ? uint56(c.latch) : _cumAt(c.h, c.tickNow, ms);
        uint256 ce = fl & L.F_FROZEN != 0 ? uint56(c.latch >> L.LATCH_END) : _cumAt(c.h, c.tickNow, end);
        uint256 lt = end - start > L.LONG_WINDOW ? end - L.LONG_WINDOW : start;
        uint256 cl = fl & L.F_LL != 0 ? uint56(c.ropen >> L.OPEN_LONG_CUM) : _cumAt(c.h, c.tickNow, lt);
        o.markTick = meanTick(cs, ce, c.mw);
        int256 longTick = meanTick(cl, ce, end - lt);
        o.tickAtH = fl & L.F_FROZEN != 0 ? int256(int24(uint24(c.ropen >> L.OPEN_TICK_H))) : c.tickNow;
        if (_far(_shortTick(c, fl, end, ms, ce), o.markTick) || _far(o.markTick, longTick)) o.flags |= L.F_MARK;
        return TickMath.getSqrtPriceAtTick(int24(o.markTick));
    }

    function _shortTick(CloseIn memory c, uint256 fl, uint256 end, uint256 ms, uint256 ce)
        private
        pure
        returns (int256)
    {
        uint256 sw = L.shortWindow(end - ms);
        uint256 ch = fl & L.F_LH != 0 ? uint56(c.latch >> L.LATCH_H) : _cumAt(c.h, c.tickNow, end - sw);
        return meanTick(ch, ce, sw);
    }

    function _far(int256 a, int256 b) private pure returns (bool) {
        int256 d = a - b;
        return d > MARK_TICKS || d < -MARK_TICKS;
    }

    function _real(CloseIn memory c, uint160 sqrtP) private pure returns (uint256) {
        uint256 kept = uint24(c.s0 >> L.S0_KEPT);
        uint256 v = RangeMath.valueAt(
            sqrtP,
            uint96(c.s1),
            c.realL,
            uint8(c.s0 >> L.S0_POSITIONS),
            uint128(c.s2) + (c.cr0 >> 128) * kept / 1e6,
            (c.s2 >> 128) + (c.cr1 >> 128) * kept / 1e6
        );
        if (uint24(c.r0 >> L.R_FLAGS) & L.F_LEFT_OUT == 0) return v;
        uint256 x = RangeMath.value1(
            FullMath.mulDiv(uint120(c.xf), kept, 1e6), FullMath.mulDiv(uint120(c.xf >> 120), kept, 1e6), sqrtP
        );
        return v > x ? v - x : 0;
    }

    function _gainCapAtCentre(CloseIn memory c, CloseOut memory o) private pure returns (uint256) {
        if (o.realV <= o.consV || o.flags & L.GAIN_BLOCK != 0) return 0;
        uint160 p = TickMath.getSqrtPriceAtTick(_centre(c));
        uint256 d = _real(c, p);
        (, uint256 cons) = _twin(c, o.flags, p);
        if (cons > d) d = cons;
        if (d == 0) return 0;
        uint256 cap = _gainCap(c, p);
        return cap >= d ? o.realV : FullMath.mulDiv(cap, o.realV, d);
    }

    function _centre(CloseIn memory c) private pure returns (int24) {
        int256 t = int24(uint24(c.latch >> L.R_CENTRE));
        if (t < TickMath.MIN_TICK) t = TickMath.MIN_TICK;
        if (t > TickMath.MAX_TICK) t = TickMath.MAX_TICK;
        return int24(t);
    }

    function _gainCap(CloseIn memory c, uint160 sqrtP) private pure returns (uint256) {
        bool lo = uint24(c.r0 >> L.R_FLAGS) & L.F_LEFT_OUT != 0;
        uint256 xf = lo ? c.xf : 0;
        uint256 tw = lo ? c.thin : 0;
        uint256 kept = uint24(c.s0 >> L.S0_KEPT);
        return RangeMath.value1(
            _capAmount(c.cr0 >> 128, uint120(xf) + FEES_PER_LEFT_OUT * uint120(tw), kept),
            _capAmount(c.cr1 >> 128, uint120(xf >> 120) + FEES_PER_LEFT_OUT * uint120(tw >> 120), kept),
            sqrtP
        );
    }

    function _capAmount(uint256 real, uint256 excluded, uint256 kept) private pure returns (uint256) {
        return real > excluded ? (real - excluded) * GAIN_PER_FEE * kept / 1e6 : 0;
    }

    function _twin(CloseIn memory c, uint256 flags, uint160 sqrtM)
        private
        pure
        returns (uint256 tradeV, uint256 consV)
    {
        uint256 kept = uint24(c.s0 >> L.S0_KEPT);
        uint256 ls = RangeMath.dec(c.rh >> L.HOT_L0) | (RangeMath.dec(c.rh >> L.HOT_L1) << 128);
        uint256 nT = uint8(c.r0 >> L.R_TWIN_COUNT);
        uint256[4] memory x;
        for (uint256 k; k < nT && k < 2; k++) {
            uint256 lk = uint128(ls >> (128 * k));
            unchecked {
                x[0] = _add(x[0], FullMath.mulDiv(c.tg[k] - 1, lk, L.Q128));
                x[1] = _add(x[1], FullMath.mulDiv(c.tg[2 + k] - 1, lk, L.Q128));
            }
        }
        unchecked {
            x[2] = uint128(c.cr0) - 1;
            x[3] = uint128(c.cr1) - 1;
        }
        if (flags & L.F_LEFT_OUT != 0) {
            x[0] = _add(x[0], uint120(c.thin));
            x[1] = _add(x[1], uint120(c.thin >> 120));
        }
        for (uint256 k; k < 4; k++) {
            x[k] = FullMath.mulDiv(x[k], kept, 1e6);
        }
        uint256 ticks = uint96(c.rh);
        (uint256 a0, uint256 a1) = RangeMath.holding(sqrtM, ticks, ls, nT);
        tradeV = RangeMath.value1(_add(a0, x[0]), _add(a1, x[1]), sqrtM);
        consV = RangeMath.value1(_add(a0, x[2]), _add(a1, x[3]), sqrtM);
    }

    function _add(uint256 a, uint256 b) private pure returns (uint256) {
        unchecked {
            uint256 s = a + b;
            return s < a ? type(uint256).max : s;
        }
    }
}
