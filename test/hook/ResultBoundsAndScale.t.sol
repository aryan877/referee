// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ReplayIn, ReplayOut} from "../../src/core/types/RefereeTypes.sol";
import {console2} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {CreditMath} from "../../src/core/libraries/CreditMath.sol";
import {ScoreLib} from "../../src/core/libraries/ScoreLib.sol";
import {CloseIn, CloseOut, Step} from "../../src/core/types/RefereeTypes.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract ResultBoundsTest is RefereeBase {
    using StateLibrary for IPoolManager;

    int256 constant ONE = 1e18;

    function setUp() public {
        _boot();
    }

    function _empty(uint256 j) internal {
        IRefereeSource.PositionRef[] memory none;
        _remove(j, false);
        own[j].setRanges(none);
        nr[j] = 0;
    }

    function test_bounds_aZeroValueSnapshot_neitherRevertsNorCounts() public {
        _seatAll(false, 1);
        _empty(0);
        own[0].sweep();
        own[0].notifyHook();
        assertEq(lens.race(hid, 0).valueOpen, 0, "a race on nothing");
        assertEq(_flags(0) & F_UNSEASONED, F_UNSEASONED);
        _noise(6, 1 hours, -1e16);
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.verdict, Layout.NO_CALL);
        assertEq(k.trade, 0);
        assertEq(k.cons, 0);
        (int256 cum,) = lens.series(address(own[0]));
        assertEq(cum, 0, "it does not count");
    }

    function testFuzz_bounds_fractionsStayInBounds(uint256 a, uint256 b, uint256 d) public pure {
        int256 f = ScoreLib.fraction(a, b, d);
        assertLe(f, ONE);
        assertGe(f, -ONE);
        if (d == 0) assertEq(f, 0);
    }

    function test_bounds_aLossRoundsUpAndAGainRoundsDown() public pure {
        assertEq(ScoreLib.fraction(7, 10, 4e18), -1, "three quarters of a unit of loss counts one");
        assertEq(ScoreLib.fraction(10, 7, 4e18), 0, "three quarters of a unit of gain counts none");
        assertEq(ScoreLib.fraction(0, 5, 5), -ONE);
        assertEq(ScoreLib.fraction(0, 9, 5), -ONE, "a credit above the larger arm is clipped");
        assertEq(ScoreLib.fraction(9, 0, 5), ONE);
    }

    function _closeIn(uint256 cons, uint256 realLane, int256 idle, int24 markTick)
        internal
        pure
        returns (CloseIn memory c)
    {
        uint256 start = 1000;
        uint256 end = start + 1 days;
        uint256 ms = end - 1800;
        uint256 fl = Layout.F_OPEN | Layout.F_FROZEN | Layout.F_MARK_START_LATCHED | Layout.F_LONG_START_LATCHED
            | Layout.F_SHORT_START_LATCHED;
        c.raceWord = start | (end << 40) | (ms << 80) | (fl << Layout.RACE_FLAGS_SHIFT);
        c.seatWord = uint256(1e6) << 176;
        c.markWindow = 1800;
        int256 d = int256(markTick) * 1800;
        c.latch = uint256(uint56(int56(d))) << 56;
        c.latch |=
            uint256(uint56(int56(d - int256(markTick) * int256(Layout.shortWindow(1800))))) << Layout.LATCH_SHORT_SHIFT;
        c.openWord = uint256(uint24(markTick)) << 128;
        c.openWord |= uint256(uint56(int56(d - int256(markTick) * int256(4 hours)))) << 176;
        c.credit0 = 1;
        c.credit1 = (cons + 1) | (realLane << 128);
        c.idleWord = RangeMath.packIdle(0, uint256(idle));
    }

    function test_bounds_extremeTicks_neverRevertAndStayInBounds() public pure {
        int24[4] memory ts = [TickMath.MIN_TICK, TickMath.MAX_TICK, int24(-1), int24(1)];
        for (uint256 i; i < 4; i++) {
            CloseOut memory o = ScoreLib.close(_closeIn(5e17, 1e17, 1e18, ts[i]));
            assertLe(o.cons, ONE);
            assertGe(o.cons, -ONE);
            assertLe(o.trade, ONE);
            assertGe(o.trade, -ONE);
            assertLe(o.delta, ONE);
            assertGe(o.delta, -ONE);
        }
    }

    function test_aResultIsItsFractionOfTheLargerArm() public pure {
        CloseOut memory lost = ScoreLib.close(_closeIn(5e17, 0, 4e17, 0));
        assertEq(lost.delta, -ONE / 5, "real 4, twin 5: a fifth of the larger arm");
        assertEq(lost.cons, -ONE / 5);
        CloseOut memory won = ScoreLib.close(_closeIn(0, 1e17, 4e17, 0));
        assertEq(won.delta, ONE, "a real arm of 5 with an empty twin, inside five times its fees of 1");
        CloseOut memory priced = ScoreLib.close(_closeIn(0, 0, 4e17, 0));
        assertEq(priced.delta, 0, "no fees, no gain");
    }

    function test_zeroForAnOutsideOwner_noCreditNoRevert() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _noise(2, 1 hours, -1e16);
        (uint256 tw0, uint256 cn0, uint256 rf0,) = _credit(1);
        _remove(1, true);
        _noise(3, 1 hours, -1e16);
        (uint256 tw1, uint256 cn1, uint256 rf1,) = _credit(1);
        assertEq(_flags(1) & Layout.F_HELD, Layout.F_HELD);
        assertEq(tw1, tw0, "no twin credit");
        assertEq(cn1, cn0, "no loss either");
        assertEq(rf1, rf0, "no real fees");
        RefereeLens.Card memory k = _settle(1);
        assertEq(k.flags & Layout.F_HELD, Layout.F_HELD, "held at a swap, blocked at the close");
    }

    function test_zeroForTheVault_noCreditNoRevert() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours, -1e16);
        (uint256 tw0, uint256 cn0, uint256 rf0,) = _credit(0);
        _remove(0, true);
        _noise(3, 1 hours, -1e16);
        (uint256 tw1, uint256 cn1, uint256 rf1,) = _credit(0);
        assertEq(_flags(0) & Layout.F_HELD, Layout.F_HELD, "the vault's whole liquidity left: held");
        assertEq(tw1, tw0, "no twin credit");
        assertEq(cn1, cn0, "no loss either");
        assertEq(rf1, rf0, "no real fees");
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & Layout.F_HELD, Layout.F_HELD, "held at a swap, blocked at the close");
    }

    function test_anOutsideOwnerEmptyingItsRange_isAMoveAtASync() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _noise(2, 1 hours, -1e16);
        _remove(1, true);
        hook.sync(address(own[1]));
        assertEq(_flags(1) & F_BLIND, F_BLIND, "an emptied holding is a move, not a flow");
    }

    function test_aFarLargerLiveHolding_neverRevertsASwap() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours, -1e16);
        vm.store(
            address(hook), bytes32(Layout.seatSlot(_baseSlot(), 0) + Layout.SEAT_LIQUIDITY_WORD), bytes32(uint256(1))
        );
        _next(12);
        _sw(hkey, true, -1e12);
        _swTo(hkey, hid, _sq(-1000));
        assertEq(_flags(0) & F_THIN, 0, "scored at its opening size, the step neither reverts nor turns thin");
    }

    function test_theStepAtTheOpeningSize_isTheStepWhenNothingFlowed_andRoundsItsFeeUp() public pure {
        Step memory st = Step(1, 2, 3, 4, 40e18, 7e15, 99);
        Step memory a = CreditMath.atMoveSize(st, 10e18, 10e18);
        assertEq(a.liquidity, st.liquidity, "no flow: the same pool");
        assertEq(a.fee, st.fee, "and the same fee");
        assertEq(a.feeGrowth, st.feeGrowth);
        assertEq(a.sqrtPriceStart, st.sqrtPriceStart);
        assertEq(a.sqrtPriceEnd, st.sqrtPriceEnd);
        assertEq(a.tickStart, st.tickStart);
        assertEq(a.tickEnd, st.tickEnd);
        Step memory b = CreditMath.atMoveSize(Step(0, 0, 0, 0, 3, 1, 0), 2, 1);
        assertEq(b.liquidity, 2, "the owner's live liquidity replaced by its opening liquidity");
        assertEq(b.fee, 1, "rounded up");
        assertEq(CreditMath.atMoveSize(Step(0, 0, 0, 0, 3, 3, 0), 1, 3).fee, 5, "a larger pool, a larger fee");
    }

    function _growth() internal view returns (uint256 g0, uint256 g1) {
        (g0, g1) = manager.getFeeGrowthGlobals(hid);
    }

    function _proportionalWorld(uint256 lambdaNum, uint256 lambdaDen)
        internal
        returns (uint256 realU, uint256 consU, uint256 want, uint256 lk)
    {
        _seatAll(false, 1);
        _openRace(0, false);
        Rg memory r = cur[0][0];
        RefereeLens.Race memory race = lens.race(hid, 0);
        lk = race.twinL[0];
        (uint256 g0,) = _growth();
        int256 d = int256(FullMath.mulDiv(r.L, lambdaNum, lambdaDen)) - int256(uint256(r.L));
        own[0].modify(r.lo, r.hi, d, 0);
        _next(60);
        _sw(hkey, true, -1e15);
        (uint256 g1,) = _growth();
        want = FullMath.mulDiv(g1 - g0, r.L, Q128);
        (realU,) = lens.realFees(hid, 0);
        (consU,) = lens.twinCons(hid, 0);
    }

    function test_aFlow_leavesTheLanesPerOpeningUnit() public {
        uint256 s = vm.snapshotState();
        (uint256 r1, uint256 c1, uint256 w1, uint256 lk) = _proportionalWorld(3, 1);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        (uint256 r2, uint256 c2, uint256 w2,) = _proportionalWorld(1, 1000);
        vm.revertToStateAndDelete(s);
        assertApproxEqAbs(r1, w1, 2, "tripled: the real lane is growth times the opening liquidity");
        assertApproxEqAbs(r2, w2, 2, "a thousandth: the same");
        assertGt(r2, r1, "per unit a stayer earns more once others left");
        assertGt(c2, c1, "and so would the twin");
        assertGt(lk, 0);
        assertEq(_flags(0) & Layout.F_HELD, 0);
    }

    function test_aRumpAtDeadShares_roundsAgainstTheCurator() public {
        uint256 s = vm.snapshotState();
        (uint256 r1, uint256 c1,,) = _proportionalWorld(1, 1e12);
        vm.revertToStateAndDelete(s);
        assertGt(c1, 0, "the twin's credit per unit survives the tiny scale");
        assertLe(r1, FullMath.mulDivRoundingUp(1e15 * 3000 / 1e6, 10e18, 40e18), "no credit beyond the true share");
    }

    function test_anExactZeroExitAndReturn_isNeverAWin() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours, -1e16);
        Rg memory r = cur[0][0];
        own[0].modify(r.lo, r.hi, -int256(uint256(r.L)), 0);
        _next(60);
        _sw(hkey, true, -1e16);
        assertEq(_flags(0) & Layout.F_HELD, Layout.F_HELD, "c is zero: held, no credit");
        own[0].modify(r.lo, r.hi, int256(uint256(r.L)), 0);
        _noise(2, 1 hours, -1e16);
        RefereeLens.Card memory k = _settle(0);
        assertEq(k.flags & Layout.F_HELD, Layout.F_HELD);
        (int256 cum,) = lens.series(address(own[0]));
        assertLe(cum, 0, "a blind race adds no gain");
        assertGe(cum, -ONE, "and the series is a fraction, not a saturated word");
    }

    function test_aNonProportionalChange_isHeldAtASwapAndBlockedAtTheClose() public {
        _seatAll(true, 2);
        _openRace(1, true);
        _noise(2, 1 hours, -1e16);
        Rg memory a = cur[1][0];
        own[1].modify(a.lo, a.hi, -int256(uint256(a.L)) / 2, 0);
        _next(60);
        _sw(hkey, true, -1e15);
        assertEq(_flags(1) & Layout.F_HELD, Layout.F_HELD);
        RefereeLens.Card memory k = _settle(1);
        assertEq(k.flags & Layout.F_HELD, Layout.F_HELD);
    }

    function test_aProportionalChangeOfTwoRanges_isNeither() public {
        _seatAll(true, 2);
        _openRace(1, true);
        _noise(2, 1 hours, -1e16);
        for (uint256 k; k < 2; k++) {
            Rg memory a = cur[1][k];
            own[1].modify(a.lo, a.hi, -int256(uint256(a.L)) / 2, 0);
        }
        _next(60);
        _sw(hkey, true, -1e15);
        assertEq(_flags(1) & Layout.F_HELD, 0, "an outside owner's flow takes the same path as the vault's");
        hook.sync(address(own[1]));
        assertEq(lens.seat(hid, 1).liquidity[0], cur[1][0].L, "a sync finds a flow and leaves the snapshot alone");
        RefereeLens.Card memory c = _settle(1);
        assertEq(c.flags & F_BLIND, 0);
    }

    function test_anOutsideOwnersMoveAtASync_isBlindAndKeepsTheSnapshot() public {
        _seatAll(false, 2);
        _openRace(1, false);
        uint256 s1 = _sl(Layout.seatSlot(_baseSlot(), 1) + Layout.SEAT_POSITIONS_WORD);
        _noise(2, 1 hours, -1e16);
        _move(1, _one(-1200, 1200, 9e18), 1, false);
        hook.sync(address(own[1]));
        assertEq(_flags(1) & F_BLIND, F_BLIND);
        assertEq(
            _sl(Layout.seatSlot(_baseSlot(), 1) + Layout.SEAT_POSITIONS_WORD),
            s1,
            "the race keeps its snapshot to the close"
        );
        _next(HZN + 1);
        hook.sync(address(own[1]));
        assertEq(_flags(1) & F_OPEN, F_OPEN, "past H the sync closes it and the move opens the next");
        assertEq(lens.cards(address(own[1])), 1);
    }

    function test_aMainRangeEmptiedBesideADustRange_isHeld() public {
        Rg[2] memory a;
        a[0] = Rg(-660, 660, 9e18);
        a[1] = Rg(1200, 1260, 1);
        _seatAll(false, 1);
        _place(1, a, 2, false);
        hook.enrol(hkey, address(own[1]));
        _next(HZN + 1);
        a[0] = Rg(-240, 840, 9e18);
        a[1] = Rg(1260, 1320, 1);
        _move(1, a, 2, false);
        hook.sync(address(own[1]));
        _noise(2, 60, -1e16);
        own[1].modify(-240, 840, -9e18, 0);
        _next(60);
        _sw(hkey, true, -1e15);
        assertEq(
            _flags(1) & Layout.F_HELD, Layout.F_HELD, "a range emptied is never a flow, whatever is left beside it"
        );
    }

    function test_onSeatZero_onlyCloses() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 1 hours, -1e16);
        vm.record();
        hook.sync(address(own[0]));
        (, bytes32[] memory w) = vm.accesses(address(hook));
        assertEq(w.length, 0, "no checkpoint");
        _next(HZN + 1);
        hook.sync(address(own[0]));
        assertEq(_flags(0) & F_CLOSED, F_CLOSED);
        assertEq(_flags(0) & F_OPEN, 0, "and opens nothing");
    }
}

contract FlashWashTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function _world(int24 realLo, int24 realHi, uint128 realL) internal returns (uint256 lr) {
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _place(0, _one(-1200, 1200, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(realLo, realHi, realL), 1, false);
        own[0].notifyHook();
        lr = realL;
    }

    function _wash(uint128 g, int24 lo, int24 hi, uint256 passes) internal returns (int256 cost) {
        uint256 a0 = _b0();
        uint256 a1 = _b1();
        _lp(hkey, lo, hi, g, bytes32(uint256(99)));
        _next(60);
        for (uint256 i; i < passes; i++) {
            _swTo(hkey, hid, _sq(240));
            _swTo(hkey, hid, _sq(360));
        }
        _swTo(hkey, hid, _sq(300));
        _lpd(hkey, lo, hi, -int256(uint256(g)), bytes32(uint256(99)));
        uint256 p = FullMath.mulDiv(_sq(300), _sq(300), 1 << 96);
        cost = int256(FullMath.mulDiv(a0 > _b0() ? a0 - _b0() : 0, p, 1 << 96)) + int256(a1 > _b1() ? a1 - _b1() : 0)
            - int256(FullMath.mulDiv(_b0() > a0 ? _b0() - a0 : 0, p, 1 << 96)) - int256(_b1() > a1 ? _b1() - a1 : 0);
    }

    function _b0() internal view returns (uint256) {
        return MockERC20(Currency.unwrap(currency0)).balanceOf(address(this));
    }

    function _b1() internal view returns (uint256) {
        return MockERC20(Currency.unwrap(currency1)).balanceOf(address(this));
    }

    function _measure(int24 lo, int24 hi, uint128 realL) internal returns (uint256 seenE3, uint256 lawE3) {
        uint256 lr = _world(lo, hi, realL);
        uint256 lk = lens.race(hid, 0).twinL[0];
        (uint256 c0, uint256 c1) = lens.twinCons(hid, 0);
        uint256 consBefore = c0 + c1;
        int256 cost = _wash(1000e18, 240, 360, 8);
        assertGt(cost, 0, "the wash paid others");
        (c0, c1) = lens.twinCons(hid, 0);
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        uint256 net = c0 + c1 - consBefore - (f0 + f1);
        lawE3 = FullMath.mulDiv(lk - lr, 1000, lr + 20e18);
        seenE3 = FullMath.mulDiv(net, 1000, uint256(cost));
        console2.log("harm per unit cost, seen and by the formula (x1000)", seenE3, lawE3);
    }

    function test_aFlashWash_harmPerCost_isTwinLessRealOverRealAndOthers() public {
        (uint256 seen, uint256 law) = _measure(-2400, 2400, 5e18);
        assertApproxEqRel(seen, law, 0.05e18, "(lk - lr) / (lr + others), at this ratio");
    }

    function test_aFlashWash_atASecondRatio() public {
        (uint256 seen, uint256 law) = _measure(-1800, 1800, 8e18);
        assertApproxEqRel(seen, law, 0.05e18, "(lk - lr) / (lr + others), at a second ratio");
    }

    function test_anLpsFlashRemovalAndDustSwap_takesOnlyTheDustsCredit() public {
        _place(0, _one(-1200, 1200, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-3000, 3000, 5e18), 1, false);
        own[0].notifyHook();
        _lpd(hkey, minU, maxU, -20e18, S_FULL);
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _next(60);
        _sw(hkey, true, -1000);
        assertEq(_flags(0) & F_THIN, F_THIN, "with most other liquidity gone a dust swap is thin");
        assertLe(_leftCredit(0), 3, "and leaves out at most its own fee of twin credit");
        _lp(hkey, minU, maxU, 20e18, S_FULL);
        _lp(hkey, -1200, 1200, 20e18, S_CONC);
        _next(60);
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        (int256 cum,) = lens.series(address(own[0]));
        assertLe(cum, 0, "one gain blocked, no funds and no loss");
        assertGt(cum, -1e15);
    }
}

contract ScaleEquivarianceTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    struct Lanes {
        uint256 c0;
        uint256 c1;
        uint256 r0;
        uint256 r1;
        uint256 x0;
        uint256 x1;
        uint256 t0;
        uint256 t1;
        uint256 h0;
        uint256 h1;
    }

    function _lanes() internal view returns (Lanes memory l) {
        (l.c0, l.c1) = lens.twinCons(hid, 0);
        (l.r0, l.r1) = lens.realFees(hid, 0);
        (l.x0, l.x1) = lens.excludedFees(hid, 0);
        (l.t0, l.t1) = lens.twinTrade(hid, 0);
        (l.h0, l.h1) = lens.leftOutCredit(hid, 0);
    }

    function _crossing(uint128 opening, uint128 live) internal returns (Lanes memory l) {
        for (int24 t = 240; t <= 360; t += 60) {
            _lp(hkey, t, t + 60, 1e12, bytes32(uint256(int256(t) + 1e6)));
        }
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(180, 420, opening), 1, false);
        own[0].sweep();
        own[0].notifyHook();
        if (live != opening) own[0].modify(180, 420, int256(uint256(live)) - int256(uint256(opening)), 0);
        for (uint256 i; i < 6; i++) {
            _next(600);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? int24(230) : int24(370)));
        }
        l = _lanes();
    }

    function test_aCrossingSwapAfterAFlow_isTheSwapOfItsOpeningSize() public {
        uint128 base = 5e18;
        uint256 s = vm.snapshotState();
        Lanes memory a = _crossing(uint128(base * 4), base);
        vm.revertToStateAndDelete(s);
        Lanes memory b = _crossing(uint128(base * 4), uint128(base * 4));
        assertEq(_flags(0) & F_APPROX, 0, "every step replayed");
        _equal(a, b);
        assertGt(a.r0, 0);
    }

    function _world(uint128 opening, uint128 live, bool thick) internal returns (Lanes memory l) {
        if (thick) {
            _lpd(hkey, minU, maxU, -20e18 + 1e18, S_FULL);
            _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        }
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(180, 420, opening), 1, false);
        own[0].sweep();
        own[0].notifyHook();
        if (live != opening) own[0].modify(180, 420, int256(uint256(live)) - int256(uint256(opening)), 0);
        for (uint256 i; i < 8; i++) {
            _next(600);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? int24(250) : int24(350)));
        }
        l = _lanes();
    }

    function _equal(Lanes memory a, Lanes memory b) internal pure {
        assertApproxEqAbs(a.r0, b.r0, 8, "real fees per opening unit, token0");
        assertApproxEqAbs(a.r1, b.r1, 8, "real fees per opening unit, token1");
        assertApproxEqAbs(a.c0, b.c0, 8, "conservative credit, token0");
        assertApproxEqAbs(a.c1, b.c1, 8, "conservative credit, token1");
        assertApproxEqAbs(a.t0, b.t0, 8, "trade credit, token0");
        assertApproxEqAbs(a.t1, b.t1, 8, "trade credit, token1");
        assertApproxEqAbs(a.x0, b.x0, 8, "excluded fees, token0");
        assertApproxEqAbs(a.x1, b.x1, 8, "excluded fees, token1");
        assertApproxEqAbs(a.h0, b.h0, 8, "left-out credit, token0");
        assertApproxEqAbs(a.h1, b.h1, 8, "left-out credit, token1");
    }

    function _atTheOpeningSize(bool thick) internal {
        uint128 base = 5e18;
        uint256 s = vm.snapshotState();
        Lanes memory a = _world(uint128(base * 4), base, thick);
        vm.revertToStateAndDelete(s);
        Lanes memory b = _world(uint128(base * 4), uint128(base * 4), thick);
        _equal(a, b);
        if (thick) assertGt(a.x0 + a.x1, 0, "the clip binds in this world");
        else assertEq(a.x0 + a.x1, 0, "no clip in this world");
    }

    function test_aRaceAfterAFlow_isTheRaceOfItsOpeningSize() public {
        _atTheOpeningSize(false);
    }

    function test_aClippedStepAfterAFlow_isTheStepOfItsOpeningSize() public {
        _atTheOpeningSize(true);
    }

    function _prep() internal view returns (ReplayIn memory w) {
        uint256 sb = Layout.seatSlot(_baseSlot(), 0);
        (uint160 sp, int24 t,,) = manager.getSlot0(hid);
        (uint256 g0,) = manager.getFeeGrowthGlobals(hid);
        (uint128 live,,) = manager.getPositionInfo(hid, address(own[0]), 180, 420, 0);
        w.stateSlot = uint256(keccak256(abi.encodePacked(PoolId.unwrap(hid), uint256(6))));
        w.preSwap = uint256(sp) | (uint256(uint24(t)) << 160) | (uint256(3000) << 184) | (uint256(1) << 224);
        w.liquidityBefore = manager.getLiquidity(hid);
        w.feeGrowthDelta = g0;
        w.amountSpecified = -1e15;
        w.sqrtPriceLimit = TickMath.MIN_SQRT_PRICE + 1;
        w.tickSpacing = uint24(SP);
        w.zeroForOne = true;
        w.seats[0].ticks = _sl(sb + Layout.SEAT_POSITIONS_WORD);
        w.seats[0].count = uint8(_sl(sb) >> 168);
        w.seats[0].liquidity = live;
        w.seats[0].twinWord = _sl(Layout.raceSlot(_baseSlot(), 0) + Layout.RACE_TWIN_WORD);
        w.seats[0].liquidityAtMove = RangeMath.total(_sl(sb + Layout.SEAT_LIQUIDITY_WORD));
        (w.seats[0].growthInsideBefore[0],) = manager.getFeeGrowthInside(hid, 180, 420);
    }

    function _post(ReplayIn memory w) internal view {
        (uint160 sa, int24 ta,,) = manager.getSlot0(hid);
        (uint256 g1,) = manager.getFeeGrowthGlobals(hid);
        w.slot0Post = uint256(sa) | (uint256(uint24(ta)) << 160);
        w.feeGrowthDelta = g1 - w.feeGrowthDelta;
        w.feeGrowthAfter = g1;
    }

    function testFuzz_replay_matchesTheFastPathAtAnyScale(uint256 ratio) public {
        ratio = bound(ratio, 1, 1e6);
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(180, 420, 5e18), 1, false);
        own[0].notifyHook();
        uint256 live = FullMath.mulDiv(5e18, ratio, 1000);
        own[0].modify(180, 420, int256(live) - 5e18, 0);
        _next(60);
        ReplayIn memory w = _prep();
        Lanes memory a = _lanes();
        _sw(hkey, true, -1e15);
        Lanes memory b = _lanes();
        _post(w);
        ReplayOut memory o = replay.replayCredit(w);
        assertTrue(o.exact, "the replay is exact");
        assertApproxEqAbs(o.seats[0].cons, b.c0 - a.c0, 2, "conservative credit");
        assertApproxEqAbs(o.seats[0].real + o.seats[0].excluded, b.r0 - a.r0, 2, "real fees");
        assertApproxEqAbs(o.seats[0].excluded, b.x0 - a.x0, 2, "excluded fees");
    }
}
