// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {CloseIn, CloseOut} from "../../src/core/types/RefereeTypes.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ScoreLib} from "../../src/core/libraries/ScoreLib.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {MockOwner} from "../mocks/MockOwner.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract ScoreLibTest is RefereeBase {
    function setUp() public {
        _boot();
    }

    function test_verdict_winLossNoCall() public pure {
        (uint256 v, int256 d) = ScoreLib.verdict(110, 100, 105, 0, type(uint256).max);
        assertEq(v, Layout.WIN);
        assertEq(d, ScoreLib.fraction(5, 0, 110), "a clean win adds the conservative result, as a fraction");
        (v, d) = ScoreLib.verdict(90, 100, 105, 0, type(uint256).max);
        assertEq(v, Layout.LOSS);
        assertEq(d, ScoreLib.fraction(90, 105, 105), "every loss counts, at the conservative result");
        (v, d) = ScoreLib.verdict(102, 100, 105, 0, type(uint256).max);
        assertEq(v, Layout.NO_CALL);
        assertEq(d, ScoreLib.fraction(102, 105, 105), "no call keeps the conservative shortfall");
        (v, d) = ScoreLib.verdict(105, 100, 105, 0, type(uint256).max);
        assertEq(v, Layout.NO_CALL);
        assertEq(d, 0);
        (v, d) = ScoreLib.verdict(100, 100, 100, 0, type(uint256).max);
        assertEq(v, Layout.NO_CALL);
        assertEq(d, 0);
    }

    function test_verdict_everyGainFlagBlocksTheGainOnly() public pure {
        uint256[6] memory blocking =
            [Layout.F_BLIND, Layout.F_SELF, Layout.F_MARK, Layout.F_UNSEASONED, Layout.F_LAPSE, Layout.F_HELD];
        for (uint256 k; k < blocking.length; k++) {
            (uint256 v, int256 d) = ScoreLib.verdict(110, 100, 105, blocking[k], type(uint256).max);
            assertEq(v, Layout.WIN, "the verdict is shown");
            assertEq(d, 0, "no gain counts");
            (, d) = ScoreLib.verdict(90, 100, 105, blocking[k], type(uint256).max);
            assertEq(d, ScoreLib.fraction(90, 105, 105), "losses still count");
        }
        int256 five = ScoreLib.fraction(5, 0, 110);
        (, int256 c) = ScoreLib.verdict(110, 100, 105, Layout.F_THIN, type(uint256).max);
        assertEq(c, five, "flags outside GAIN_BLOCKING_FLAGS keep the verdict and the gain");
        (, c) = ScoreLib.verdict(110, 100, 105, Layout.F_APPROX | Layout.F_LEFT_OUT, type(uint256).max);
        assertEq(c, five, "an approximate tail never blocks a gain");
        (, c) = ScoreLib.verdict(110, 100, 105, Layout.F_UNPAID, type(uint256).max);
        assertEq(c, five, "an outside owner's win is recorded, unpaid");
    }

    function testFuzz_verdict_deltaNeverAboveConservative(uint128 real, uint128 trade, uint64 extra, uint24 flags)
        public
        pure
    {
        uint256 cons = uint256(trade) + extra;
        (uint256 v, int256 d) = ScoreLib.verdict(real, trade, cons, flags, type(uint256).max);
        int256 c = uint256(real) > cons ? ScoreLib.fraction(real, cons, real) : int256(0);
        assertLe(d, c);
        if (v != Layout.WIN) assertLe(d, 0);
        if (flags & Layout.GAIN_BLOCKING_FLAGS != 0) assertLe(d, 0);
    }

    function test_meanTick_roundsDownAndSurvivesWrap() public pure {
        assertEq(ScoreLib.meanTick(0, 7, 2), 3);
        assertEq(ScoreLib.meanTick(7, 0, 2), -4);
        assertEq(ScoreLib.meanTick(0, uint56(int56(-8)), 2), -4);
        uint256 nearTop = type(uint56).max - 5;
        assertEq(ScoreLib.meanTick(nearTop, 14, 10), 2, "difference taken mod 2^56");
    }

    function _lastCard(address o) internal view returns (RefereeLens.Card memory) {
        return lens.card(o, lens.cards(o) - 1);
    }

    function test_series_markNeverResets_andCardsAppend() public {
        _place(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        _raceOnce0();
        _move(0, _one(-600, 1200, 10e18), 1, false);
        own[0].notifyHook();
        _noise(24, 1 hours, -5e16);
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        _move(0, _one(1800, 3000, 10e18), 1, false);
        own[0].notifyHook();
        RefereeLens.Card memory first = lens.card(address(own[0]), 1);
        assertEq(first.verdict, Layout.WIN);
        (int256 cum1, int256 mk1) = lens.series(address(own[0]));
        assertGt(cum1, 0);
        assertLe(cum1, first.cons);
        assertEq(mk1, cum1);
        assertEq(lens.race(hid, 0).flags & F_UNSEASONED, 0, "second twin held through the first race");
        _noise(24, 1 hours, -5e16);
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        assertEq(lens.cards(address(own[0])), 3);
        RefereeLens.Card memory second = _lastCard(address(own[0]));
        assertEq(second.verdict, Layout.LOSS, "leaving the price lost the twin's fees");
        (int256 cum2, int256 mk2) = lens.series(address(own[0]));
        assertEq(cum2, cum1 + second.cons);
        assertEq(mk2, mk1, "the mark never resets");
        RefereeLens.Card memory again = lens.card(address(own[0]), 1);
        assertEq(again.cons, first.cons, "entries are append-only");
        assertEq(again.end, first.end);
    }

    function test_eachVaultKeepsItsOwnRecord() public {
        MockOwner v2 = _newOwner();
        PoolKey memory k2 = PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)));
        v2.setKey(k2);
        v2.launch(P0);
        PoolId id2 = lens.poolOf(address(v2));
        _others(k2);
        _place(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        v2.modify(-600, 1200, 10e18, 0);
        _ranges(v2, -600, 1200);
        v2.notifyHook();
        own[0].notifyHook();
        v2.notifyHook();
        _next(HZN + 1);
        hook.settle(address(own[0]));
        hook.settle(address(v2));
        _move(0, _one(-600, 1200, 10e18), 1, false);
        own[0].notifyHook();
        v2.modify(-600, 1200, -10e18, 0);
        v2.modify(1800, 3000, 10e18, 0);
        _ranges(v2, 1800, 3000);
        v2.notifyHook();
        for (uint256 i; i < 24; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -5e16);
            _sw(k2, i % 2 == 0, -5e16);
        }
        _next(2);
        hook.settle(address(own[0]));
        hook.settle(address(v2));
        (int256 a,) = lens.series(address(own[0]));
        (int256 b,) = lens.series(address(v2));
        assertGt(a, 0, "vault 1 won");
        assertLt(b, 0, "vault 2 lost");
        assertEq(lens.race(id2, 0).flags & F_CLOSED, F_CLOSED);
    }

    function _ranges(MockOwner o, int24 lo, int24 hi) internal {
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](1);
        refs[0] = IRefereeSource.PositionRef(lo, hi, 0);
        o.setRanges(refs);
    }

    function test_outsideOwner_recordsOwnSeriesOnly() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _noise(6, 1 hours, -5e16);
        _at(lens.race(hid, 1).end + 1);
        hook.settle(address(own[1]));
        (int256 o,) = lens.series(address(own[1]));
        RefereeLens.Card memory k = _lastCard(address(own[1]));
        assertEq(o, k.cons < 0 ? k.cons : int256(0), "series moved by the card's own loss, never a gain");
        assertEq(k.seat, 1);
    }

    function test_doNothingMove_scoresAboutZero() public {
        _seatAll(false, 1);
        _move(0, _one(-600, 600, 10e18), 1, true);
        _lapseAt(-600, 600);
        _noise(24, 1 hours, -5e16);
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        RefereeLens.Card memory c = lens.card(address(own[0]), 0);
        uint256 bound = 1e12;
        assertLe(c.trade < 0 ? uint256(-c.trade) : uint256(c.trade), bound, "trade result within 1e-6 of value");
    }

    function _tickPair(uint256 seed) internal pure returns (uint256) {
        int256 span = int256(TickMath.MAX_TICK) * 2;
        int256 a = int256(seed % uint256(span)) - TickMath.MAX_TICK;
        int256 w = int256((seed >> 64) % 200_000) + 1;
        int256 b = a + w > TickMath.MAX_TICK ? int256(TickMath.MAX_TICK) : a + w;
        if (a >= b) a = b - 1;
        return uint256(uint24(int24(a))) | (uint256(uint24(int24(b))) << 24);
    }

    function testFuzz_closeNeverRevertsOnAnyStoredState(uint256[16] memory w) public pure {
        CloseIn memory c;
        uint256 hz = 600 + w[0] % (30 days - 599);
        uint256 mw = 1 + (w[0] >> 64) % (hz / 4);
        uint256 start = uint40(w[1]) >> 1;
        uint256 nT = (w[1] >> 64) % 3;
        uint256 tt = _tickPair(w[2]) | (_tickPair(w[2] >> 128) << 48);
        c.raceWord = start | ((start + hz) << 40) | ((start + hz - mw) << 80) | (uint256(uint24(w[3])) << 120)
            | (nT << 144) | (tt << 152);
        c.twinWord = tt | (uint256(uint80(w[4])) << 96) | (uint256(uint80(w[4] >> 80)) << 176);
        for (uint256 k; k < 4; k++) {
            c.twinGrowth[k] = w[5 + k];
        }
        (c.credit0, c.credit1, c.latch, c.liquidity) = (w[9], w[10], w[11], w[12]);
        (c.leftOutWord, c.excludedWord, c.openWord) = (w[13], w[15], w[3] >> 24);
        uint256 n = (w[0] >> 128) % 3;
        c.seatWord = (n << 168) | ((uint256(uint24(w[1] >> 128)) % 1_000_001) << 176);
        c.positionsWord = _tickPair(w[6] >> 3) | (_tickPair(w[7] >> 5) << 48);
        (c.idleWord, c.header, c.markWindow) = (w[8] >> 1, w[10] >> 3, mw);
        c.tickNow = int24(int256(w[11] % (2 * uint256(int256(TickMath.MAX_TICK)))) - TickMath.MAX_TICK);
        CloseOut memory o = ScoreLib.close(c);
        assertTrue(o.verdict >= Layout.WIN && o.verdict <= Layout.NO_CALL);
        assertLe(o.trade, 1e18);
        assertGe(o.trade, -1e18);
        assertLe(o.cons, 1e18);
        assertGe(o.cons, -1e18);
        assertLe(o.delta, 1e18);
        assertGe(o.delta, -1e18);
    }

    function _closeIn(uint256 cons, uint256 lane, uint256 excluded, uint256 idle)
        internal
        pure
        returns (CloseIn memory c)
    {
        uint256 start = 1000;
        uint256 end = start + 1 days;
        uint256 ms = end - 1800;
        uint256 fl = Layout.F_OPEN | Layout.F_FROZEN | Layout.F_MARK_START_LATCHED | Layout.F_LONG_START_LATCHED
            | Layout.F_LEFT_OUT;
        c.raceWord = start | (end << 40) | (ms << 80) | (fl << Layout.RACE_FLAGS_SHIFT);
        c.seatWord = uint256(1e6) << 176;
        c.markWindow = 1800;
        c.credit0 = 1;
        c.credit1 = (cons + 1) | (lane << 128);
        c.excludedWord = uint256(uint120(excluded)) << 120;
        c.idleWord = RangeMath.packIdle(0, idle);
    }

    function testFuzz_aGainNeverAboveFiveTimesTheRealFees(uint96 idle, uint96 cons, uint96 lane, uint96 excl)
        public
        pure
    {
        vm.assume(idle > 0);
        uint256 xf = bound(uint256(excl), 0, lane);
        CloseOut memory o = ScoreLib.close(_closeIn(cons, lane, xf, idle));
        if (o.delta <= 0) return;
        uint256 realFees = uint256(lane) - xf;
        uint256 d = o.realValue > o.consValue ? o.realValue : o.consValue;
        assertLe(
            uint256(o.delta),
            FullMath.mulDivRoundingUp(5 * realFees, 1e18, d) + 1,
            "a gain at most five times the real fees"
        );
        assertLe(
            uint256(o.delta) / 5,
            FullMath.mulDivRoundingUp(realFees, 1e18, d) + 1,
            "so pay, a fifth of it, is at most the fees"
        );
    }
}
