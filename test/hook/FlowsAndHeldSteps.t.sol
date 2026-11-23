// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {RefereeReplay} from "../../src/RefereeReplay.sol";
import {RangeMath} from "../../src/libraries/RangeMath.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract FlowsAndHeldStepsTest is RefereeBase {
    using StateLibrary for IPoolManager;

    uint256 constant F_VOID = 1 << 23;
    uint256 constant F_HELD = 1 << 22;

    function setUp() public {
        _boot();
    }

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    function _noise(uint256 n, uint256 dt) internal {
        for (uint256 i; i < n; i++) {
            _next(dt);
            _sw(hkey, i % 2 == 0, -1e16);
        }
    }

    function _settle(uint256 i) internal returns (RefereeLens.Card memory c) {
        _at(lens.race(hid, i).end + 1);
        hook.settle(address(own[i]));
        c = lens.card(address(own[i]), lens.cards(address(own[i])) - 1);
    }

    function _raceAt(int24 park) internal returns (uint160 p) {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(6, 1 hours);
        p = _sq(park);
        _swTo(hkey, hid, p);
        _next(60);
    }

    function test_aFlowSeenInASwap_keepsTheResultAtTheOpenPrice() public {
        uint160 p = _raceAt(-300);
        int256 r1 = _resultAt(0, p);
        assertGt(r1 < 0 ? -r1 : r1, 1e12, "a race with a result");
        own[0].modify(-180, 780, 10e18, 0);
        cur[0][0].L += 10e18;
        _next(12);
        _sw(hkey, true, -1);
        assertEq(_flags(0) & F_BLIND, 0);
        assertApproxEqAbs(_resultAt(0, p), r1, 1e3, "doubling the holding at the flow's price moves nothing");
    }

    function test_aFlowSeenInATouch_keepsTheResultAtTheOpenPrice() public {
        uint160 p = _raceAt(-300);
        int256 r1 = _resultAt(0, p);
        own[0].modify(-180, 780, 25e18, 0);
        cur[0][0].L += 25e18;
        hook.sync(address(own[0]));
        assertEq(_flags(0) & F_BLIND, 0, "seat 0's unexplained change is a flow");
        assertApproxEqAbs(_resultAt(0, p), r1, 1e3, "a deposit seen by a touch moves nothing at its price");
    }

    function testFuzz_anyFlowAtAnyPrice_keepsTheResult(uint256 pct, uint256 tk, uint256 tm, bool viaSwap) public {
        pct = bound(pct, 10, 1000);
        if (pct < 100) viaSwap = true;
        int24 park = int24(int256(bound(tk, 0, 2400))) - 1200;
        uint160 p = _raceAt(park);
        uint160 m = viaSwap ? _sq(int24(int256(bound(tm, 0, 4800))) - 2400) : p;
        int256 r1 = _resultAt(0, m);
        int256 d = int256(uint256(cur[0][0].L)) * int256(pct) / 100 - int256(uint256(cur[0][0].L));
        if (d == 0) return;
        own[0].modify(-180, 780, d, 0);
        if (viaSwap) {
            _next(12);
            _sw(hkey, true, -1);
        }
        assertApproxEqAbs(_resultAt(0, m), r1, 1e5, "a flow of any size at any price moves nothing, at any mark");
    }

    function _thinRace() internal {
        _place(0, _one(-600, 600, 200e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(1200, 2400, 50e18), 1, false);
        own[0].notifyHook();
    }

    function test_aThinStep_countsItsLossCapped() public {
        _thinRace();
        _noise(6, 1 hours);
        assertEq(_flags(0) & F_THIN, F_THIN);
        (uint256 c0, uint256 c1) = lens.twinCons(hid, 0);
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, 0);
        assertGt(c0 + c1, 0, "a thin step counts the twin's credit against an idle real arm");
        assertLe(c0 + c1, (t0 + t1) * 3 / 2 + 24, "capped at one and a half times its trade share");
        RefereeLens.Card memory c = _settle(0);
        assertLt(c.cons, 0);
        (int256 cum,) = lens.series(address(own[0]));
        assertLt(cum, 0, "the loss counts");
    }

    function _lanes(uint256 i) internal view returns (uint256 cons, uint256 real) {
        (uint256 c0, uint256 c1) = lens.twinCons(hid, i);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, i);
        uint256 rb = Layout.race(_baseSlot(), i);
        real = (_sl(rb + Layout.R_CR) >> 128) + (_sl(rb + Layout.R_CR + 1) >> 128);
        real -= x0 + x1;
        cons = c0 + c1;
    }

    function test_aSelfSwap_countsALossNeverAGain() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours);
        for (int24 at = 300; at >= -400; at -= 700) {
            _swTo(hkey, hid, _sq(at));
            _next(12);
            (uint256 c1, uint256 r1) = _lanes(0);
            own[0].swapSelf(true, -1e16);
            (uint256 c2, uint256 r2) = _lanes(0);
            assertEq(_flags(0) & F_SELF, F_SELF);
            assertGe(c2 - c1, r2 - r1, "the owner's own swap never adds a gain");
            if (at < -180) assertGt(c2 - c1, r2 - r1, "and counts the twin's credit where the real arm earns less");
        }
    }

    function test_aHeldStep_countsItsLoss() public {
        _seatAll(true, 2);
        _openRace(1, true);
        _noise(2, 1 hours);
        Rg memory g = cur[1][1];
        own[1].modify(g.lo, g.hi, -int256(uint256(g.L)) / 2, 0);
        (uint256 c1,) = _lanes(1);
        _noise(3, 60);
        assertEq(_flags(1) & F_HELD, F_HELD);
        (uint256 c2,) = _lanes(1);
        assertGt(c2, c1, "a held step counts the twin's credit against what the snapshot earns");
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, 1);
        assertGt(t0 + t1, 0, "and is left out of both arms");
    }

    function _tailWorld(bool dust) internal returns (uint256 dc, uint256 flags) {
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        if (dust) {
            for (int24 t = -420; t <= 180; t += 60) {
                _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(10_000 + t))));
            }
        }
        _next(12);
        (uint256 c1,) = _lanes(0);
        _swTo(hkey, hid, _sq(-500));
        (uint256 c2,) = _lanes(0);
        assertEq(_flags(0) & F_THIN, 0);
        return (c2 - c1, _flags(0));
    }

    function test_anApproximateTail_countsItsLoss() public {
        uint256 snap = vm.snapshotState();
        (uint256 exact,) = _tailWorld(false);
        vm.revertToStateAndDelete(snap);
        (uint256 approx, uint256 f) = _tailWorld(true);
        assertEq(f & F_APPROX, F_APPROX, "past the replay's reach");
        assertGt(exact, 0);
        assertGe(approx, exact * 8 / 10, "the tail's twin credit counts against the idle real arm");
    }

    function _lapseTicks(bool bySwap) internal returns (int24 lo, int24 hi, uint256 start) {
        _seatAll(false, 1);
        uint256 lb = _bn() + 5;
        own[0].armHook(-600, 600, false, lb);
        if (bySwap) {
            vm.roll(lb + 40);
            vm.warp(_now() + 480);
            _swTo(hkey, hid, _sq(_tick(hid) + 100));
        } else {
            vm.roll(lb + 1);
            vm.warp(_now() + 12);
            own[0].lapseHook();
        }
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & F_LAPSE, F_LAPSE);
        return (r.twinTicks[0], r.twinTicks[1], r.start);
    }

    function test_theLapseCentre_isThePriceAtTheLapseBlock_whoeverOpensIt() public {
        uint256 snap = vm.snapshotState();
        (int24 a0, int24 a1,) = _lapseTicks(false);
        vm.revertToStateAndDelete(snap);
        (int24 b0, int24 b1,) = _lapseTicks(true);
        assertEq(b0, a0, "a swap moving the price 100 ticks forty blocks later opens it at the same centre");
        assertEq(b1, a1);
    }

    function test_anOutsideOwnersUnsyncedMove_isNotBlindAtAClose() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _noise(2, 1 hours);
        _move(1, _one(-2400, -1800, 9e18), 1, false);
        RefereeLens.Card memory c = _settle(1);
        assertEq(c.flags & F_BLIND, 0, "the close reads the stored holding of an outside owner");
    }

    function test_anEmptiedHoldingNoSwapSaw_isNotRead() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours);
        own[0].modify(-180, 780, -10e18, 0);
        RefereeLens.Card memory c = _settle(0);
        assertEq(c.flags & F_BLIND, 0, "the close reads no live holding: only a swap that sees it holds and blinds");
    }

    function test_anOverflowingFlowRatio_neverRevertsASwap() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours);
        vm.store(address(hook), bytes32(Layout.seat(_baseSlot(), 0) + Layout.S_LIVE), bytes32(uint256(1)));
        own[0].modify(-180, 780, 100e18, 0);
        _next(12);
        _sw(hkey, true, -1e12);
        assertEq(_flags(0) & F_BLIND, 0, "a live holding 2^64 times the snapshot never reverts a swap");
    }

    function _winningRace() internal {
        _place(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-600, 1200, 10e18), 1, false);
        own[0].notifyHook();
        for (uint256 i; i < 24; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -5e16);
        }
    }

    function test_aFullRealLaneSaturatesAndVoids() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours);
        uint256 x = Layout.race(_baseSlot(), 0) + Layout.R_CR;
        uint256 w = _sl(x);
        vm.store(address(hook), bytes32(x), bytes32(uint256(uint128(w)) | (uint256(type(uint128).max - 5) << 128)));
        _next(12);
        _sw(hkey, true, -1e16);
        assertEq(_sl(x) >> 128, type(uint128).max, "the real lane saturates");
        assertEq(_flags(0) & F_VOID, F_VOID, "and the race cannot be scored");
        _swTo(hkey, hid, _sq(-900));
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.verdict, Layout.NO_CALL);
        (int256 cum,) = lens.series(address(own[0]));
        assertEq(cum, 0, "a void race counts nothing");
    }

    function test_aReplayRevert_staysOutOfBothArms() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours);
        _swTo(hkey, hid, _sq(0));
        _next(12);
        vm.mockCallRevert(address(replay), abi.encodeWithSelector(RefereeReplay.replayCredit.selector), "boom");
        _swTo(hkey, hid, _sq(-300));
        assertEq(_flags(0) & F_APPROX, F_APPROX);
    }
}
