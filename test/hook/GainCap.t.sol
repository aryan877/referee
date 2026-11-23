// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {RangeMath} from "../../src/libraries/RangeMath.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {ScoreLib} from "../../src/libraries/ScoreLib.sol";
import {CloseIn, CloseOut} from "../../src/types/RefereeTypes.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

abstract contract GainCapBase is RefereeBase {
    using StateLibrary for IPoolManager;

    uint256 constant F_VOID = 1 << 23;

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    function _noise(uint256 n, uint256 dt, int256 amt) internal {
        for (uint256 i; i < n; i++) {
            _next(dt);
            _sw(hkey, i % 2 == 0, amt);
        }
    }

    function _settle(uint256 i) internal returns (RefereeLens.Card memory c) {
        _at(lens.race(hid, i).end + 1);
        hook.settle(address(own[i]));
        c = lens.card(address(own[i]), lens.cards(address(own[i])) - 1);
    }

    function _cum(uint256 i) internal view returns (int256 cum) {
        (cum,) = lens.series(address(own[i]));
    }

    function _lanes(uint256 i, uint256 j) internal view returns (uint256 real, uint256 xf, uint256 cons) {
        uint256 rb = Layout.race(_baseSlot(), i);
        uint256 w = _sl(rb + Layout.R_CR + j);
        real = w >> 128;
        if (_flags(i) & F_LEFT_OUT != 0) xf = uint120(_sl(rb + Layout.R_EXCLUDED) >> (120 * j));
        cons = uint128(w) - 1;
    }

    function _frac(int256 v, RefereeLens.Card memory k) internal pure returns (int256) {
        return int256(FullMath.mulDiv(uint256(v), 1e18, k.realValue));
    }

    function _cap(uint256 i, uint256 j) internal view returns (int256) {
        (uint256 real, uint256 xf,) = _lanes(i, j);
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, i);
        int256 x = int256(real) - int256(xf) - 20 * int256(j == 0 ? l0 : l1);
        return x > 0 ? 5 * x : int256(0);
    }

    function _worth(int256 e0, int256 e1, int24 tick) internal pure returns (int256) {
        uint160 p = _sq(tick);
        uint256 a0 = e0 > 0 ? uint256(e0) : 0;
        uint256 a1 = e1 > 0 ? uint256(e1) : 0;
        uint256 b0 = e0 < 0 ? uint256(-e0) : 0;
        uint256 b1 = e1 < 0 ? uint256(-e1) : 0;
        return int256(RangeMath.value1(a0, a1, p)) - int256(RangeMath.value1(b0, b1, p));
    }

    function _capAtCentre(int256 e0, int256 e1) internal view returns (int256) {
        int24 ct = lens.race(hid, 0).centre;
        uint160 p = _sq(ct);
        uint256 d = _realAt(0, p);
        uint256 t = _twinAt(0, p);
        return _worth(e0, e1, ct) * 1e18 / int256(t > d ? t : d);
    }

    function _seasoned(int24 lo, int24 hi, uint128 l) internal {
        _place(0, _one(lo, hi, l), 1, false);
        own[0].notifyHook();
        _raceOnce0();
    }

    function _winningRace() internal {
        _seasoned(1200, 2400, 10e18);
        _move(0, _one(-600, 1200, 10e18), 1, false);
        own[0].notifyHook();
        for (uint256 i; i < 24; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -5e16);
        }
    }

    function _priceRace(int24 park) internal {
        _seasoned(-600, 600, 10e18);
        _move(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        _next(1 hours);
        _swTo(hkey, hid, _sq(park));
    }
}

contract GainCapTest is GainCapBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function test_aRaceWonOnPriceAlone_showsAWinAndCountsZero() public {
        _priceRace(900);
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & Layout.GAIN_BLOCK, 0, "nothing else blocks this gain");
        assertEq(k.verdict, Layout.WIN);
        assertGt(k.cons, 1e15, "the race beat its twin on price");
        assertEq(_cum(0), 0, "pay comes from fees only");
    }

    function test_aGainCountsUpToFiveTimesTheRealFees() public {
        _winningRace();
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.verdict, Layout.WIN);
        assertEq(k.flags & Layout.GAIN_BLOCK, 0);
        int256 cap = _capAtCentre(_cap(0, 0), _cap(0, 1));
        assertGt(cap, 0);
        assertApproxEqAbs(_cum(0), k.cons < cap ? k.cons : cap, 2, "the smaller of the result and the cap");
    }

    function test_aPriceGainOnTopOfFees_countsUpToFiveTimesTheFees() public {
        _seasoned(-1800, 1800, 15e18);
        _move(0, _one(300, 2400, 10e18), 1, false);
        own[0].notifyHook();
        _swTo(hkey, hid, _sq(2000));
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.verdict, Layout.WIN);
        assertEq(k.flags & Layout.GAIN_BLOCK, 0);
        int256 cap = _capAtCentre(_cap(0, 0), _cap(0, 1));
        assertGt(k.cons, cap, "the price gain is past the cap");
        assertApproxEqAbs(_cum(0), cap, 2, "and only five times the fees count");
    }

    function test_aPriceGainWithAThinStep_countsFiveTimesTheFeesLessTwentyTimesTheLeftOutCredit() public {
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _lpd(hkey, minU, maxU, -19e18, S_FULL);
        _seasoned(-1800, 1800, 15e18);
        _move(0, _one(300, 2400, 10e18), 1, false);
        own[0].notifyHook();
        _swTo(hkey, hid, _sq(240));
        _swTo(hkey, hid, _sq(2000));
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & F_THIN, F_THIN, "the dip below the range was thin");
        assertEq(k.flags & Layout.GAIN_BLOCK, 0);
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 0);
        assertGt(l0 + l1, 0);
        (uint256 a0, uint256 x0,) = _lanes(0, 0);
        (uint256 a1, uint256 x1,) = _lanes(0, 1);
        int256 whole = _capAtCentre(5 * (int256(a0) - int256(x0)), 5 * (int256(a1) - int256(x1)));
        int256 cap = _capAtCentre(_cap(0, 0), _cap(0, 1));
        assertGt(cap, 0);
        assertLt(cap, whole, "twenty times the left-out credit comes off the fees the cap is taken on");
        assertGt(k.cons, whole, "the price gain is past both");
        assertApproxEqAbs(_cum(0), cap, 2, "so the gain is five times the fees less twenty times that credit");
    }

    function test_feesPresentAtTheOpen_areNotFeesOfTheRace() public {
        _seasoned(-600, 600, 10e18);
        _noise(40, 1 hours, -1e18);
        _swTo(hkey, hid, _sq(300));
        _next(HZN + 1);
        (uint256 f0, uint256 f1) = _ownerFees(0);
        uint256 present = _value1(f0, f1, _sq(300));
        assertGt(present, 1e15, "fees earned before the race and left in the position");
        own[0].modify(1200, 2400, 10e18, 0);
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](2);
        refs[0] = IRefereeSource.PositionRef(-600, 600, 0);
        refs[1] = IRefereeSource.PositionRef(1200, 2400, 0);
        own[0].setRanges(refs);
        own[0].notifyHook();
        assertEq(_flags(0) & F_OPEN, F_OPEN);
        (uint256 l0,,) = _lanes(0, 0);
        (uint256 l1,,) = _lanes(0, 1);
        assertEq(l0 + l1, 0, "no fee of the race yet");
        _next(1 hours);
        _swTo(hkey, hid, _sq(450));
        RefereeLens.Card memory k = _settle(0);
        int256 cap = _capAtCentre(_cap(0, 0), _cap(0, 1));
        assertLt(cap, int256(present) / 2, "the race's own fees are a fraction of what it found in the position");
        assertLe(_cum(0), cap, "the fees present at the open count for nothing");
    }

    function test_aPriceGainOnClippedFees_countsFiveTimesTheFeesLeft() public {
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _lpd(hkey, minU, maxU, -19e18, S_FULL);
        _seasoned(-1800, -600, 15e18);
        _move(0, _one(0, 1200, 100e18), 1, false);
        own[0].notifyHook();
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(700));
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & Layout.GAIN_BLOCK, 0);
        (uint256 x0, uint256 x1) = _xf();
        assertGt(x0 + x1, 0, "the cap took most of the real fees");
        int256 cap = _capAtCentre(_cap(0, 0), _cap(0, 1));
        assertGt(k.cons, cap, "the price paid more");
        assertGt(cap, 0);
        assertApproxEqAbs(_cum(0), cap, 2, "and only five times the fees the clip left count");
    }

    function _xf() internal view returns (uint256 x0, uint256 x1) {
        uint256 w = _flags(0) & F_LEFT_OUT != 0 ? _sl(Layout.race(_baseSlot(), 0) + Layout.R_EXCLUDED) : 0;
        return (uint120(w), uint120(w >> 120));
    }

    function _zeroWorld(uint256 path, bool back, int24 park) internal returns (RefereeLens.Card memory k, int256 cum) {
        _seasoned(-600, 600, 10e18);
        _move(0, _one(240, 360, 100e18), 1, false);
        own[0].sweep();
        own[0].notifyHook();
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(park));
        RefereeLens.Race memory r = lens.race(hid, 0);
        _at(r.end - 61);
        _sw(hkey, true, -1);
        _at(r.end - 60);
        if (path != 0) {
            own[0].modify(240, 360, -100e18, 0);
            own[0].sweep();
            if (path == 1) own[0].notifyHook();
            if (path == 2) hook.sync(address(own[0]));
            if (path == 3) {
                _next(1);
                _sw(hkey, true, -1);
            }
        }
        if (back) {
            _at(r.end - 30);
            own[0].notifyHook();
            own[0].modify(240, 360, 250e18, 0);
            own[0].notifyHook();
        }
        k = _settle(0);
        cum = _cum(0);
    }

    function _thinInAWin(bool thinStep) internal returns (RefereeLens.Card memory k) {
        _seasoned(-1800, 1800, 15e18);
        _move(0, _one(-300, 900, 30e18), 1, false);
        own[0].notifyHook();
        _noise(12, 1 hours, -1e17);
        if (thinStep) {
            _swTo(hkey, hid, _sq(1201));
            _swTo(hkey, hid, _sq(300));
        }
        _noise(11, 1 hours, -1e17);
        k = _settle(0);
    }

    function test_aLateDeposit_cannotCountFeesItNeverEarned() public {
        _winningFlowRace();
        for (uint256 i; i < 23; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -5e16);
        }
        (uint256 f0, uint256 f1) = _posFees(hid, address(own[0]), -600, 1200, 0);
        _at(lens.race(hid, 0).end - 12);
        own[0].modify(-600, 1200, 20_000e18, 0);
        _sw(hkey, true, -1);
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & Layout.GAIN_BLOCK, 0);
        assertGt(_cum(0), 0);
        assertLe(_cum(0), 5 * int256(_value1(f0, f1, _sq(k.markTick))) + 1e6, "the cap is in the wei really earned");
    }

    function test_aThinStepInAWin_takesItsTwinCreditFromTheGainCap() public {
        uint256 snap = vm.snapshotState();
        RefereeLens.Card memory a = _thinInAWin(false);
        assertEq(a.verdict, Layout.WIN);
        assertEq(_leftCredit(0), 0);
        assertGt(_cum(0), 0, "without the thin step the gain counts");
        vm.revertToStateAndDelete(snap);
        RefereeLens.Card memory b = _thinInAWin(true);
        assertEq(b.flags & F_THIN, F_THIN);
        assertGt(_leftCredit(0), 0);
        assertEq(b.flags & Layout.GAIN_BLOCK, 0, "a thin step no longer blocks the gain outright");
        assertLe(_cum(0), _capAtCentre(_cap(0, 0), _cap(0, 1)) + 2, "five times the fees less twenty times its credit");
    }

    function test_aThinLoss_readsAsALoss() public {
        _place(0, _one(-600, 600, 200e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(1200, 2400, 50e18), 1, false);
        own[0].notifyHook();
        _next(60);
        _swTo(hkey, hid, _sq(320));
        _noise(12, 1 hours, -1e18);
        _swTo(hkey, hid, _sq(320));
        assertEq(_flags(0) & F_THIN, F_THIN);
        RefereeLens.Card memory k = _settle(0);
        assertLt(k.cons, 0);
        assertLt(k.trade, 0, "the trade result counts the thin steps' twin credit");
        assertEq(k.verdict, Layout.LOSS, "so the verdict reads a loss");
    }

    function test_aDustTail_staysOutOfTheThinWord() public {
        _seasoned(-600, 600, 10e18);
        _move(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        for (int24 t = -420; t <= 180; t += 60) {
            _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(10_000 + t))));
        }
        _next(12);
        _swTo(hkey, hid, _sq(-500));
        assertEq(_flags(0) & F_APPROX, F_APPROX);
        assertEq(_flags(0) & F_THIN, 0);
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, 0);
        assertEq(t0 + t1, 0, "a dust tail adds no left-out credit");
    }

    function testFuzz_aProRataExit_neverEmptiesARange(uint128 l, uint256 shares, uint256 s) public pure {
        s = bound(s, 2, type(uint128).max);
        shares = bound(shares, 1, s - 1);
        l = uint128(bound(l, 1, type(uint128).max));
        uint256 d = FullMath.mulDiv(l, shares, s);
        assertGt(
            uint256(l) - d, 0, "with dead shares every range keeps at least one unit, so a flow is never a held move"
        );
    }

    function test_aLeftOutWord_saturatesInsteadOfCarrying() public {
        _place(0, _one(-600, 600, 200e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(1200, 2400, 50e18), 1, false);
        own[0].notifyHook();
        _noise(2, 1 hours, -1e16);
        uint256 s = Layout.race(_baseSlot(), 0) + Layout.R_LEFT_CREDIT;
        uint256 top = type(uint120).max - 5;
        vm.store(address(hook), bytes32(s), bytes32(Layout.ALLOC | top));
        _next(12);
        _sw(hkey, true, -1e16);
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, 0);
        assertEq(t0, type(uint120).max, "the half saturates");
        assertEq(t1, 0, "and nothing carries into the other token");
    }

    function test_aSameSumRedistribution_seenInASwap_isHeldThenBlind() public {
        _seatAll(true, 2);
        _openRace(1, true);
        _noise(2, 1 hours, -1e16);
        own[1].modify(cur[1][0].lo, cur[1][0].hi, 2e18, 0);
        own[1].modify(cur[1][1].lo, cur[1][1].hi, -2e18, 0);
        _next(12);
        _sw(hkey, true, -1e12);
        assertEq(_flags(1) & Layout.F_HELD, Layout.F_HELD, "the sum is unchanged but the shape is not a flow");
        RefereeLens.Card memory k = _settle(1);
        assertEq(k.flags & Layout.F_HELD, Layout.F_HELD, "held at a swap, blocked at the close");
    }

    function test_aProportionalFlowOfTwoRanges_staysClean() public {
        _seatAll(true, 1);
        _openRace(0, true);
        _noise(2, 1 hours, -1e16);
        own[0].modify(cur[0][0].lo, cur[0][0].hi, int256(uint256(cur[0][0].L)), 0);
        own[0].modify(cur[0][1].lo, cur[0][1].hi, int256(uint256(cur[0][1].L)), 0);
        _next(12);
        _sw(hkey, true, -1e12);
        assertEq(_flags(0) & F_BLIND, 0);
    }

    function test_aLeftOutStep_countsRealLessTheCappedCredit() public {
        _place(0, _one(-600, 600, 200e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-120, 720, 5e18), 1, false);
        own[0].notifyHook();
        _next(60);
        (uint256 l0, uint256 x0, uint256 c0) = _lanes(0, 0);
        _sw(hkey, true, -1e16);
        assertEq(_flags(0) & F_THIN, F_THIN);
        (uint256 l1, uint256 x1, uint256 c1) = _lanes(0, 0);
        (uint256 t0,) = lens.leftOutCredit(hid, 0);
        uint256 capd = t0 + (t0 + 1) / 2;
        uint256 real = l1 - l0;
        assertGt(real, 0, "the real arm earned on the step");
        assertEq(x1 - x0, real, "its fee is left out");
        assertEq(c1 - c0, capd - real, "and the step counts min(0, real - capped credit), never the credit alone");
    }

    function _tailCredit(bool dust) internal returns (uint256 credit, uint256 flags) {
        _seasoned(-600, 600, 10e18);
        _move(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        if (dust) {
            for (int24 t = -420; t <= 180; t += 60) {
                _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(10_000 + t))));
            }
        }
        _next(12);
        (,, uint256 c1) = _lanes(0, 0);
        _swTo(hkey, hid, _sq(-500));
        (,, uint256 c2) = _lanes(0, 0);
        return (c2 - c1, _flags(0));
    }

    function test_aDustTail_costsAtMostOneAndAHalfTheTwinsShare() public {
        uint256 snap = vm.snapshotState();
        (uint256 exact,) = _tailCredit(false);
        vm.revertToStateAndDelete(snap);
        (uint256 tail, uint256 f) = _tailCredit(true);
        assertEq(f & F_APPROX, F_APPROX, "dust on five initialized ticks along the path");
        assertEq(_leftCredit(0), 0, "and it takes nothing from a gain");
        assertLe(
            tail, exact + exact / 2 + 1e12, "against the same swap replayed exactly, at most 1.5x the twin's share"
        );
    }

    function test_theGainCapIsAtTheKeptShare() public {
        own[0].setManagerFee(500_000);
        _seasoned(-1800, 1800, 15e18);
        _move(0, _one(300, 2400, 10e18), 1, false);
        own[0].notifyHook();
        _swTo(hkey, hid, _sq(2000));
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & Layout.GAIN_BLOCK, 0);
        int256 cap = _capAtCentre(_cap(0, 0) / 2, _cap(0, 1) / 2);
        assertGt(k.cons, cap);
        assertApproxEqAbs(_cum(0), cap, 2, "the owner's fee share never counts");
    }

    function _twoRaces(bool flowsFirst, uint256 second) internal returns (int256 cum) {
        _winningFlowRace();
        _noise(4, 1 hours, -1e16);
        if (flowsFirst) {
            own[0].modify(-600, 1200, 500e18, 0);
            own[0].notifyHook();
        }
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        if (flowsFirst) {
            own[0].modify(-600, 1200, -500e18, 0);
            own[0].sweep();
            own[0].notifyHook();
        }
        int256 first = _cum(0);
        _next(HZN + 1);
        _move(0, _one(-300, 900, 10e18), 1, false);
        own[0].sweep();
        own[0].notifyHook();
        _noise(12, 1 hours, -1e16);
        if (second == 1) {
            own[0].modify(-300, 900, 1e12, 0);
            own[0].notifyHook();
        } else if (second == 2) {
            hook.sync(address(own[0]));
        }
        _noise(11, 1 hours, -1e16);
        _settle(0);
        cum = _cum(0) - first;
    }

    function test_aSameSumRedistribution_noSwapSaw_isNotRead() public {
        _seatAll(true, 1);
        _openRace(0, true);
        _noise(2, 1 hours, -1e16);
        own[0].modify(cur[0][0].lo, cur[0][0].hi, 2e18, 0);
        own[0].modify(cur[0][1].lo, cur[0][1].hi, -2e18, 0);
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & F_BLIND, 0, "the close reads the snapshot and the lanes");
    }

    function _winningFlowRace() internal {
        _seasoned(1200, 2400, 10e18);
        _move(0, _one(-600, 1200, 10e18), 1, false);
        own[0].notifyHook();
    }

    function testFuzz_aGainIsNeverAboveTheRealFeesAtTheCentre(uint256 n, uint256 amt, uint256 park, bool wide) public {
        n = bound(n, 1, 12);
        amt = bound(amt, 1e12, 3e18);
        int24 end = int24(int256(bound(park, 0, 2400))) - 1200;
        _seasoned(-600, 600, 10e18);
        (int24 lo, int24 hi) = wide ? (int24(-1800), int24(1800)) : (int24(-120), int24(720));
        _move(0, _one(lo, hi, 10e18), 1, false);
        own[0].notifyHook();
        for (uint256 i; i < n; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -int256(amt));
        }
        _swTo(hkey, hid, _sq(end));
        RefereeLens.Card memory k = _settle(0);
        (uint256 f0, uint256 f1) = _posFees(hid, address(own[0]), lo, hi, 0);
        assertLe(k.verdict, Layout.NO_CALL);
        assertLe(
            _cum(0),
            _capAtCentre(5 * int256(f0), 5 * int256(f1)) + 2,
            "a gain never exceeds five times the fees really earned"
        );
    }
}
