// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract FlagsTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function _noise(uint256 n, uint256 dt, int256 amt) internal {
        for (uint256 i; i < n; i++) {
            _next(dt);
            _sw(hkey, i % 2 == 0, amt);
        }
    }

    function _settleAt(uint256 i, uint256 t) internal returns (RefereeLens.Card memory c) {
        _at(t);
        hook.settle(i == 0 ? address(own[0]) : address(own[i]));
        address o = address(own[i]);
        c = lens.card(o, lens.cards(o) - 1);
    }

    function _winningRace(bool seasoned) internal {
        _place(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        if (seasoned) _raceOnce0();
        else _next(1 hours);
        _move(0, _one(-600, 1200, 10e18), 1, false);
        own[0].notifyHook();
    }

    function test_cleanWin_countsTheConservativeGain() public {
        _winningRace(true);
        assertEq(_flags(0) & F_UNSEASONED, 0);
        _noise(24, 1 hours, -5e16);
        RefereeLens.Card memory c = _settleAt(0, lens.race(hid, 0).end + 1);
        assertEq(c.verdict, Layout.WIN);
        assertGt(c.cons, 0);
        assertGe(c.trade, c.cons);
        assertEq(c.flags & Layout.GAIN_BLOCK, 0);
        (int256 cum, int256 mk) = lens.series(address(own[0]));
        assertGt(cum, 0);
        assertLe(cum, c.cons, "a clean win adds at most its conservative result");
        assertEq(mk, cum);
    }

    function test_unseasoned_firesOnFirstRace_andBlocksTheGain() public {
        _winningRace(false);
        assertEq(_flags(0) & F_UNSEASONED, F_UNSEASONED, "twin held under H");
        _noise(24, 1 hours, -5e16);
        RefereeLens.Card memory c = _settleAt(0, lens.race(hid, 0).end + 1);
        assertEq(c.verdict, Layout.WIN, "the verdict is still shown");
        (int256 cum,) = lens.series(address(own[0]));
        assertEq(cum, 0, "no gain counts");
    }

    function test_thin_firesWhereCapBinds_andLeavesNoFeeToCountAGainOn() public {
        _place(0, _one(-600, 600, 200e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(1200, 2400, 50e18), 1, false);
        own[0].notifyHook();
        _noise(6, 1 hours, -1e16);
        assertEq(_flags(0) & F_THIN, F_THIN, "cap binds: twin far over half the others");
        (uint256 th0, uint256 th1) = lens.leftOutCredit(hid, 0);
        assertGt(th0 + th1, 0, "left-out credit recorded");
        (uint256 c0, uint256 c1) = lens.twinCons(hid, 0);
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        assertEq(t0 + t1, 0, "thin steps never reach the trade bound");
        assertLe(c0 + c1, (th0 + th1) * 3 / 2 + 12, "and count at most 1.5x their trade share, as a loss");
        RefereeLens.Card memory c = _settleAt(0, lens.race(hid, 0).end + 1);
        assertEq(c.flags & F_THIN, F_THIN);
        (int256 cum,) = lens.series(address(own[0]));
        assertLe(cum, 0, "every fee was left out, so no gain counts");
    }

    function test_thin_doesNotFireOnOrdinaryRace() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(10, 1 hours, -1e16);
        assertEq(_flags(0) & F_THIN, 0);
    }

    function test_noCrowdRule_othersLiquidityChangesTheShareAndLeavesNothingOut() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(1, 12, -1e16);
        _lp(hkey, 0, 600, 9e18, bytes32(uint256(78)));
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        _noise(3, 12, -1e16);
        (uint256 t0b, uint256 t1b) = lens.twinTrade(hid, 0);
        assertGt(t0b + t1b, t0 + t1, "the twin is scored against the liquidity really there");
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 0);
        assertEq(l0 + l1, 0, "nothing is left out");
        _lpd(hkey, -1200, 1200, -12e18, S_CONC);
        _noise(2, 12, -1e16);
        (uint256 t0c, uint256 t1c) = lens.twinTrade(hid, 0);
        assertGt(t0c + t1c, t0b + t1b, "others leaving changes the share, nothing more");
    }

    function test_approx_firesAboveFourCrossings() public {
        _seatAll(false, 1);
        _openRace(0, false);
        for (int24 t = 360; t <= 660; t += 60) {
            _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(t))));
        }
        _next(12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(700));
        assertEq(_flags(0) & F_APPROX, F_APPROX, "more than four crossings in one swap");
        RefereeLens.Card memory c = _settleAt(0, lens.race(hid, 0).end + 1);
        assertEq(c.flags & F_APPROX, F_APPROX);
    }

    function test_approximateSwap_creditsItsTailInBothArms() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 60, -1e16);
        for (int24 t = 360; t <= 660; t += 60) {
            _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(t))));
        }
        (uint256 tw, uint256 cn, uint256 rf, uint256 xf0) = _credit(0);
        (uint256 o0, uint256 o1) = _ownerFees(0);
        _next(12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(700));
        assertEq(_flags(0) & F_APPROX, F_APPROX);
        (uint256 twb, uint256 cnb, uint256 rfb, uint256 xf) = _credit(0);
        (uint256 p0, uint256 p1) = _ownerFees(0);
        assertGt(twb, tw, "the replayed steps and the tail count in the twin's trade credit");
        assertGt(cnb, cn, "and in its strict credit");
        assertApproxEqAbs(rfb - rf, (p0 + p1) - (o0 + o1), 1, "the real arm books what the position earned");
        assertLe(xf - xf0, 16, "and leaves out only the rounding between that and the tail's pieces");
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 0);
        assertEq(l0 + l1, 0, "no piece of this tail is thin, so none enters the left-out rule");
        assertEq(Layout.GAIN_BLOCK & F_APPROX, 0, "APPROX alone never blocks a gain");
    }

    function test_approx_doesNotFireAtFourCrossings() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _lp(hkey, 360, 420, 1e15, bytes32(uint256(5)));
        _lp(hkey, 480, 540, 1e15, bytes32(uint256(6)));
        _next(12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(560));
        assertEq(_flags(0) & F_APPROX, 0);
    }

    function test_held_firesOnUnsyncedMoveSeenInSwap() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _move(0, _one(-60, 660, 10e18), 1, false);
        _noise(1, 12, -1e16);
        assertEq(_flags(0) & Layout.F_HELD, Layout.F_HELD, "a move nobody synced: its swaps are left out");
        assertEq(_racing(), 1, "still racing, not a second race");
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 0);
        assertEq(l0 + l1, 0, "the stored range is empty: c is zero and nothing is credited");
    }

    function test_blind_doesNotFireOnProportionalChange() public {
        _seatAll(false, 1);
        _openRace(0, false);
        own[0].modify(-180, 780, 5e18, 0);
        _noise(1, 12, -1e16);
        assertEq(_flags(0) & F_BLIND, 0);
    }

    function test_blind_aChangeNoSwapSaw_isNotReadAtTheClose() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 end = lens.race(hid, 0).end;
        _at(end + 1);
        own[0].modify(-180, 780, -10e18, 0);
        own[0].modify(-60, 600, 10e18, 0);
        _sw(hkey, true, -1e16);
        assertEq(_flags(0) & F_FROZEN, F_FROZEN);
        (,,,, uint256 realL,) = lens.latches(hid, 0);
        assertEq(realL, 10e18, "real arm at H keeps the stored state");
        hook.settle(address(own[0]));
        assertEq(_flags(0) & F_BLIND, 0, "the close reads no live holding");
    }

    function test_blind_proportionalExitBeforeFreeze_isNotBlind() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 end = lens.race(hid, 0).end;
        _at(end + 1);
        own[0].modify(-180, 780, -1e18, 0);
        _sw(hkey, true, -1e16);
        assertEq(_flags(0) & (F_FROZEN | F_BLIND), F_FROZEN, "a holder's exit after H does not blind the race");
        (,,,, uint256 realL,) = lens.latches(hid, 0);
        assertEq(realL, 10e18, "the freeze writes nothing: the close reads the flow");
        hook.settle(address(own[0]));
        assertEq(_flags(0) & F_BLIND, 0, "a proportional exit is no blind");
    }

    function test_self_ownersOwnSwapNotCredited() public {
        _seatAll(true, 2);
        _openRace(1, true);
        _noise(1, 12, -1e16);
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 1);
        (uint256 f0, uint256 f1) = lens.realFees(hid, 1);
        _next(12);
        own[1].swapSelf(false, -1e16);
        (uint256 t0b, uint256 t1b) = lens.twinTrade(hid, 1);
        (uint256 f0b, uint256 f1b) = lens.realFees(hid, 1);
        assertEq(t0b + t1b, t0 + t1, "twin not credited on the owner's own swap");
        assertGt(f1b, f1, "real fees still counted");
        assertEq(f0b, f0);
        assertEq(_flags(1) & F_SELF, F_SELF);
    }

    function test_self_strangerSwapDoesNotFire() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(4, 12, -1e16);
        assertEq(_flags(0) & F_SELF, 0);
    }

    function test_mark_spotPushedAtHorizon() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 end = lens.race(hid, 0).end;
        _at(end - 5 minutes);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(600));
        RefereeLens.Card memory c = _settleAt(0, end + 1);
        assertEq(
            c.flags & F_MARK, F_MARK, "a push held over the last five minutes, over 200 ticks from the 30-minute mark"
        );
        assertEq(c.tickAtH, 600);
    }

    function test_mark_aOneBlockPushAtHorizon_doesNotFire() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 end = lens.race(hid, 0).end;
        _at(end - 12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(600));
        RefereeLens.Card memory c = _settleAt(0, end + 1);
        assertEq(c.tickAtH, 600, "the tick at H is the pushed one");
        assertEq(c.flags & F_MARK, 0, "but held for 12 of the last 300 seconds it moves the short TWAP 12 ticks");
    }

    function test_mark_shortLatch_isTheCumulativeAtTheShortWindowsStart() public {
        _seatAll(false, 1);
        _openRace(0, false);
        RefereeLens.Race memory r = lens.race(hid, 0);
        uint256 sh = r.end - 5 minutes;
        int256 t0 = _tick(hid);
        _at(sh - 100);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(360));
        assertEq(_flags(0) & Layout.F_LH, 0, "not due before H - sw");
        _at(sh + 50);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(420));
        assertEq(_flags(0) & Layout.F_LH, Layout.F_LH, "latched by the first swap at or after H - sw");
        uint256 w = _sl(Layout.race(_baseSlot(), 0) + Layout.R_LATCH);
        int256 d;
        unchecked {
            d = int256(int56(uint56((w >> Layout.LATCH_H) - w)));
        }
        assertEq(
            d, t0 * int256(sh - 100 - r.markStart) + 360 * 100, "the tick cumulative at H - sw, from the mark start"
        );
        (uint256 cs,,,,, uint256 ch) = lens.latches(hid, 0);
        assertEq(cs, uint56(w), "the lens returns the mark start's latch");
        assertEq(ch, uint56(w >> Layout.LATCH_H), "and the short window's");
    }

    function test_mark_thirtyMinuteFarFromFourHour() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 end = lens.race(hid, 0).end;
        _at(end - 1 hours);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(600));
        RefereeLens.Card memory c = _settleAt(0, end + 1);
        assertEq(c.markTick, 600, "the 30-minute mark followed the move");
        assertEq(c.tickAtH, 600, "spot agrees with the mark");
        assertEq(c.flags & F_MARK, F_MARK, "but the 4-hour TWAP is 225 ticks away");
    }

    function test_mark_doesNotFireWithinThreshold() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 end = lens.race(hid, 0).end;
        _at(end - 1 hours);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(480));
        RefereeLens.Card memory c = _settleAt(0, end + 1);
        assertEq(c.flags & F_MARK, 0);
    }

    function test_lapse_winNeverCounts() public {
        _place(0, _one(-600, 1200, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _lapseAt(1800, 3000);
        _noise(24, 1 hours, -5e16);
        RefereeLens.Card memory c = _settleAt(0, lens.race(hid, 0).end + 1);
        assertEq(c.flags & F_LAPSE, F_LAPSE);
        assertEq(c.verdict, Layout.WIN, "keeping the range beat the move not made");
        (int256 cum,) = lens.series(address(own[0]));
        assertEq(cum, 0, "a lapse's gain never counts");
    }

    function test_flaggedRace_neverAddsGain() public {
        _winningRace(true);
        _next(12);
        own[0].swapSelf(true, -1e15);
        _noise(24, 1 hours, -5e16);
        RefereeLens.Card memory c = _settleAt(0, lens.race(hid, 0).end + 1);
        assertEq(c.flags & F_SELF, F_SELF);
        assertEq(c.verdict, Layout.WIN);
        (int256 cum,) = lens.series(address(own[0]));
        assertEq(cum, 0);
    }
}
