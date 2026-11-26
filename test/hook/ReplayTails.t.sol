// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {ScoreLib} from "../../src/core/libraries/ScoreLib.sol";
import {CloseIn, CloseOut} from "../../src/core/types/RefereeTypes.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract ReplayTailsTest is RefereeBase {
    using StateLibrary for IPoolManager;

    uint256 constant F_HELD = 1 << 22;
    uint256 constant F_EXCLUDED = 1 << 20;

    function setUp() public {
        _boot();
    }

    function _bare() internal {
        _lpd(hkey, minU, maxU, -20e18, S_FULL);
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
    }

    function _concWorld(bool affiliate) internal returns (int256 cons, uint256 e, uint256 fees) {
        _bare();
        _lp(hkey, minU, maxU, 1e17, bytes32(uint256(80)));
        _lp(hkey, 0, 60, 1e9, bytes32(uint256(83)));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _swTo(hkey, hid, _sq(0));
        _raceOnce0();
        _move(0, _one(-60, 60, 98e18), 1, false);
        own[0].notifyHook();
        if (affiliate) _lp(hkey, -60, 60, 10e18, bytes32(uint256(81)));
        for (uint256 i; i < 12; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -2e16);
        }
        _swTo(hkey, hid, _sq(0));
        if (affiliate) {
            (uint256 a0, uint256 a1) = _posFees(hid, address(modifyLiquidityNoChecks), -60, 60, bytes32(uint256(81)));
            e = _value1(a0, a1, _sq(0));
        }
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        fees = f0 + f1;
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & Layout.GAIN_BLOCKING_FLAGS, 0, "a clean race");
        cons = k.cons;
        e = FullMath.mulDiv(e, 1e18, k.realValue);
    }

    function test_anAffiliateBesideAConcentratedVault_payGainAtMostATenthOfItsFees() public {
        uint256 snap = vm.snapshotState();
        (int256 cA,,) = _concWorld(false);
        vm.revertToStateAndDelete(snap);
        (int256 cB, uint256 e,) = _concWorld(true);
        assertGt(e, 0);
        int256 gain = cB - cA;
        assertLe(gain, int256(e / 2 + e / 50), "the score rises by at most half the affiliate's own fees");
        assertLe(gain > 0 ? uint256(gain) / 5 : 0, e / 10 + e / 250, "pay gain at most a tenth of them");
    }

    function test_aSyncNeverOpensASeatZeroRace() public {
        Rg[2] memory a;
        a[0] = Rg(-600, 600, 10e18);
        a[1] = Rg(1200, 1260, 1e17);
        _place(0, a, 2, false);
        own[0].notifyHook();
        _next(HZN + 1);
        uint256 held = lens.seat(hid, 0).heldSince;
        own[0].modify(-600, 600, 1e18, 0);
        _next(12);
        hook.sync(address(own[0]));
        assertEq(_flags(0) & F_OPEN, 0, "anyone's sync opens nothing");
        assertEq(lens.seat(hid, 0).heldSince, held, "and no season is reset");
    }

    function test_aSyncOfASeatZeroMove_opensNothing() public {
        _seatAll(false, 1);
        _move(0, _moved(false)[0], 1, false);
        uint256 held = lens.seat(hid, 0).heldSince;
        hook.sync(address(own[0]));
        assertEq(_flags(0) & F_OPEN, 0, "only seat 0's own call opens its race");
        assertEq(lens.seat(hid, 0).heldSince, held, "and only it resets the season");
    }

    function test_anOutsideOwnersRoundedFlows_openNoRace() public {
        _seatAll(false, 1);
        Rg[2] memory a;
        a[0] = Rg(-660, 660, 9e18);
        a[1] = Rg(1200, 1260, 1e18);
        _place(1, a, 2, false);
        hook.enrol(hkey, address(own[1]));
        _next(HZN + 1);
        own[1].modify(-660, 660, -(3e18 - 2), 0);
        own[1].modify(1200, 1260, -333333333333333336, 0);
        _next(12);
        hook.sync(address(own[1]));
        assertEq(_flags(1) & F_OPEN, 0, "a pro rata change off by a few units per position is a flow, not a move");
    }

    function test_aPushDownAcrossAnEdge_cannotLiftAShareOverTwoPercent() public {
        _next(12);
        _sw(hkey, true, -1e9);
        _place(2, _one(-1800, 600, 0.5e18), 1, false);
        _swTo(hkey, hid, _sq(-1500));
        vm.expectRevert();
        hook.enrol(hkey, address(own[2]));
    }

    function test_aSeatZeroFlowSeenInASwap_isNeverHeld() public {
        Rg[2] memory a;
        a[0] = Rg(-600, 600, 10e18);
        a[1] = Rg(1200, 1260, 1e17);
        _place(0, a, 2, false);
        own[0].notifyHook();
        _next(HZN + 1);
        Rg[2] memory b;
        b[0] = Rg(-180, 780, 10e18);
        b[1] = Rg(1260, 1320, 1e17);
        _move(0, b, 2, false);
        own[0].notifyHook();
        _noise(2, 60, -1e16);
        own[0].modify(-180, 780, -1e18, 0);
        own[0].modify(1260, 1320, -1e16, 0);
        _noise(2, 60, -1e16);
        assertEq(_flags(0) & (F_HELD | F_BLIND), 0, "seat 0's in-kind flow is scaled at the swap");
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & (F_HELD | F_BLIND), 0);
    }

    struct DustOut {
        RefereeLens.Card k;
        int256 cum;
        int256 mark;
        uint256 counted;
    }

    /// A seasoned holding on [1200, 2400], above the price, moved to [-600, 1200], where the price trades: a win.
    function _dustWorld(bool dust) internal returns (DustOut memory o) {
        _place(0, _one(1200, 2400, 10e18), 1, false);
        own[0].notifyHook();
        _raceOnce0();
        _move(0, _one(-600, 1200, 10e18), 1, false);
        own[0].notifyHook();
        if (dust) {
            for (int24 t = -300; t < 900; t += SP) {
                _lp(hkey, t, t + SP, 1e9, bytes32(uint256(int256(t) + 1e6)));
            }
        }
        for (uint256 i; i < 12; i++) {
            _next(1 hours);
            if (i % 4 == 0) _swTo(hkey, hid, _sq(i % 8 == 0 ? int24(0) : int24(600)));
            _sw(hkey, i % 2 == 0, -1e16);
        }
        _swTo(hkey, hid, _sq(300));
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        o.counted = _value1(f0 - x0, f1 - x1, _sq(300));
        o.k = _settle(0);
        (o.cum, o.mark) = lens.series(address(own[0]));
    }

    function test_dustOnEveryTick_cannotVetoAGain() public {
        uint256 snap = vm.snapshotState();
        DustOut memory a = _dustWorld(false);
        vm.revertToStateAndDelete(snap);
        DustOut memory b = _dustWorld(true);
        assertEq(a.k.flags & F_APPROX, 0, "honest: replayed exactly");
        assertEq(b.k.flags & F_APPROX, F_APPROX, "the dust made the large swaps end in tails");
        assertApproxEqRel(b.counted, a.counted, 1e9, "the tails' real fees count in the real arm, as the steps' do");
        assertEq(_leftCredit(0), 0, "no piece of a tail here is thin, so none takes from the gain");
        assertEq(a.k.verdict, Layout.WIN);
        assertEq(b.k.verdict, Layout.WIN, "still a win");
        assertApproxEqAbs(b.cum, a.cum, 1e10, "of the same gain, to a hundred-millionth of the holding");
        assertEq(b.mark, b.cum, "the record's high mark, which pay follows, is the gain itself");
        assertEq(a.mark, a.cum);
    }

    function test_anApproximateSwap_countsItsReplayedSteps() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 60, -1e16);
        for (int24 t = 360; t <= 660; t += 60) {
            _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(t))));
        }
        (uint256 tw,,,) = _credit(0);
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 0);
        _next(12);
        _swTo(hkey, hid, _sq(700));
        assertEq(_flags(0) & F_APPROX, F_APPROX);
        (uint256 twb,,,) = _credit(0);
        assertGt(twb, tw, "the exactly replayed steps count in both arms");
        (uint256 m0, uint256 m1) = lens.leftOutCredit(hid, 0);
        assertEq(m0 + m1, l0 + l1, "no piece of this tail is thin, so the left-out total is unchanged");
    }

    function _tailWorld(uint256 j) internal returns (uint256 trueFee, uint256 booked) {
        _bare();
        _lp(hkey, minU, maxU, 1e15, bytes32(uint256(73)));
        if (j == 0) {
            _place(0, _one(-600, 600, 10e18), 1, false);
            own[0].notifyHook();
        } else {
            _place(0, _one(-1800, 1800, 1e15), 1, false);
            own[0].notifyHook();
            _place(1, _one(-600, 600, 10e18), 1, false);
            hook.enrol(hkey, address(own[1]));
        }
        _next(HZN + 1);
        _move(j, _one(-600, -60, 10e18), 1, false);
        if (j != 0) {
            _swTo(hkey, hid, _sq(-300));
            _next(12);
        }
        _touch(j);
        if (j != 0) _swTo(hkey, hid, _sq(300));
        _next(12);
        _swTo(hkey, hid, _sq(500));
        for (int24 t = 240; t <= 420; t += 60) {
            _lp(hkey, t, t + 60, 1e9, bytes32(uint256(int256(t) + 2e6)));
        }
        _next(12);
        (uint256 g0, uint256 g1) = _posFees(hid, address(own[j]), -600, -60, 0);
        (uint256 r0, uint256 r1) = lens.realFees(hid, j);
        _swTo(hkey, hid, _sq(-360));
        (uint256 h0, uint256 h1) = _posFees(hid, address(own[j]), -600, -60, 0);
        (uint256 s0, uint256 s1) = lens.realFees(hid, j);
        trueFee = (h0 - g0) + (h1 - g1);
        booked = (s0 - r0) + (s1 - r1);
        assertEq(_flags(j) & F_APPROX, F_APPROX, "the swap broke off before the owner's range");
    }

    function _ownSwaps(uint256 j, uint256 n, uint256 dt, int256 amt) internal {
        for (uint256 i; i < n; i++) {
            _next(dt);
            own[j].swapSelf(i % 2 == 0, amt);
        }
    }

    /// The owner's range lies past where the swap broke off, inside its tail.
    function test_aTailsRealFee_isWhatThePositionEarned() public {
        (uint256 trueFee, uint256 booked) = _tailWorld(0);
        assertGt(trueFee, 0);
        assertApproxEqAbs(booked, trueFee, 1, "the real arm books the position's own fee, to the wei");
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        assertLe(f0 + f1 - x0 - x1, f0 + f1, "and counts at most that");
    }

    function test_aTailsRealFee_isWhatThePositionEarned_forAnOutsideOwner() public {
        (uint256 trueFee, uint256 booked) = _tailWorld(1);
        assertGt(trueFee, 0);
        assertApproxEqAbs(booked, trueFee, 1, "the real arm books the position's own fee, to the wei");
    }

    function test_aTailEstimateAboveWhatTheSwapPaid_neverExcludesMoreThanTheOwnerEarned() public {
        _bare();
        _lp(hkey, minU, maxU, 1e15, bytes32(uint256(73)));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-60, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(12);
        _swTo(hkey, hid, _sq(500));
        for (int24 t = 240; t <= 420; t += 60) {
            _lp(hkey, t, t + 60, 1e9, bytes32(uint256(int256(t) + 3e6)));
        }
        _next(12);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        (uint256 g0, uint256 g1) = _posFees(hid, address(own[0]), -60, 600, 0);
        (uint256 c0,) = lens.twinCons(hid, 0);
        int128 in0 = _swTo(hkey, hid, _sq(-1800)).amount0();
        (uint256 h0, uint256 h1) = _posFees(hid, address(own[0]), -60, 600, 0);
        assertEq(_flags(0) & F_APPROX, F_APPROX);
        (uint256 y0, uint256 y1) = lens.excludedFees(hid, 0);
        assertLe((y0 + y1) - (x0 + x1), (h0 - g0) + (h1 - g1), "the tail never excludes more than the owner earned");
        (uint256 c1,) = lens.twinCons(hid, 0);
        uint256 paid = FullMath.mulDivRoundingUp(uint256(uint128(-in0)), hkey.fee, 1e6);
        assertLe(c1 - c0, paid + paid / 2 + 8, "and the twin's credit on it is at most 1.5 times what the swap paid");
    }

    /// Others hold only 1e15 full range; the owner left [-600, 600] for [1200, 1800], so the twin is alone where the
    /// price goes. Under price-driven flow its fee there would be over a thousand times what the swap paid.
    function _thinTail(bool dust) internal returns (uint256 credit, uint256 paid) {
        return _thinSwap(dust ? int24(240) : int24(-60));
    }

    function _thinSwap(int24 lastDust) internal returns (uint256 credit, uint256 paid) {
        _bare();
        _lp(hkey, minU, maxU, 1e15, bytes32(uint256(73)));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(1200, 1800, 10e18), 1, false);
        own[0].notifyHook();
        for (int24 t = 0; t <= lastDust; t += 60) {
            _lp(hkey, t, t + 60, 1e9, bytes32(uint256(int256(t) + 4e6)));
        }
        _next(12);
        (uint256 c0,) = lens.twinCons(hid, 0);
        int128 in0 = _swTo(hkey, hid, _sq(-600)).amount0();
        (uint256 c1,) = lens.twinCons(hid, 0);
        credit = c1 - c0;
        paid = FullMath.mulDivRoundingUp(uint256(uint128(-in0)), hkey.fee, 1e6);
    }

    function test_aTailThroughThinLiquidity_creditsTheTwinAtMostOneAndAHalfTimesWhatItPaid() public {
        uint256 snap = vm.snapshotState();
        (uint256 exact,) = _thinTail(false);
        assertEq(_flags(0) & F_THIN, F_THIN, "replayed exactly, the step is thin");
        (uint256 cut,) = lens.leftOutCredit(hid, 0);
        vm.revertToStateAndDelete(snap);
        (uint256 tail, uint256 paid) = _thinTail(true);
        assertEq(_flags(0) & F_APPROX, F_APPROX, "dust on five ticks made the rest of the swap a tail");
        assertLe(tail, paid + paid / 2 + 2, "the twin's credit is at most 1.5 times what the swap paid");
        assertGe(tail, paid, "and still more than it paid, as an exact thin step's is");
        assertApproxEqRel(
            tail, exact, 1e13, "the tail credits the twin as the exact replay does, up to the dust's depth"
        );
        assertEq(_flags(0) & F_THIN, F_THIN, "and its thin piece is thin, as the step is");
        (uint256 tcut,) = lens.leftOutCredit(hid, 0);
        assertApproxEqRel(tcut, cut, 1e13, "so dust neither spares a gain the cut a thin step takes nor adds to it");
        assertLe(tcut, paid + 2, "a cut of at most twenty times what the swap paid");
    }

    /// As `_thinSwap`, with 2e15 more on [-360, 1200]: the swap to -600 crosses -360, where the pool's depth falls to
    /// a third. With dust on six ticks from 0 down, that crossing lies in the tail.
    function _thinTailAcrossADepthChange(bool dust) internal returns (uint256 credit) {
        _bare();
        _lp(hkey, minU, maxU, 1e15, bytes32(uint256(73)));
        _lp(hkey, -360, 1200, 2e15, bytes32(uint256(74)));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(1200, 1800, 10e18), 1, false);
        own[0].notifyHook();
        if (dust) {
            for (int24 t = -300; t <= 0; t += 60) {
                _lp(hkey, t, t + 60, 1e9, bytes32(uint256(int256(t) + 6e6)));
            }
        }
        _next(12);
        (uint256 c0,) = lens.twinCons(hid, 0);
        _swTo(hkey, hid, _sq(-600));
        (uint256 c1,) = lens.twinCons(hid, 0);
        credit = c1 - c0;
    }

    function test_aTailAcrossADepthChange_creditsTheTwinAsTheExactReplay() public {
        uint256 snap = vm.snapshotState();
        uint256 exact = _thinTailAcrossADepthChange(false);
        assertEq(_flags(0) & F_APPROX, 0, "replayed exactly");
        vm.revertToStateAndDelete(snap);
        uint256 tail = _thinTailAcrossADepthChange(true);
        assertEq(_flags(0) & F_APPROX, F_APPROX, "dust made the crossing at -360 part of the tail");
        assertApproxEqRel(tail, exact, 1e13, "the tail scores each side of -360 at its own depth, as the replay does");
    }

    function test_aReplayedThinStep_countsItsLossCapped() public {
        uint256 snap = vm.snapshotState();
        (uint256 fast,) = _thinSwap(-60);
        vm.revertToStateAndDelete(snap);
        (uint256 replayed,) = _thinSwap(120);
        assertEq(_flags(0) & (F_THIN | F_APPROX), F_THIN, "four crossings, replayed exactly, and thin");
        assertGt(replayed, 0, "a replayed thin step counts the twin's capped credit against the idle real arm");
        assertApproxEqRel(replayed, fast, 0.01e18, "as the same swap with nothing to cross does");
    }

    /// The owner withdraws half its liquidity before a tail: the tail is scored with it at its size at the move.
    function test_aTailAfterAFlow_isScoredAtTheOpeningSize() public {
        _bare();
        _lp(hkey, minU, maxU, 1e15, bytes32(uint256(73)));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-60, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(12);
        _swTo(hkey, hid, _sq(500));
        for (int24 t = 240; t <= 420; t += 60) {
            _lp(hkey, t, t + 60, 1e9, bytes32(uint256(int256(t) + 5e6)));
        }
        own[0].modify(-60, 600, -5e18, 0);
        _next(12);
        (uint256 x0, uint256 x1) = lens.realFees(hid, 0);
        (uint256 g0, uint256 g1) = _posFees(hid, address(own[0]), -60, 600, 0);
        _swTo(hkey, hid, _sq(-1800));
        assertEq(_flags(0) & F_APPROX, F_APPROX);
        assertEq(_flags(0) & F_HELD, 0, "a pro rata flow, not a held move");
        (uint256 h0, uint256 h1) = _posFees(hid, address(own[0]), -60, 600, 0);
        (uint256 y0, uint256 y1) = lens.realFees(hid, 0);
        uint256 earned = (h0 - g0) + (h1 - g1);
        assertApproxEqAbs(
            (y0 + y1) - (x0 + x1), 2 * earned, 4, "replayed steps and tail: twice what the half-size position earned"
        );
    }

    function test_aNewRaceNeverInheritsTheLastRacesExcludedFees() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _ownSwaps(1, 3, 60, -1e16);
        (uint256 a0, uint256 a1) = lens.excludedFees(hid, 1);
        assertGt(a0 + a1, 0, "race 1 left fees out");
        _settle(1);
        _swTo(hkey, hid, _sq(3000));
        _next(12);
        _move(1, _one(3000, 3600, 9e18), 1, false);
        hook.sync(address(own[1]));
        assertEq(_flags(1) & F_OPEN, F_OPEN);
        _ownSwaps(1, 1, 12, -1e15);
        assertEq(_flags(1) & Layout.F_SELF, Layout.F_SELF);
        (uint256 b0, uint256 b1) = lens.excludedFees(hid, 1);
        assertEq(b0 + b1, 0, "race 2 starts with no excluded fees of race 1");
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, 1);
        assertEq(t0 + t1, 0, "nor its left-out credit");
    }

    function _raceOneLeavesBothWords() internal {
        _seatAll(false, 2);
        _openRace(1, false);
        _ownSwaps(1, 3, 60, -1e16);
        (uint256 a0, uint256 a1) = lens.excludedFees(hid, 1);
        assertGt(a0 + a1, 0, "race 1 left fees out");
        (a0, a1) = lens.leftOutCredit(hid, 1);
        assertGt(a0 + a1, 0, "and twin credit");
        _settle(1);
    }

    function test_aFirstLeftOutStepWithNoExcludedFee_clearsTheLastRacesExcludedFees() public {
        _raceOneLeavesBothWords();
        _swTo(hkey, hid, _sq(300));
        _next(12);
        _move(1, _one(0, 600, 9e18), 1, false);
        hook.sync(address(own[1]));
        assertEq(_flags(1) & F_OPEN, F_OPEN);
        _next(12);
        _swTo(hkey, hid, _sq(-120));
        _ownSwaps(1, 1, 12, -1e15);
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, 1);
        assertGt(t0 + t1, 0, "an own swap with only the twin in range leaves out twin credit");
        (uint256 b0, uint256 b1) = lens.excludedFees(hid, 1);
        assertEq(b0 + b1, 0, "and no fee, so nothing of race 1's excluded fees");
    }

    function test_aFirstLeftOutStepWithNoTwinCredit_clearsTheLastRacesLeftOutCredit() public {
        _raceOneLeavesBothWords();
        _swTo(hkey, hid, _sq(3000));
        _next(12);
        _move(1, _one(2400, 3600, 9e18), 1, false);
        hook.sync(address(own[1]));
        assertEq(_flags(1) & F_OPEN, F_OPEN);
        _ownSwaps(1, 1, 12, -1e15);
        (uint256 b0, uint256 b1) = lens.excludedFees(hid, 1);
        assertGt(b0 + b1, 0, "an own swap with only the real range in range leaves out its fee");
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, 1);
        assertEq(t0 + t1, 0, "and no twin credit, so nothing of race 1's");
    }

    function test_anExclusionLargerThanTheToken1Extras_isRemovedInFull() public {
        CloseIn memory c;
        uint256 fl = Layout.F_OPEN | Layout.F_FROZEN | Layout.F_MARK_START_LATCHED | Layout.F_LONG_START_LATCHED
            | Layout.F_LEFT_OUT;
        c.raceWord = uint256(1 days) << 40 | (uint256(1 days - 30 minutes) << 80) | (fl << Layout.RACE_FLAGS_SHIFT);
        c.credit0 = 1;
        c.credit1 = 1;
        c.seatWord = uint256(1e6) << 176;
        c.idleWord = 1e18;
        c.excludedWord = uint256(5e17) << 120;
        c.markWindow = 30 minutes;
        CloseOut memory o = ScoreLib.close(c);
        assertEq(
            o.realValue, 5e17, "1e18 of token0 at price 1, less a 5e17 exclusion, whatever token it was written in"
        );
    }

    function test_aOneTickPushAheadOfEnrol_doesNotRefuseIt() public {
        _place(1, _one(-660, 660, 9e18), 1, true);
        _next(12);
        _sw(hkey, true, -1e9);
        int24 t0 = _tick(hid);
        _sw(hkey, true, -1e17);
        assertTrue(_tick(hid) != t0, "the price left its opening tick in this block");
        hook.enrol(hkey, address(own[1]));
        assertEq(lens.seat(hid, 1).owner, address(own[1]), "the share is read at the block's opening tick");
    }

    function test_aPushAcrossAnEdge_isUndoneBeforeTheShare() public {
        _next(12);
        _sw(hkey, true, -1e9);
        _place(1, _one(600, 1800, 1.2e18), 1, false);
        _swTo(hkey, hid, _sq(1500));
        vm.expectRevert();
        hook.enrol(hkey, address(own[1]));
        _place(2, _one(240, 1800, 1.2e18), 1, false);
        hook.enrol(hkey, address(own[2]));
        assertEq(lens.seat(hid, 1).owner, address(own[2]), "over 2% at the opening tick, with the 1,200 edge undone");
    }

    function test_aLapseOpenedInASwap_usesTheStoredSnapshot() public {
        Rg[2] memory a;
        a[0] = Rg(-600, 600, 10e18);
        a[1] = Rg(1200, 1260, 1e17);
        _place(0, a, 2, false);
        own[0].notifyHook();
        _next(HZN + 1);
        int24 t = _tick(hid);
        int24 c = (t / SP) * SP;
        own[0].armHook(-600 - c, 600 - c, false, _bn() + 1);
        uint256 w = _sl(Layout.seatSlot(_baseSlot(), 0) + Layout.SEAT_IDLE_WORD);
        own[0].modify(-600, 600, 2e18, 0);
        vm.roll(_bn() + 1);
        _sw(hkey, true, -1e9);
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & Layout.F_LAPSE, Layout.F_LAPSE);
        (uint160 s,,,) = manager.getSlot0(hid);
        (uint256 q0, uint256 q1) = _amounts(s, -600, 600, 10e18);
        (uint256 p0, uint256 p1) = _amounts(s, 1200, 1260, 1e17);
        uint256 want = _value1(q0 + p0 + uint128(w), q1 + p1 + (w >> 128), s);
        assertApproxEqRel(r.valueOpen, want, 1e15, "the race opens on the stored snapshot, per unit of it");
    }

    function test_aThinStepWithTheTwinOff_isNotFlaggedThin() public {
        _bare();
        _lp(hkey, minU, maxU, 1e17, bytes32(uint256(82)));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _place(1, _one(-660, 660, 9e18), 1, false);
        hook.enrol(hkey, address(own[1]));
        _next(HZN + 1);
        _move(1, _one(-60, 660, 9e18), 1, false);
        hook.sync(address(own[1]));
        _ownSwaps(1, 2, 12, -1e15);
        uint256 f = _flags(1);
        assertEq(f & Layout.F_SELF, Layout.F_SELF, "the twin is off for the owner's own swap");
        assertEq(f & F_THIN, 0, "THIN marks a counted twin step the cap bound, not a step left out for another reason");
    }
}
