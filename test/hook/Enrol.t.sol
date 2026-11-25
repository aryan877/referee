// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Layout} from "../../src/core/libraries/Layout.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeReader} from "../../src/core/RefereeReader.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {MockOwner} from "../mocks/MockOwner.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract EnrolTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function _fresh(int24 lo, int24 hi, uint128 l) internal returns (MockOwner o) {
        o = _newOwner();
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](l == 0 ? 0 : 1);
        if (l != 0) {
            o.modify(lo, hi, int256(uint256(l)), 0);
            refs[0] = IRefereeSource.PositionRef(lo, hi, 0);
        }
        o.setRanges(refs);
    }

    function _refs1(MockOwner o, int24 lo, int24 hi, bytes32 salt) internal {
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](1);
        refs[0] = IRefereeSource.PositionRef(lo, hi, salt);
        o.setRanges(refs);
    }

    function test_enrol_seatsOwnerAndRecordsEnrolBlock() public {
        MockOwner o = _fresh(-600, 600, 10e18);
        _next(12);
        uint256 seat = hook.enrol(hkey, address(o));
        assertEq(seat, 1);
        assertEq(lens.seat(hid, 1).owner, address(o));
        assertEq(lens.seat(hid, 1).enrolBlock, _bn(), "scored from this block");
        assertEq(lens.seat(hid, 1).nPos, 1);
        assertEq(lens.seat(hid, 1).liquidity[0], 10e18);
        assertEq(PoolId.unwrap(lens.poolOf(address(o))), PoolId.unwrap(hid));
    }

    function test_enrol_throughAdapter() public {
        MockOwner o = _fresh(-600, 600, 10e18);
        o.setManagerFee(100_000);
        hook.enrol(hkey, address(o));
        assertEq(lens.seat(hid, 1).kept, 900_000);
    }

    function test_enrol_refusesUnknownPool() public {
        MockOwner o = _fresh(-600, 600, 10e18);
        PoolKey memory k = PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)));
        vm.expectRevert(RefereeHook.NoPool.selector);
        hook.enrol(k, address(o));
    }

    function test_enrol_refusesWithoutAnAdapter() public {
        RefereeHook h = _deployHook(address(0));
        vm.expectRevert(RefereeHook.BadAdapter.selector);
        h.enrol(hkey, address(0xBEEF));
    }

    function test_enrol_refusesSeatedOwner() public {
        vm.expectRevert(RefereeHook.AlreadySeated.selector);
        hook.enrol(hkey, address(own[0]));
        MockOwner o = _fresh(-600, 600, 10e18);
        hook.enrol(hkey, address(o));
        vm.expectRevert(RefereeHook.AlreadySeated.selector);
        hook.enrol(hkey, address(o));
    }

    function test_enrol_refusesZeroLiquidity() public {
        MockOwner o = _fresh(0, 0, 0);
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.enrol(hkey, address(o));
        _refs1(o, -600, 600, 0);
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.enrol(hkey, address(o));
    }

    function test_enrol_refusesBelowTwoPercent() public {
        MockOwner o = _fresh(-600, 600, 0.7e18);
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.enrol(hkey, address(o));
        MockOwner p = _fresh(-600, 600, 0.9e18);
        hook.enrol(hkey, address(p));
    }

    function test_enrol_refusesOutOfRangeOwner() public {
        MockOwner o = _fresh(1200, 2400, 50e18);
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.enrol(hkey, address(o));
    }

    function test_enrol_readerRefusals() public {
        MockOwner o = _fresh(-600, 600, 10e18);
        o.setPmOwner(address(0xBEEF));
        vm.expectRevert(RefereeReader.Refused.selector);
        reader.snapshot(hid, address(o), address(o), address(o));
        o.setPmOwner(address(0));
        IRefereeSource.PositionRef[] memory three = new IRefereeSource.PositionRef[](3);
        three[0] = IRefereeSource.PositionRef(-600, 600, 0);
        three[1] = IRefereeSource.PositionRef(-60, 60, 0);
        three[2] = IRefereeSource.PositionRef(-120, 120, 0);
        o.setRanges(three);
        vm.expectRevert(RefereeReader.Refused.selector);
        reader.snapshot(hid, address(o), address(o), address(o));
        IRefereeSource.PositionRef[] memory dup = new IRefereeSource.PositionRef[](2);
        dup[0] = IRefereeSource.PositionRef(-600, 600, 0);
        dup[1] = IRefereeSource.PositionRef(-600, 600, 0);
        o.setRanges(dup);
        vm.expectRevert(RefereeReader.Refused.selector);
        reader.snapshot(hid, address(o), address(o), address(o));
        _refs1(o, -600, 600, bytes32(uint256(1) << 48));
        vm.expectRevert(RefereeReader.Refused.selector);
        reader.snapshot(hid, address(o), address(o), address(o));
        _refs1(o, 600, -600, 0);
        vm.expectRevert(RefereeReader.Refused.selector);
        reader.snapshot(hid, address(o), address(o), address(o));
        _refs1(o, -600, 600, 0);
        o.setManagerFee(1_000_001);
        vm.expectRevert();
        reader.snapshot(hid, address(o), address(o), address(o));
        o.setManagerFee(0);
        o.setBroken(true);
        vm.expectRevert();
        reader.snapshot(hid, address(o), address(o), address(o));
    }

    function test_fourEmptyOwners_cannotLockOutVault() public {
        for (uint256 k; k < 4; k++) {
            MockOwner e = _fresh(0, 0, 0);
            vm.expectRevert(RefereeHook.Refused.selector);
            hook.enrol(hkey, address(e));
        }
        for (uint256 k; k < 4; k++) {
            MockOwner d = _fresh(-600, 600, 1);
            vm.expectRevert(RefereeHook.Refused.selector);
            hook.enrol(hkey, address(d));
        }
        assertEq(lens.seat(hid, 0).owner, address(own[0]));
        assertEq(lens.seat(hid, 1).owner, address(0));
        assertEq(lens.seat(hid, 2).owner, address(0));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-180, 780, 10e18), 1, false);
        own[0].notifyHook();
        assertEq(_flags(0) & F_OPEN, F_OPEN, "the vault races");
    }

    function test_displace_needsMoreThanTwiceShare() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        MockOwner b = _fresh(-600, 600, 3e18);
        hook.enrol(hkey, address(a));
        hook.enrol(hkey, address(b));
        MockOwner c = _fresh(-600, 600, 4e18);
        vm.expectRevert(RefereeHook.SeatsFull.selector);
        hook.enrol(hkey, address(c));
        MockOwner d = _fresh(-600, 600, 4.2e18);
        vm.expectEmit(true, true, true, true, address(hook));
        emit RefereeHook.Unseated(hid, 1, address(a), 1);
        uint256 seat = hook.enrol(hkey, address(d));
        assertEq(seat, 1, "took the smaller owner's seat");
        assertEq(lens.seat(hid, 1).owner, address(d));
        assertEq(lens.seat(hid, 2).owner, address(b));
        assertEq(PoolId.unwrap(lens.poolOf(address(a))), bytes32(0));
        vm.expectRevert(Layout.NotSeated.selector);
        hook.sync(address(a));
    }

    function test_displace_skipsOwnerWithOpenRace() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        MockOwner b = _fresh(-600, 600, 3e18);
        hook.enrol(hkey, address(a));
        hook.enrol(hkey, address(b));
        _next(HZN + 1);
        a.modify(-600, 600, -2e18, 0);
        a.modify(-180, 780, 2e18, 0);
        _refs1(a, -180, 780, 0);
        hook.sync(address(a));
        assertEq(_flags(1) & F_OPEN, F_OPEN);
        MockOwner d = _fresh(-600, 600, 6.5e18);
        uint256 seat = hook.enrol(hkey, address(d));
        assertEq(seat, 2, "racing owner kept its seat; the other one was displaced");
        _next(1);
        d.modify(-600, 600, -6.5e18, 0);
        d.modify(-120, 720, 6.5e18, 0);
        _refs1(d, -120, 720, 0);
        hook.sync(address(d));
        assertEq(_flags(2) & (F_OPEN | F_UNSEASONED), F_OPEN | F_UNSEASONED, "first race after enrolment");
        MockOwner e = _fresh(-600, 600, 60e18);
        vm.expectRevert(RefereeHook.SeatsFull.selector);
        hook.enrol(hkey, address(e));
    }

    function test_evict_zeroLiquidityAtOnce() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        a.modify(-600, 600, -2e18, 0);
        hook.evict(address(a));
        assertEq(lens.seat(hid, 1).owner, address(0));
        assertEq(PoolId.unwrap(lens.poolOf(address(a))), bytes32(0));
    }

    function test_noInTransactionFigureCanEvict_onlyZeroLiquidity() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        a.modify(-600, 600, -1.9e18, 0);
        _lp(hkey, -60, 60, 500e18, bytes32(uint256(95)));
        vm.expectRevert(RefereeHook.NotSmall.selector);
        hook.evict(address(a));
        _lpd(hkey, -60, 60, -500e18, bytes32(uint256(95)));
        _next(HZN + 1);
        _lp(hkey, -60, 60, 500e18, bytes32(uint256(95)));
        vm.expectRevert(RefereeHook.NotSmall.selector);
        hook.evict(address(a));
        assertEq(lens.seat(hid, 1).owner, address(a), "a small owner keeps its seat until a larger one displaces it");
        a.modify(-600, 600, -0.1e18, 0);
        hook.evict(address(a));
        assertEq(lens.seat(hid, 1).owner, address(0), "zero liquidity frees the seat at once");
    }

    function test_aPushInsideTheBlockCannotDisplace() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        MockOwner b = _fresh(-600, 600, 3e18);
        hook.enrol(hkey, address(a));
        hook.enrol(hkey, address(b));
        MockOwner c = _fresh(1200, 1800, 30e18);
        _next(12);
        _sw(hkey, true, -1e12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(1500));
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.enrol(hkey, address(c));
        assertEq(lens.seat(hid, 1).owner, address(a), "measured at the block's opening tick, c is out of range");
        _next(12);
        hook.enrol(hkey, address(c));
        assertEq(lens.seat(hid, 1).owner, address(c), "once the price opens a block there, c displaces a");
    }

    function test_evict_refusesLargeOwner() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        vm.expectRevert(RefereeHook.NotSmall.selector);
        hook.evict(address(a));
    }

    function test_evict_neverSeatZero() public {
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.evict(address(own[0]));
        vm.expectRevert(Layout.NotSeated.selector);
        hook.evict(address(0xDEAD));
    }

    function test_evict_refusesDuringRace_thenClosesAfterHorizon() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        _next(HZN + 1);
        a.modify(-600, 600, -2e18, 0);
        a.modify(-300, 900, 2e18, 0);
        _refs1(a, -300, 900, 0);
        hook.sync(address(a));
        assertEq(_flags(1) & F_OPEN, F_OPEN);
        a.modify(-300, 900, -2e18, 0);
        vm.expectRevert(RefereeHook.RaceOpen.selector);
        hook.evict(address(a));
        _next(HZN);
        hook.evict(address(a));
        assertEq(lens.cards(address(a)), 1, "race closed and scored before eviction");
        assertEq(lens.seat(hid, 1).owner, address(0));
    }

    function test_aFullExit_opensNoRace_andTheSeatIsFreeAtOnce() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        _next(HZN + 1);
        a.modify(-600, 600, -2e18, 0);
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.sync(address(a));
        assertEq(_flags(1) & F_OPEN, 0, "an empty holding is not a move to score");
        hook.evict(address(a));
        assertEq(lens.seat(hid, 1).owner, address(0));
    }

    function test_aMoveToDust_opensNoRace_andAMoveOutOfRangeDoes() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        _next(HZN + 1);
        a.modify(-600, 600, -2e18, 0);
        a.modify(-300, 900, 1e16, 0);
        _refs1(a, -300, 900, 0);
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.sync(address(a));
        assertEq(lens.seat(hid, 1).ticks[0], -600, "the seat keeps the holding it last scored");
        a.modify(-300, 900, -1e16, 0);
        a.modify(1200, 2400, 2e18, 0);
        _refs1(a, 1200, 2400, 0);
        hook.sync(address(a));
        assertEq(_flags(1) & F_OPEN, F_OPEN, "size counts wherever the range sits");
        assertEq(lens.race(hid, 1).twinTicks[0], -600);
    }

    function test_aSquatter_holdsAnOutsideSeatAcrossHorizons_withLiquidityOutOfRange_stated() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        hook.enrol(hkey, address(_fresh(-600, 600, 3e18)));
        int24 lo = 6000;
        a.modify(-600, 600, -2e18, 0);
        a.modify(lo, lo + 60, 2e18, 0);
        _refs1(a, lo, lo + 60, 0);
        _next(HZN + 1);
        hook.sync(address(a));
        for (uint256 h; h < 3; h++) {
            assertEq(_flags(1) & F_OPEN, F_OPEN, "racing, on a range no swap reaches");
            MockOwner big = _fresh(-600, 600, 40e18);
            uint256 seat = hook.enrol(hkey, address(big));
            assertEq(seat, 2, "a far larger owner takes seat 2, never the racing seat");
            assertEq(lens.seat(hid, 1).owner, address(a));
            _next(HZN + 1);
            big.modify(-600, 600, -40e18, 0);
            hook.evict(address(big));
            a.modify(lo, lo + 60, -2e18, 0);
            lo += 60;
            a.modify(lo, lo + 60, 2e18, 0);
            _refs1(a, lo, lo + 60, 0);
            _next(1);
            hook.sync(address(a));
        }
        assertEq(lens.seat(hid, 1).owner, address(a), "one sync at each horizon keeps the seat without end");
    }

    function test_evict_brokenSourceFallsBackToWatchedPositions() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        a.modify(-600, 600, -2e18, 0);
        a.setBroken(true);
        hook.evict(address(a));
        assertEq(lens.seat(hid, 1).owner, address(0));
    }

    function test_reenrolAfterEviction() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        a.modify(-600, 600, -2e18, 0);
        hook.evict(address(a));
        a.modify(-600, 600, 2e18, 0);
        assertEq(hook.enrol(hkey, address(a)), 1);
    }

    function test_aRaceCannotOpenWhereThePoolHasNoActiveLiquidity() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        _next(HZN + 1);
        _lpd(hkey, minU, maxU, -20e18, S_FULL);
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        a.modify(-600, 600, -2e18, 0);
        a.modify(1200, 2400, 2e18, 0);
        _refs1(a, 1200, 2400, 0);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(3000));
        assertEq(manager.getLiquidity(hid), 0, "nothing is active at the price");
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.sync(address(a));
    }
}
