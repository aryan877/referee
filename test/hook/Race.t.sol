// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract RaceTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function test_notify_firstSnapshotOpensNothing() public {
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        assertEq(_flags(0) & F_OPEN, 0);
        assertEq(lens.seat(hid, 0).nPos, 1);
        assertEq(lens.seat(hid, 0).heldSince, type(uint40).max, "a first holding was never raced");
        hook.sync(address(own[0]));
        assertEq(_racing(), 0, "a sync is not a move");
    }

    function test_notify_notSeatedReverts() public {
        vm.expectRevert(Layout.NotSeated.selector);
        hook.recordMove(uint160(1 << 96), 0);
        vm.expectRevert(Layout.NotSeated.selector);
        hook.sync(address(0xBEEF));
        vm.expectRevert(Layout.NotSeated.selector);
        hook.settle(address(0xBEEF));
    }

    function test_swapNeverOpensRace_notifyDoes() public {
        _seatAll(false, 3);
        _move(0, _moved(false)[0], 1, true);
        _next(12);
        _sw(hkey, true, -1e16);
        assertEq(_racing(), 0, "no racing bit after the swap");
        assertEq(_flags(0) & F_OPEN, 0, "no race opened in the swap");
        own[0].notifyHook();
        assertEq(_racing(), 1, "notify opened the race");
        assertEq(_flags(0) & F_OPEN, F_OPEN);
        _move(2, _moved(false)[2], 1, true);
        _next(12);
        _sw(hkey, false, -1e16);
        assertEq(_racing(), 1, "another owner's unsynced move opens nothing");
        hook.sync(address(own[2]));
        assertEq(_racing(), 5, "sync opened it");
    }

    function test_race_isExactlyH_markWindowLatched() public {
        _seatAll(false, 1);
        _raceOnce0();
        _openRace(0, false);
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.start, _now());
        assertEq(r.end - r.start, HZN);
        assertEq(r.end - r.markStart, MW);
        assertEq(r.flags & F_UNSEASONED, 0, "held for H: seasoned");
        assertEq(r.nTwin, 1);
        assertEq(r.twinTicks[0], -600);
        assertEq(r.twinTicks[1], 600);
        assertEq(
            Layout.nextRaceEvent(_sl(Layout.raceSlot(_baseSlot(), 0))),
            r.end - 4 hours,
            "first due event is the 4-hour latch"
        );
        assertEq(lens.header(hid).nextEvent, _nextEvent(hid, r.end - 4 hours), "or the checkpoint, if earlier");
    }

    function test_theCheckpointStaysScheduled_acrossARaceThatOpensAndCloses() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _next(HZN + 1);
        hook.settle(address(own[0]));
        assertEq(lens.header(hid).nextEvent, _checkpointDue(hid), "a close schedules the next checkpoint");
        _sw(hkey, true, -1e14);
        (,,, uint256 newer) = lens.anchor(hid);
        assertEq(newer, _now(), "the first swap after it fell due moves it");
    }

    function test_moveDuringRace_isRefused_noSecondRace() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 start = lens.race(hid, 0).start;
        _noise(3, 60, -1e16);
        vm.expectRevert(RefereeHook.RaceOpen.selector);
        own[0].notifyHook();
        assertEq(lens.race(hid, 0).start, start, "same race");
        assertEq(_racing(), 1);
        assertEq(lens.cards(address(own[0])), 0);
    }

    function test_flowSeenInSwap_leavesTheTwinAndTheSnapshot() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 tl = lens.race(hid, 0).twinL[0];
        _noise(1, 12, -1e16);
        own[0].modify(-180, 780, 3e18, 0);
        _noise(1, 12, -1e16);
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & F_BLIND, 0, "proportional is not BLIND");
        assertEq(r.twinL[0], tl, "the twin stays at its opening size");
        assertEq(lens.seat(hid, 0).liquidity[0], 10e18, "and the snapshot");
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        assertGt(t0 + t1, 0, "credit per opening unit");
    }

    function test_horizon_freezesCredits_thenSettle() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(10, 600, -1e16);
        RefereeLens.Race memory r = lens.race(hid, 0);
        _at(r.end - 4 hours + 5);
        _sw(hkey, true, -1e16);
        assertEq(_flags(0) & F_LONG_START_LATCHED, F_LONG_START_LATCHED, "4-hour latch by the first swap after it");
        _at(r.markStart + 5);
        _sw(hkey, true, -1e16);
        assertEq(
            _flags(0) & F_MARK_START_LATCHED, F_MARK_START_LATCHED, "mark-start latched by the first swap after it"
        );
        assertEq(lens.header(hid).nextEvent, _nextEvent(hid, r.end - 5 minutes), "next, the short window's start");
        _noise(12, 120, -1e16);
        _at(r.end + 7);
        _sw(hkey, true, -2e16);
        uint256 fl = _flags(0);
        assertEq(fl & F_FROZEN, F_FROZEN, "frozen by the first swap after H");
        assertEq(
            fl & Layout.F_SHORT_START_LATCHED,
            Layout.F_SHORT_START_LATCHED,
            "and the short window's start latched by the same swap"
        );
        assertEq(_racing(), 0, "frozen race leaves the racing mask");
        assertEq(lens.header(hid).open, 0);
        bytes32 credits = _credits0();
        _noise(5, 60, -1e16);
        assertEq(_credits0(), credits, "twin and real accrual stop at H");
        hook.settle(address(own[0]));
        assertEq(lens.cards(address(own[0])), 1, "one scorecard entry");
        RefereeLens.Card memory c = lens.card(address(own[0]), 0);
        assertEq(c.start, r.start);
        assertEq(c.end, r.end);
        assertEq(c.horizon, HZN);
        assertTrue(c.verdict >= 1 && c.verdict <= 3);
        assertEq(_flags(0) & F_OPEN, 0, "closed");
        assertEq(_flags(0) & F_CLOSED, F_CLOSED);
        (int256 cum, int256 mk) = lens.series(address(own[0]));
        assertGe(mk, cum);
        vm.expectRevert(RefereeHook.NotDue.selector);
        hook.settle(address(own[0]));
    }

    function test_theShortWindowsStart_isLatchedByTheFirstSwapAfterIt() public {
        _seatAll(false, 1);
        _openRace(0, false);
        RefereeLens.Race memory r = lens.race(hid, 0);
        uint256 shortStart = r.end - Layout.shortWindow(r.end - r.markStart);
        _at(shortStart - 1 minutes);
        _sw(hkey, true, -1e16);
        assertGt(_checkpointDue(hid), shortStart + 5, "the next checkpoint falls after the short window's start");
        assertEq(lens.header(hid).nextEvent, shortStart, "so the next event is the short window's start");
        _at(shortStart + 5);
        _sw(hkey, false, -1e16);
        assertEq(
            _flags(0) & Layout.F_SHORT_START_LATCHED,
            Layout.F_SHORT_START_LATCHED,
            "latched by the first swap after it, before the race ends"
        );
    }

    function _credits0() internal view returns (bytes32) {
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        (uint256 c0, uint256 c1) = lens.twinCons(hid, 0);
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        return keccak256(abi.encode(t0, t1, c0, c1, f0, f1));
    }

    function test_freeze_firstSwapAtExactlyH() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 end = lens.race(hid, 0).end;
        _at(end - 1);
        _sw(hkey, true, -1e15);
        assertEq(_flags(0) & F_FROZEN, 0, "one second before H the race still credits");
        _at(end);
        _sw(hkey, false, -1e15);
        assertEq(_flags(0) & F_FROZEN, F_FROZEN, "a swap at exactly H freezes it");
    }

    function test_settle_beforeHorizonReverts() public {
        _seatAll(false, 1);
        vm.expectRevert(RefereeHook.NotDue.selector);
        hook.settle(address(own[0]));
        _openRace(0, false);
        _next(HZN - 1);
        vm.expectRevert(RefereeHook.NotDue.selector);
        hook.settle(address(own[0]));
        _next(1);
        hook.settle(address(own[0]));
    }

    function test_settleAtHPlus1s_equalsSettleAtHPlus1d() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(8, 3 hours, -1e16);
        uint256 end = lens.race(hid, 0).end;
        _at(end + 1);
        _sw(hkey, true, -1e16);
        uint256 snap = vm.snapshotState();
        hook.settle(address(own[0]));
        RefereeLens.Card memory a = lens.card(address(own[0]), 0);
        vm.revertToStateAndDelete(snap);
        for (uint256 i; i < 6; i++) {
            _next(4 hours);
            _sw(hkey, i % 2 == 1, -5e16);
        }
        hook.settle(address(own[0]));
        RefereeLens.Card memory b = lens.card(address(own[0]), 0);
        assertEq(a.trade, b.trade);
        assertEq(a.cons, b.cons);
        assertEq(a.markTick, b.markTick);
        assertEq(a.verdict, b.verdict);
        assertEq(a.flags, b.flags);
    }

    function test_moveAtHPlus1s_scoresPreMovePositions_opensNewRace() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(4, 1 hours, -1e16);
        uint256 end = lens.race(hid, 0).end;
        _at(end + 1);
        _move(0, _one(0, 1200, 10e18), 1, true);
        own[0].notifyHook();
        assertEq(lens.cards(address(own[0])), 1, "old race closed first");
        RefereeLens.Card memory c = lens.card(address(own[0]), 0);
        assertEq(c.end, end);
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & F_OPEN, F_OPEN, "the move opened a new race");
        assertEq(r.start, _now());
        assertEq(r.flags & F_UNSEASONED, 0, "its twin is the set held through the last race");
        assertEq(r.twinTicks[0], -180);
        assertEq(r.twinTicks[1], 780);
    }

    function test_mark_equalsReferenceTwap() public {
        _seatAll(false, 1);
        _openRace(0, false);
        int24 t = _tick(hid);
        uint256 end = lens.race(hid, 0).end;
        _at(end + 1);
        hook.settle(address(own[0]));
        RefereeLens.Card memory c = lens.card(address(own[0]), 0);
        assertEq(c.markTick, t, "no swap after open: mark = the tick");
        assertEq(c.tickAtH, t);
        assertEq(c.flags & F_MARK, 0);
    }

    function test_mark_computedFromLatches_matchesHandTwap() public {
        _seatAll(false, 1);
        _openRace(0, false);
        RefereeLens.Race memory r = lens.race(hid, 0);
        _at(r.markStart - 600);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(360));
        _at(r.markStart + 600);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(420));
        _at(r.end + 1);
        _sw(hkey, true, -1e12);
        int256 expect = (int256(360) * 600 + int256(420) * 1200) / 1800;
        hook.settle(address(own[0]));
        assertEq(lens.card(address(own[0]), 0).markTick, expect, "30-minute TWAP ending at H");
    }

    function test_noSwapAfterH_notifyClosesOnSnapshot() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(6, 1 hours, -1e16);
        uint256 end = lens.race(hid, 0).end;
        _at(end + 2 days);
        own[0].notifyHook();
        assertEq(lens.cards(address(own[0])), 1);
        assertEq(_flags(0) & F_FROZEN, 0, "never frozen: closed on the stored state");
        assertEq(lens.card(address(own[0]), 0).end, end);
    }

    function test_racingMask_matchesOpenRaces() public {
        _seatAll(false, 3);
        _openRace(0, false);
        _openRace(1, false);
        _openRace(2, false);
        assertEq(_racing(), 7);
        assertEq(lens.header(hid).open, 7);
        _at(lens.race(hid, 1).end + 1);
        hook.settle(address(own[1]));
        assertEq(_racing(), 5);
        assertEq(lens.header(hid).open, 5);
        _sw(hkey, true, -1e16);
        assertEq(_racing(), 0, "the rest froze");
        hook.settle(address(own[0]));
        hook.settle(address(own[2]));
        assertEq(lens.header(hid).nextEvent, _checkpointDue(hid), "with every race closed, only the checkpoint is due");
    }

    function test_idleOwners_swapTouchesOnlyHeaderAndRing() public {
        _seatAll(true, 3);
        _next(12);
        uint256 B = _baseSlot();
        vm.record();
        _sw(hkey, true, -1e16);
        (bytes32[] memory reads, bytes32[] memory writes) = vm.accesses(address(hook));
        for (uint256 k; k < reads.length; k++) {
            uint256 s = uint256(reads[k]);
            assertTrue(
                s == B || s == B + Layout.CHECKPOINT_WORD
                    || (s >= B + Layout.RING_WORD && s < B + Layout.RING_WORD + Layout.RING_SIZE),
                "reads header, anchor and ring only"
            );
        }
        for (uint256 k; k < writes.length; k++) {
            uint256 s = uint256(writes[k]);
            assertTrue(
                s == B || s == B + Layout.CHECKPOINT_WORD
                    || (s >= B + Layout.RING_WORD && s < B + Layout.RING_WORD + Layout.RING_SIZE),
                "writes header, anchor and ring only"
            );
        }
        vm.record();
        _sw(hkey, false, -1e16);
        (reads, writes) = vm.accesses(address(hook));
        for (uint256 k; k < reads.length; k++) {
            assertEq(uint256(reads[k]), B, "later swap reads only the header");
        }
        assertEq(writes.length, 0, "later swap writes nothing");
    }

    function test_lapse_opensLapseRace_againstMoveNotMade() public {
        _seatAll(false, 1);
        _lapseAt(-60, 660);
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & F_LAPSE, F_LAPSE);
        assertEq(r.flags & F_OPEN, F_OPEN);
        assertEq(r.twinTicks[0], -60);
        assertEq(r.twinTicks[1], 660);
        assertGt(r.twinL[0], 0, "value-matched virtual range");
        vm.expectRevert(RefereeHook.RaceOpen.selector);
        own[0].armHook(-60, 660, false, _bn() + 1);
        _noise(3, 1 hours, -1e16);
        _at(r.end + 1);
        hook.settle(address(own[0]));
        RefereeLens.Card memory c = lens.card(address(own[0]), 0);
        assertEq(c.flags & F_LAPSE, F_LAPSE);
        (int256 cum,) = lens.series(address(own[0]));
        assertLe(cum, 0, "a lapse never adds a gain");
    }

    function test_lapse_onlySeatZeroAndAFutureLapseBlock() public {
        _seatAll(false, 2);
        vm.prank(address(own[1]));
        vm.expectRevert(RefereeHook.NotVault.selector);
        hook.arm(-60, 660, false, _bn() + 1);
        vm.prank(address(own[1]));
        vm.expectRevert(RefereeHook.NotVault.selector);
        hook.lapse();
        vm.prank(address(own[0]));
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.arm(-60, 660, false, _bn());
        vm.prank(address(own[0]));
        hook.arm(-60, 660, false, _bn() + 1);
        vm.prank(address(own[0]));
        vm.expectRevert(RefereeHook.Armed.selector);
        hook.arm(-60, 660, false, _bn() + 1);
    }
}
