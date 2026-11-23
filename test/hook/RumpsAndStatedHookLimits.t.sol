// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RangeMath} from "../../src/libraries/RangeMath.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";
import {MockFeeToken} from "../mocks/MockFeeToken.sol";
import {RaceWorldBase} from "../attack/FlashFlows.t.sol";

contract RumpsTest is RefereeBase {
    uint256 constant HELD = Layout.F_HELD;
    uint256 constant VOID = Layout.F_VOID;

    function setUp() public {
        _boot();
    }

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    function _vaultOnly() internal {
        _lpd(hkey, minU, maxU, -20e18, S_FULL);
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
    }

    function _rump(int24 lo, int24 hi, uint128 l) internal {
        _vaultOnly();
        _place(0, _one(-1200, 1200, 1e19), 1, false);
        own[0].notifyHook();
        _raceOnce0();
        _move(0, _one(lo, hi, l), 1, false);
        own[0].sweep();
        own[0].notifyHook();
        own[0].modify(lo, hi, -int256(uint256(l) - 1), 0);
        _next(60);
    }

    function test_aStepAtARumpBelowOneTwinUnit_inAVaultOnlyPool_writesOnlyADustGain_fastPath() public {
        _rump(-600, 600, 1e19);
        uint256 lk = lens.race(hid, 0).twinL[0];
        assertLt(lk, 1e19, "lk * c below one");
        _swTo(hkey, hid, _sq(290));
        (uint256 tw, uint256 cons, uint256 real,) = _credit(0);
        assertGt(real, 0, "one wei of fee is a whole holding per opening unit");
        assertGe(cons, real, "before: cons half of real, a gain of 0.47 of the holding from one wei of fee");
        assertEq(_flags(0) & F_UNSEASONED, 0);
        assertGt(tw, 0);
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        (int256 cum,) = lens.series(address(own[0]));
        assertLe(cum, 1e14, "a rump's dust fee buys no real gain");
    }

    function test_aStepAtARumpBelowOneTwinUnit_inAVaultOnlyPool_writesNoGain_replay() public {
        _rump(-600, 600, 1e19);
        _swTo(hkey, hid, _sq(-900));
        (, uint256 cons, uint256 real,) = _credit(0);
        assertGe(cons, real);
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        (int256 cum,) = lens.series(address(own[0]));
        assertLe(cum, 0);
    }

    function test_aVaultOnlyStepOutsideItsTwin_isExcludedAndCountsNoLoss() public {
        _vaultOnly();
        _place(0, _one(-1200, -600, 1e19), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(240, 360, 1e19), 1, false);
        own[0].notifyHook();
        _next(60);
        _swTo(hkey, hid, _sq(290));
        (uint256 tw, uint256 cons, uint256 real, uint256 xf) = _credit(0);
        assertGt(real, 0);
        assertEq(tw, 0, "the twin is out of range");
        assertEq(cons, 0, "the rule as first written counted this as a loss: the clip already excludes the fee");
        assertEq(xf, real);
    }

    function test_aStepOutsideItsTwinBesideOtherLiquidity_isClippedAtHalfTheirFees() public {
        _vaultOnly();
        _place(0, _one(-1200, -600, 1e19), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(240, 360, 1e19), 1, false);
        own[0].notifyHook();
        _lp(hkey, 240, 360, 1e18, bytes32(uint256(99)));
        _next(60);
        _swTo(hkey, hid, _sq(290));
        (, uint256 cons, uint256 real, uint256 xf) = _credit(0);
        assertEq(cons, 0, "the twin is out of range");
        assertGt(xf, 0, "real 10/11 of the fee, the clip leaves it half the others' 1/11");
        assertApproxEqRel(real - xf, real / 20, 1e15, "what counts is a twentieth of what it earned");
    }

    function test_aSaturatedExcludedWord_voids() public {
        _seatAll(false, 1);
        _openRace(0, false);
        uint256 rb = Layout.race(_baseSlot(), 0);
        uint256 m = type(uint120).max;
        vm.store(address(hook), bytes32(rb), bytes32(_sl(rb) | (F_LEFT_OUT << Layout.R_FLAGS)));
        vm.store(address(hook), bytes32(rb + Layout.R_LEFT_CREDIT), bytes32(Layout.ALLOC));
        vm.store(address(hook), bytes32(rb + Layout.R_EXCLUDED), bytes32(Layout.ALLOC | (m - 1) | ((m - 1) << 120)));
        own[0].swapSelf(true, -1e15);
        assertEq(_flags(0) & VOID, VOID, "before: clipped fees past 2^120 counted as real");
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        (int256 cum,) = lens.series(address(own[0]));
        assertEq(cum, 0, "a void race is a no call");
    }

    function test_seatZerosOnlyShapeRule_isDead() public {
        Rg[2] memory r;
        r[0] = Rg(-600, 600, 1e12);
        r[1] = Rg(-1200, 1200, 1e6);
        _place(0, r, 2, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, r, 2, false);
        own[0].notifyHook();
        own[0].modify(-1200, 1200, 2e5, 0);
        _next(60);
        _sw(hkey, true, -1e12);
        assertEq(_flags(0) & HELD, 0, "before: HELD once rounding drifted past a fixed tolerance");
    }

    function test_seatZeroEmptied_isHeld() public {
        _seatAll(false, 1);
        _openRace(0, false);
        Rg memory q = cur[0][0];
        own[0].modify(q.lo, q.hi, -int256(uint256(q.L)), 0);
        _next(60);
        _sw(hkey, true, -1e12);
        assertEq(_flags(0) & HELD, HELD);
    }

    function _two() internal pure returns (Rg[2] memory r) {
        r[0] = Rg(-720, 720, 1e18);
        r[1] = Rg(-1440, 1440, 99e18);
    }

    function test_anOutsideOwners_shapeToleranceIsRelativeToTheLiveAmounts() public {
        _seatAll(false, 1);
        _place(1, _two(), 2, false);
        hook.enrol(hkey, address(own[1]));
        _next(HZN + 1);
        _sw(hkey, true, -1);
        Rg[2] memory m;
        m[0] = Rg(-660, 660, 1e18);
        m[1] = Rg(-1320, 1320, 99e18);
        _move(1, m, 2, false);
        hook.sync(address(own[1]));
        own[1].modify(-660, 660, -int256(1e18 - 9e13), 0);
        own[1].modify(-1320, 1320, -int256(99e18 - 1), 0);
        _next(60);
        _sw(hkey, true, -1e12);
        assertEq(_flags(1) & HELD, HELD, "before: (1e18, 99e18) against (9e13, 1) passed as proportional");
    }

    function testFuzz_proportionalAtAnyScale_upToARoundingUnit(uint256 a0, uint256 a1, uint256 num, uint256 den)
        public
        pure
    {
        a0 = bound(a0, 1, type(uint96).max);
        a1 = bound(a1, 1, type(uint96).max);
        den = bound(den, 1, 1e18);
        num = bound(num, 1, den);
        uint256 b0 = FullMath.mulDiv(a0, num, den);
        uint256 b1 = FullMath.mulDiv(a1, num, den);
        vm.assume(b0 != 0 && b1 != 0);
        uint256 a = a0 | (a1 << 128);
        assertTrue(
            RangeMath.proportional(a, b0 | (b1 << 128), 2), "any pro rata change passes, down to a rounding unit"
        );
        if (b0 < 1e6 || b1 < 1e6) return;
        uint256 skew = b1 + (b1 >> 8) + 3;
        assertFalse(RangeMath.proportional(a, b0 | (skew << 128), 2), "a skew of 1/256 of the live amount does not");
    }

    function _washOn(uint128 g, uint256 passes) internal returns (int256 cost) {
        uint256 a0 = MockERC20(Currency.unwrap(currency0)).balanceOf(address(this));
        uint256 a1 = MockERC20(Currency.unwrap(currency1)).balanceOf(address(this));
        _lp(hkey, 240, 360, g, bytes32(uint256(99)));
        _next(60);
        for (uint256 i; i < passes; i++) {
            _swTo(hkey, hid, _sq(240));
            _swTo(hkey, hid, _sq(360));
        }
        _swTo(hkey, hid, _sq(300));
        _lpd(hkey, 240, 360, -int256(uint256(g)), bytes32(uint256(99)));
        uint256 b0 = MockERC20(Currency.unwrap(currency0)).balanceOf(address(this));
        uint256 b1 = MockERC20(Currency.unwrap(currency1)).balanceOf(address(this));
        uint256 p = FullMath.mulDiv(_sq(300), _sq(300), 1 << 96);
        cost = int256(FullMath.mulDiv(a0 > b0 ? a0 - b0 : 0, p, 1 << 96)) + int256(a1 > b1 ? a1 - b1 : 0)
            - int256(FullMath.mulDiv(b0 > a0 ? b0 - a0 : 0, p, 1 << 96)) - int256(b1 > a1 ? b1 - a1 : 0);
    }

    function test_harmPerCost_isTwinLessRealOverRealAtItsScaleAndOthers() public {
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _place(0, _one(-1200, 1200, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        uint128 lr = 5e18;
        _move(0, _one(-2400, 2400, lr), 1, false);
        own[0].notifyHook();
        own[0].modify(-2400, 2400, -int256(uint256(lr) / 2), 0);
        uint256 lk = lens.race(hid, 0).twinL[0];
        int256 cost = _washOn(1000e18, 8);
        assertGt(cost, 0);
        (uint256 c0, uint256 c1) = lens.twinCons(hid, 0);
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        uint256 net = c0 + c1 - (f0 + f1);
        uint256 law = FullMath.mulDiv(lk - lr, 1000, uint256(lr) / 2 + 20e18);
        uint256 seen = FullMath.mulDiv(net, 1000, uint256(cost));
        console2.log("harm per unit cost at c = 1/2, seen and by the formula (x1000)", seen, law);
        assertApproxEqRel(seen, law, 0.06e18, "(lk - lr) / (lr * c + others)");
    }
}

contract StatedHookLimitsTest is RaceWorldBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function test_flashCapitalAroundADustSwap_leavesThisStepsCreditToTheWei() public {
        _lpd(hkey, -2400, 2400, -60e18, bytes32(uint256(14)));
        _raceTheLaunch();
        _openRace(-120, 120);
        uint256 s = vault.totalSupply();
        _swTo(hkey, hid, _sq(500));
        _next(60);
        uint256 snap = vm.snapshotState();
        _sw(hkey, true, -1e6);
        assertEq(_leftCredit(0), 0, "with no flash a dust swap leaves nothing out");
        (uint256 a0, uint256 a1) = lens.twinCons(hid, 0);
        uint256 fa = _flags(0);
        vm.revertToStateAndDelete(snap);
        _deposit(ALICE, 200 * s);
        _sw(hkey, true, -1e6);
        _withdraw(ALICE, 200 * s);
        (uint256 b0, uint256 b1) = lens.twinCons(hid, 0);
        assertEq(_flags(0), fa, "price outside the range and inside the twin: here a 200x flash leaves the step unthin");
        assertEq(_leftCredit(0), 0, "and leaves nothing out");
        assertEq(b0, a0, "here the twin's credit is the step's at the size at the move, to the wei");
        assertEq(b1, a1);
    }

    function test_aLargeHoldersExit_cutsTheMintForEveryone_stayersPayOnlyTheirFraction() public {
        _raceTheLaunch();
        uint256 ours = vault.balanceOf(CURATOR);
        _deposit(ALICE, 9 * ours);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(12, 1 hours, -5e15);
        uint256 snap = vm.snapshotState();
        _settleVault();
        uint256 together = vault.balanceOf(address(vault));
        vm.revertToStateAndDelete(snap);
        _withdraw(ALICE, 9 * ours);
        _settleVault();
        uint256 alone = vault.balanceOf(address(vault));
        assertGt(together, 0);
        assertLe(alone * 9, together, "a whale's exit before H cuts the mint for all");
        int256 cum = _cumV();
        uint256 v = uint256(cum) / 5;
        assertLe(
            FullMath.mulDivRoundingUp(alone, 1e18, vault.totalSupply()),
            v + 1,
            "and a stayer pays no more than its own fraction"
        );
    }

    function test_pushesAtEveryBlockEnd_refuseTheMove_atACost() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        (uint160 so, int24 t0) = _spot();
        uint256 a0 = currency0Balance();
        uint256 a1 = currency1Balance();
        _swTo(hkey, hid, _sq(t0 + 30));
        for (uint256 b = c + 11; b <= c + 40; b++) {
            _rollTo(b);
            assertFalse(planner.plan(address(vault)).ok, "the top of the block opens pushed");
            _swTo(hkey, hid, so);
            assertFalse(planner.plan(address(vault)).ok, "a restore in the block trips the guard against its open");
            _swTo(hkey, hid, _sq(t0 + 30));
        }
        int256 cost = -_worth(int256(currency0Balance()) - int256(a0), int256(currency1Balance()) - int256(a1), so);
        emit log_named_decimal_int(
            "griefer's cost, % of the vault", cost * 100e6 / int256(planner.vaultValue(address(vault), so)), 6
        );
        assertGt(cost, 0);
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE, "the move lapses, and the lapse is scored");
    }

    function currency0Balance() internal view returns (uint256) {
        return MockERC20(Currency.unwrap(currency0)).balanceOf(address(this));
    }

    function currency1Balance() internal view returns (uint256) {
        return MockERC20(Currency.unwrap(currency1)).balanceOf(address(this));
    }

    function test_aFeeOnTransferToken_isRefusedAtADeposit_andExitsStillRun() public {
        MockFeeToken impl = new MockFeeToken();
        address t0 = Currency.unwrap(currency0);
        vm.etch(t0, address(impl).code);
        uint256 sh = 1e15;
        _deposit(ALICE, sh);
        _noise(4, 1 hours, -1e17);
        _withdraw(ALICE, sh / 2);
        assertGt(vault.idle0(), 0, "swept fees sit in the claims a short settle could lean on");
        uint256 s = vault.totalSupply();
        MockFeeToken(t0).setFee(1000);
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.TransferFailed.selector);
        vault.deposit(sh, type(uint256).max, type(uint256).max);
        assertEq(vault.totalSupply(), s, "before: the other holders paid the gap out of idle");
        _withdraw(ALICE, sh / 2);
    }
}
