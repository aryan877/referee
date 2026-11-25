// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {RaceLib} from "../../src/core/libraries/RaceLib.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {CreditMath} from "../../src/core/libraries/CreditMath.sol";
import {Step} from "../../src/core/types/RefereeTypes.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";
import {RaceWorldBase} from "../attack/FlashFlows.t.sol";

contract RaceOrderingTest is RaceWorldBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _noCommit() internal {
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.RaceOpen.selector);
        vault.commit(-120, 120);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.RaceOpen.selector);
        vault.commitFullRange();
    }

    function test_aCommitWhileARaceRuns_reverts_untilItCloses() public {
        _openRace(-120, 120);
        _noCommit();
        uint256 end = _vaultRace().end;
        _at(end - 1);
        _noCommit();
        _at(end);
        vm.prank(CURATOR);
        vault.commitFullRange();
        assertEq(lens.cards(address(vault)), 1, "a commit past H settles the race and is free again");
    }

    function test_aLapseRaceRunning_alsoBlocksACommit() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 231);
        _sw(hkey, true, -1e12);
        assertEq(_vaultRace().flags & (F_LAPSE | F_OPEN), F_LAPSE | F_OPEN);
        _noCommit();
        vault.lapse();
        _noCommit();
        assertEq(vault.commitment().state, 0);
    }

    function test_noRaceCanRunAtALapseBlock_soALapseOpensOnNothing() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 231);
        vault.lapse();
        RefereeLens.Race memory r = _vaultRace();
        assertEq(r.flags & (F_LAPSE | F_OPEN), F_LAPSE | F_OPEN);
        assertEq(lens.cards(address(vault)), 0, "nothing closed first");
        _noCommit();
        _at(r.end + 1);
        vault.accrue();
        assertEq(lens.cards(address(vault)), 1);
        vm.prank(CURATOR);
        vault.commit(-120, 120);
    }

    function test_aPendingCommitStillReverts_whatEverTheKind() public {
        _commit(-120, 120);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.Armed.selector);
        vault.commitFullRange();
    }

    function test_exitsRunInARaceAndCommitsDoNot() public {
        _openRace(-120, 120);
        _noCommit();
        uint256 sh = vault.balanceOf(CURATOR);
        _withdraw(CURATOR, sh);
        assertEq(vault.balanceOf(CURATOR), 0, "depositors can still exit at any time");
    }

    function _mintAtH(bool whale, bool commitTries) internal returns (uint256 minted, uint256 s0) {
        _raceTheLaunch();
        _winRace();
        s0 = vault.totalSupply();
        if (whale) _deposit(ALICE, 1000 * s0);
        if (commitTries) {
            vm.prank(CURATOR);
            vm.expectRevert(RaceLib.RaceOpen.selector);
            vault.commitFullRange();
        }
        _settleVault();
        minted = vault.balanceOf(address(vault));
    }

    function test_aWhaleAndAMidRaceCommit_cannotRaiseAMint() public {
        uint256 snap = vm.snapshotState();
        (uint256 a,) = _mintAtH(false, false);
        vm.revertToStateAndDelete(snap);
        (uint256 b, uint256 s0) = _mintAtH(true, true);
        assertGt(a, 0);
        assertEq(b, a, "before: 1,001 times the honest mint, 1.07% of the first supply");
        assertLe(b * 100, s0);
    }

    function test_aParkPassesThroughAScoredRaceFirst() public {
        _openRace(-120, 120);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.RaceOpen.selector);
        vault.commitFullRange();
        _at(_vaultRace().end - 201);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.RaceOpen.selector);
        vault.commitFullRange();
        _at(_vaultRace().end + 1);
        vault.accrue();
        uint256 c = _bn();
        vm.prank(CURATOR);
        vault.commitFullRange();
        _seedDueAt(c, vault.commitId(), c + 10);
        _rollTo(c + 10);
        _exec(EXEC);
        RefereeLens.Race memory park = _vaultRace();
        assertEq(park.flags & F_OPEN, F_OPEN, "the park is a race");
        assertEq(park.twinTicks[0], 180, "its twin is the holding it left, not the full range");
        assertEq(lens.seat(hid, 0).ticks[0], minU);
        _noise(6, 1 hours, -1e16);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.seat, 0);
        assertLt(_cumV(), 1, "and a park far from the fees it left is scored as what it is");
    }

    function test_thePlanNeverSettles_noRaceCanBeDueAtAnExecute() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        uint256 cards = lens.cards(address(vault));
        (, int256 mark) = lens.series(address(vault));
        _exec(EXEC);
        (, int256 mark2) = lens.series(address(vault));
        assertEq(lens.cards(address(vault)), cards, "nothing to close");
        assertEq(mark2, mark);
    }
}

contract RaceOrderingHookTest is RefereeBase {
    function setUp() public {
        _boot();
    }

    function test_seatZeroCannotMoveInARace_andCannotArmInOne() public {
        _seatAll(false, 1);
        _openRace(0, false);
        vm.expectRevert(RaceLib.RaceOpen.selector);
        own[0].notifyHook();
        vm.expectRevert(RaceLib.RaceOpen.selector);
        own[0].armHook(-120, 120, false, _bn() + 5);
    }

    function test_anOutsideOwnerRefilledAfterAnExit_isRacedAgainstItsLastScoredHolding() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _at(lens.race(hid, 1).end + 1);
        hook.settle(address(own[1]));
        _remove(1, true);
        own[1].setRanges(new IRefereeSource.PositionRef[](0));
        vm.expectRevert(RaceLib.Refused.selector);
        hook.sync(address(own[1]));
        _place(1, _one(-720, 720, 8e18), 1, true);
        hook.sync(address(own[1]));
        RefereeLens.Race memory r = lens.race(hid, 1);
        assertEq(r.flags & Layout.F_OPEN, Layout.F_OPEN);
        assertEq(r.twinTicks[0], -240, "the twin is the last holding it was scored on");
        _next(60);
        _move(1, _one(-840, 840, 8e18), 1, true);
        hook.sync(address(own[1]));
        assertEq(lens.race(hid, 1).flags & F_BLIND, F_BLIND, "a move inside the race blinds it");
    }

    function test_aLapseWithNoEarlierSwap_centresOnSpot() public {
        _seatAll(false, 1);
        _next(15 minutes);
        uint256 lb = _bn() + 5;
        own[0].armHook(-120, 120, false, lb);
        vm.roll(lb + 3);
        vm.warp(_now() + 60);
        int24 t = _tick(hid);
        own[0].lapseHook();
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.twinTicks[0], (t / SP) * SP - 120);
        assertEq(r.flags & F_LAPSE, F_LAPSE);
        assertEq(lens.header(hid).lapseArmed, false);
    }

    function test_theFirstSwapAtTheLapseBlock_opensItAtThatBlocksOpen() public {
        _seatAll(false, 1);
        _next(15 minutes);
        uint256 lb = _bn() + 5;
        own[0].armHook(-120, 120, false, lb);
        vm.roll(lb);
        vm.warp(_now() + 60);
        int24 t = _tick(hid);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(t + 400));
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & (F_LAPSE | F_OPEN), F_LAPSE | F_OPEN);
        assertEq(r.twinTicks[0], (t / SP) * SP - 120, "the swap that opens it cannot steer it");
        assertEq(uint256(r.end), _now() + HZN);
    }

    function testFuzz_theStepAtTheOpeningSize_neverOverflows_insideThePoolManagersLimits(
        uint256 liq,
        uint256 live,
        uint256 open,
        uint256 fee
    ) public pure {
        liq = bound(liq, 1, type(uint128).max);
        live = bound(live, 0, liq);
        open = bound(open, 0, type(uint128).max);
        fee = bound(fee, 0, type(uint128).max);
        Step memory s = CreditMath.atMoveSize(Step(0, 0, 0, 0, uint128(liq), fee, 0), live, open);
        uint256 l = liq - live + open;
        assertEq(
            s.liquidity, l > type(uint128).max ? type(uint128).max : l, "the pool with the owner at the opening size"
        );
        assertEq(s.fee, CreditMath.scaleUp(fee, s.liquidity, liq), "the fee scaled to that pool, rounded up");
        if (s.liquidity != 0) CreditMath.realExcess(s.fee, 0, open, liq - live, s.liquidity);
    }
}
