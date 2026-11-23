// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RaceLib} from "../../src/libraries/RaceLib.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {VaultFactory} from "../../src/VaultFactory.sol";
import {RaceWorldBase} from "./FlashFlows.t.sol";

abstract contract PushGuardBase is RaceWorldBase {
    using CurrencyLibrary for Currency;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    function _world(uint24 fee, int24 sp, int24 half, uint256 others) internal {
        _bootEnv();
        minU = TickMath.minUsableTick(sp);
        maxU = TickMath.maxUsableTick(sp);
        hkey = PoolKey(currency0, currency1, fee, sp, IHooks(address(hook)));
        hid = hkey.toId();
        vault = _create(CURATOR, hkey, -half, half, 10e18);
        _fund(CURATOR);
        _fund(ALICE);
        _fund(BOB);
        if (others != 0) _lp(hkey, minU, maxU, uint128(others), S_FULL);
        _next(HZN + 1);
    }

    function _pnl(uint256 t0, uint256 t1, uint160 p) internal view returns (int256) {
        return _worth(
            int256(currency0.balanceOf(address(this))) - int256(t0),
            int256(currency1.balanceOf(address(this))) - int256(t1),
            p
        );
    }

    function _wallet() internal view returns (uint256, uint256) {
        return (currency0.balanceOf(address(this)), currency1.balanceOf(address(this)));
    }

    function _pctVault(int256 x, uint256 v) internal pure returns (int256) {
        return x * 100e6 / int256(v);
    }
}

contract CommitAnchorTest is PushGuardBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
    }

    function test_aFirstCommit_waitsFifteenMinutes() public {
        uint256 born = _now();
        (, uint256 t,, uint256 n) = lens.anchor(hid);
        assertEq(t, born, "both checkpoints seeded at the launch");
        assertEq(n, born);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.AnchorYoung.selector);
        vault.commit(-120, 120);
        _at(born + 15 minutes - 1);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.AnchorYoung.selector);
        vault.commitFullRange();
        _at(born + 15 minutes);
        _commit(-120, 120);
    }

    function test_theCheckpointsMoveAtMostOncePer15Minutes_atTheFirstSwapOfABlock() public {
        uint256 born = _now();
        _next(14 minutes);
        _sw(hkey, true, -1e12);
        (, uint256 o,, uint256 n) = lens.anchor(hid);
        assertEq(o, born, "under 15 minutes: nothing moves");
        assertEq(n, born);
        _next(1 minutes);
        (,, uint256 cNew,) = lens.anchor(hid);
        _sw(hkey, true, -1e12);
        uint256 t1 = _now();
        (uint256 oc, uint256 o2, uint256 nc, uint256 n2) = lens.anchor(hid);
        assertEq(o2, born, "the newer moved to the older");
        assertEq(oc, cNew);
        assertEq(n2, t1, "and the newer is now");
        assertEq(nc, uint56(uint256(lens.header(hid).tickCum)), "at this block's cumulative");
        _sw(hkey, true, -1e12);
        (,,, uint256 n3) = lens.anchor(hid);
        assertEq(n3, t1, "a second swap in the block writes nothing");
        _next(15 minutes - 1);
        _sw(hkey, true, -1e12);
        (,,, n3) = lens.anchor(hid);
        assertEq(n3, t1);
        _next(1);
        _sw(hkey, true, -1e12);
        (, uint256 o4,, uint256 n4) = lens.anchor(hid);
        assertEq(o4, t1);
        assertEq(n4, _now());
    }

    function test_aCommitOver60TicksFromTheMean_isRefused_andARestoreLetsItRetry() public {
        _next(HZN + 1);
        int24 t0 = _tick(hid);
        _swTo(hkey, hid, _sq(t0 + 61));
        _next(1);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.AnchorFar.selector);
        vault.commit(-120, 120);
        _swTo(hkey, hid, _sq(t0));
        _next(1);
        _commit(-120, 120);
    }

    function test_exactlyAt60Ticks_passes_atBothSides() public {
        _next(HZN + 1);
        int24 t0 = _tick(hid);
        uint256 snap = vm.snapshotState();
        _swTo(hkey, hid, _sq(t0 + 60));
        _next(1);
        _commit(-120, 120);
        vm.revertToStateAndDelete(snap);
        _swTo(hkey, hid, _sq(t0 - 60));
        _next(1);
        _commit(-120, 120);
    }

    function test_aPushInTheCommitBlock_isNotTheCommitTick() public {
        _next(HZN + 1);
        int24 t0 = _tick(hid);
        _swTo(hkey, hid, _sq(t0 + 2000));
        _commit(-120, 120);
        assertEq(lens.header(hid).lapseArmed, true, "the tick is the block's opening tick, as ever");
    }

    function test_aPoolWithNoSwapsSinceItsCheckpoint_extendsAtTheCurrentTick() public {
        _next(3 days);
        (,,, uint256 n) = lens.anchor(hid);
        assertEq(lens.header(hid).obsTime, n, "no swap since the launch");
        _commit(-120, 120);
        (,,, uint256 n2) = lens.anchor(hid);
        assertEq(n2, n, "a commit writes no checkpoint");
    }

    function test_aDormantPoolAfterARealMove_needsOneSwapToForgetIt() public {
        _next(HZN + 1);
        int24 t0 = _tick(hid);
        _swTo(hkey, hid, _sq(t0 + 500));
        _next(3 days);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.AnchorFar.selector);
        vault.commit(-120, 120);
        _sw(hkey, true, -1);
        (, uint256 o,,) = lens.anchor(hid);
        assertEq(_now() - o, 3 days, "the older is now the checkpoint at the move");
        _next(1);
        _commit(-120, 120);
    }

    function test_aHeldPush_movesTheMeanOnlyByItsLength() public {
        _next(HZN + 1);
        int24 t0 = _tick(hid);
        _swTo(hkey, hid, _sq(t0 + 400));
        _next(15 minutes);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.AnchorFar.selector);
        vault.commit(-120, 120);
        _sw(hkey, true, -1);
        (,,, uint256 newer) = lens.anchor(hid);
        assertEq(newer, _now(), "the newer moved, and the older is the one before the push");
        _next(1 hours);
        _sw(hkey, true, -1);
        _next(1);
        _commit(-120, 120);
    }

    function test_theMeanHandlesTheCumulativesWrap() public {
        _next(HZN + 1);
        _sw(hkey, true, -1e12);
        int24 t0 = _tick(hid);
        uint256 B = _baseSlot();
        uint256 h = _sl(B);
        uint256 a = _sl(B + Layout.O_ANCHOR);
        uint256 top = uint256(type(uint56).max) - 1000;
        h = (h & ~(uint256(type(uint56).max) << Layout.H_CUM)) | (top << Layout.H_CUM);
        uint256 older = (uint256(uint40(_now())) << 56) | top;
        uint256 newer = (uint256(uint40(_now())) << 56) | top;
        a = (older << 96) | newer;
        vm.store(address(hook), bytes32(B), bytes32(h));
        vm.store(address(hook), bytes32(B + Layout.O_ANCHOR), bytes32(a));
        _next(1 hours);
        _sw(hkey, true, -1e12);
        (uint256 oc,, uint256 nc,) = lens.anchor(hid);
        assertEq(oc, top);
        assertLt(nc, 1e12, "the newer's cumulative wrapped past 2^56");
        _next(1);
        _commit(-120, 120);
        assertEq(_tick(hid) > t0 - 10, true);
    }

    function test_aCommitAtExtremeTicks() public {
        for (uint256 i; i < 2; i++) {
            int24 at_ = i == 0 ? int24(887_000) : int24(-887_000);
            _bootEnv();
            VaultFactory.Params memory p =
                _params(hkey, i == 0 ? int24(886_800) : minU, i == 0 ? maxU : int24(-886_800), 1e12);
            p.sqrtPriceX96 = _sq(at_);
            vault = _createWith(CURATOR, p, 0);
            _fund(CURATOR);
            _next(HZN + 1);
            _commit(-120, 120);
            assertEq(lens.header(hid).lapseArmed, true);
            assertEq(_tick(hid), at_);
        }
    }
}

contract ReferenceBandTest is PushGuardBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function test_aPushAndRestoreAtTheCommit_leavesNoStickyReference() public {
        int24 t0 = _tick(hid);
        (uint160 sm,) = _spot();
        _swTo(hkey, hid, _sq(t0 + 5000));
        _next(1);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.AnchorFar.selector);
        vault.commit(-120, 120);
        _swTo(hkey, hid, sm);
        _next(1);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1);
        (uint160 so,) = _spot();
        assertEq(planner.plan(address(vault)).sRef, sm, "the reference is the window's raw opening price");
        assertEq(planner.openPrice(address(hook), hid, c + 10), sm);
        assertGt(so, 0);
    }

    function test_aReferenceOver120TicksFromTheCommitTick_isRefused() public {
        int24 t0 = _tick(hid);
        uint256 c = _commitAt(-120, 120, 10);
        _swTo(hkey, hid, _sq(t0 + 121));
        _rollTo(c + 10);
        _sw(hkey, true, -1);
        _refused();
        _rollTo(c + 11);
        _refused();
    }

    function test_aReferenceAt120TicksFromTheCommitTick_runs() public {
        int24 t0 = _tick(hid);
        uint256 c = _commitAt(-120, 120, 10);
        _swTo(hkey, hid, _sq(t0 + 120));
        _rollTo(c + 10);
        assertTrue(planner.plan(address(vault)).ok);
    }

    function test_aReferenceSitsAtMost180TicksFromTheAnchor() public {
        int24 t0 = _tick(hid);
        uint256 snap = vm.snapshotState();
        _swTo(hkey, hid, _sq(t0 + 61));
        _next(1);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.AnchorFar.selector);
        vault.commit(-120, 120);
        vm.revertToStateAndDelete(snap);
        _swTo(hkey, hid, _sq(t0 + 60));
        _next(1);
        uint256 c = _commitAt(-120, 120, 10);
        snap = vm.snapshotState();
        _swTo(hkey, hid, _sq(t0 + 180));
        _rollTo(c + 10);
        assertTrue(planner.plan(address(vault)).ok, "60 at the commit and 120 more at the window");
        vm.revertToStateAndDelete(snap);
        _swTo(hkey, hid, _sq(t0 + 181));
        _rollTo(c + 10);
        assertFalse(planner.plan(address(vault)).ok, "and not a tick further");
    }

    function test_spotPastTheFeeFromTheReference_isRefused_inALaterBlockToo() public {
        (uint160 so, int24 t0) = _spot();
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1);
        (so, t0) = _spot();
        _swTo(hkey, hid, uint160(FullMath.mulDiv(so, 2e6 + 3100, 2e6)));
        _refused();
        _rollTo(c + 11);
        _sw(hkey, false, -1);
        _refused();
        _rollTo(c + 12);
        _swTo(hkey, hid, so);
        _rollTo(c + 13);
        _exec(EXEC);
    }

    function test_aPushBackToTheReference_isRefusedWhenTheMarketMoved() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1);
        (uint160 so,) = _spot();
        _swTo(hkey, hid, uint160(FullMath.mulDiv(so, 2e6 + 9000, 2e6)));
        _rollTo(c + 11);
        _swTo(hkey, hid, uint160(FullMath.mulDiv(so, 2e6 + 2000, 2e6)));
        assertFalse(
            planner.plan(address(vault)).ok, "inside the guard of the reference, past it from this block's open"
        );
        _rollTo(c + 12);
        assertTrue(planner.plan(address(vault)).ok, "and with the price held to the next open it runs");
    }

    function test_theGuardIsTheHalfFeeFactor_withItsCap() public view {
        uint160 s = uint160(1 << 96);
        assertTrue(planner.guard(uint160(FullMath.mulDiv(s, 2e6 + 3000, 2e6)), s, 3000));
        assertFalse(planner.guard(uint160(FullMath.mulDiv(s, 2e6 + 3000, 2e6)) + 1, s, 3000));
        assertTrue(planner.guard(uint160(FullMath.mulDivRoundingUp(s, 2e6, 2e6 + 3000)), s, 3000));
        assertFalse(planner.guard(uint160(FullMath.mulDivRoundingUp(s, 2e6, 2e6 + 3000)) - 2, s, 3000));
        assertTrue(planner.guard(uint160(FullMath.mulDiv(s, 2e6 + 6000, 2e6)), s, 100_000), "capped at 0.6%");
        assertFalse(planner.guard(uint160(FullMath.mulDiv(s, 2e6 + 6001, 2e6)), s, 100_000));
    }
}

contract BlockPushTest is PushGuardBase {
    function _twoBoundary(uint24 fee, int24 sp, uint256 others, int24 d) internal returns (bool committed) {
        _world(fee, sp, 600, others);
        (uint160 sm, int24 tm) = _spot();
        _swTo(hkey, hid, _sq(tm + d));
        _next(12);
        vm.prank(CURATOR);
        try vault.commit(-120, 120) {
            committed = true;
        } catch (bytes memory e) {
            assertEq(bytes4(e), RaceLib.AnchorFar.selector);
        }
        if (committed) return committed;
        _swTo(hkey, hid, sm);
        _next(1);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _swTo(hkey, hid, _sq(tm + d));
        _rollTo(c + 11);
        _refused();
    }

    function test_theTwoBoundaryPush_isRefusedAtK0() public {
        assertFalse(_twoBoundary(3000, 60, 0, 1000), "before: pusher +7.21% of the vault");
    }

    function test_theTwoBoundaryPush_isRefusedAtK2() public {
        assertFalse(_twoBoundary(3000, 60, 20e18, 1000), "before: pusher +5.16% of the vault");
        assertFalse(_twoBoundary(3000, 60, 20e18, 5000), "before: pusher +27.57% of the vault");
        assertFalse(_twoBoundary(500, 10, 20e18, 1000), "before: pusher +7.65% of the vault");
    }

    function test_oneBoundary_isRefusedOnASlowArbitrageursPool() public {
        _world(500, 10, 600, 20e18);
        (, int24 tm) = _spot();
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1);
        _swTo(hkey, hid, _sq(tm + 119));
        _rollTo(c + 11);
        _refused();
    }

    function _oneSided(uint24 fee, int24 sp, uint256 others, bool token1) internal {
        _world(fee, sp, 600, others);
        _swTo(hkey, hid, _sq(token1 ? int24(700) : int24(-700)));
        _next(HZN + 1);
        _swTo(hkey, hid, _sq(token1 ? int24(701) : int24(-701)));
        _next(1);
    }

    function test_anInBlockPushOnAOneSidedVault_paysNothing() public {
        _oneSided(3000, 10, 2e18, true);
        (uint160 so,) = _spot();
        uint256 c = _commitAt(-10, 70, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1);
        (so,) = _spot();
        uint256 snap = vm.snapshotState();
        _swTo(hkey, hid, uint160(FullMath.mulDiv(so, 2e6 + 3000, 2e6)));
        _refused();
        vm.revertToStateAndDelete(snap);
        (uint256 t0, uint256 t1) = _wallet();
        uint160 edge = uint160(FullMath.mulDiv(so, 2e6 + 750, 2e6));
        _swTo(hkey, hid, edge);
        _exec(EXEC);
        assertGt(vault.position(1).liquidity + vault.position(0).liquidity, 0);
        _swTo(hkey, hid, so);
        assertLe(_pnl(t0, t1, so), 1e6, "before, at four times the push: +0.044% of the vault");
    }

    struct Fz {
        uint24 fee;
        int24 sp;
        uint256 others;
        uint256 kind;
        bool up;
        uint256 pushPips;
        uint256 stopPips;
        uint256 marketPips;
        int24 w;
    }

    function _fz(uint256[8] memory x) internal pure returns (Fz memory f) {
        uint24[5] memory fees = [uint24(500), 1000, 3000, 4500, 6000];
        int24[4] memory sps = [int24(1), 10, 60, 200];
        f.fee = fees[x[0] % 5];
        f.sp = sps[x[1] % 4];
        f.kind = x[2] % 3;
        uint256[3] memory os = [uint256(0), 2e18, 20e18];
        f.others = os[x[3] % 3];
        f.up = x[4] % 2 == 0;
        f.pushPips = bound(x[5], 1, 1000);
        f.stopPips = bound(x[6], 0, 1000);
        f.marketPips = bound(x[7], 0, 2000);
        f.w = f.sp >= 60 ? int24(600) : (f.sp == 10 ? int24(100) : int24(20));
    }

    function _market(Fz memory f, uint160 so) internal pure returns (uint160) {
        uint256 g = f.fee < 6000 ? f.fee : 6000;
        return f.marketPips >= 1000
            ? uint160(FullMath.mulDiv(so, 2e9 + g * (f.marketPips - 1000), 2e9))
            : uint160(FullMath.mulDivRoundingUp(so, 2e9, 2e9 + g * (1000 - f.marketPips)));
    }

    function _pushRun(Fz memory f) internal returns (int256 pnl, uint256 v, uint256 most) {
        _world(f.fee, f.sp, 600 / f.sp * f.sp, f.others);
        if (f.kind != 0) {
            _swTo(hkey, hid, _sq(f.kind == 1 ? int24(800) : int24(-800)));
            _next(HZN + 1);
            _swTo(hkey, hid, _sq(f.kind == 1 ? int24(801) : int24(-801)));
            _next(1);
        }
        uint256 c = _commitAt(-f.w, f.w, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint160 sm = _market(f, so);
        v = planner.vaultValue(address(vault), sm);
        uint256 g = f.fee / 4 < 6000 ? f.fee / 4 : 6000;
        most = FullMath.mulDiv(v, g, 2e6);
        uint256 upMax = FullMath.mulDiv(so, 2e6 + g, 2e6);
        uint256 downMax = FullMath.mulDivRoundingUp(so, 2e6, 2e6 + g);
        uint256 target = f.up ? so + (upMax - so) * f.pushPips / 1000 : so - (so - downMax) * f.pushPips / 1000;
        (uint256 t0, uint256 t1) = _wallet();
        _swTo(hkey, hid, uint160(target));
        (uint160 sp,) = _spot();
        if (sp != target) return (0, v, most);
        _exec(EXEC);
        uint256 stop = f.up ? target - (target - so) * f.stopPips / 1000 : target + (so - target) * f.stopPips / 1000;
        if (stop != target) _swTo(hkey, hid, uint160(stop));
        pnl = _pnl(t0, t1, sm);
    }

    function testFuzz_anInBlockPush_paysAtMostAnEighthOfTheFee_atAnyMarketInTheBand(
        uint256 feeI,
        uint256 spI,
        uint256 kind,
        uint256 oI,
        uint256 up,
        uint256 push,
        uint256 stop,
        uint256 market
    ) public {
        (int256 p,, uint256 most) = _pushRun(_fz([feeI, spI, kind, oI, up, push, stop, market]));
        assertLe(
            p, int256(most) + 1e6, "a fee's quarter of push and half of it to the vault: an eighth of the fee at most"
        );
    }

    function _corners(uint256 fee) internal {
        int256 worst = type(int256).min;
        uint256 worstV;
        for (uint256 kind; kind < 3; kind++) {
            for (uint256 st; st < 3; st++) {
                uint256 market = st == 1 ? 1000 : (kind == 2 ? 2000 : 0);
                Fz memory f = _fz([fee, fee < 2 ? 1 : 2, kind, 0, kind != 2 ? 0 : 1, 1000, st * 500, market]);
                uint256 snap = vm.snapshotState();
                (int256 p, uint256 v, uint256 most) = _pushRun(f);
                vm.revertToStateAndDelete(snap);
                assertLe(p, int256(most) + 1e6);
                if (market == 1000) assertLe(p, 1e6, "with the market at the open it pays nothing");
                if (p * 1e6 / int256(v) > worst) {
                    worst = p * 1e6 / int256(v);
                    worstV = v;
                }
            }
        }
        emit log_named_decimal_int("worst pusher, % of the vault, market at the band's edge", worst * 100, 6);
    }

    function test_theGuardsEdge_5bp() public {
        _corners(0);
    }

    function test_theGuardsEdge_10bp() public {
        _corners(1);
    }

    function test_theGuardsEdge_30bp() public {
        _corners(2);
    }

    function test_theGuardsEdge_45bp() public {
        _corners(3);
    }

    function test_theGuardsEdge_60bp() public {
        _corners(4);
    }
}

contract HonestLivenessTest is PushGuardBase {
    function _tierRun(uint24 fee, int24 sp) internal {
        _world(fee, sp, 600 / sp * sp, 20e18);
        _noise(4, 5 minutes, -1e12);
        uint256 c = _commitAt(-sp * 2, sp * 2, 10);
        for (uint256 b = c + 1; b <= c + 9; b++) {
            _rollTo(b);
            _sw(hkey, b % 2 == 0, -1e12);
        }
        _rollTo(c + 10);
        uint256 snap = vm.snapshotState();
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertTrue(o.liquidity != 0 || o.sideLiquidity != 0, "an execute at the drawn block, first in it");
        vm.revertToStateAndDelete(snap);
        snap = vm.snapshotState();
        _sw(hkey, true, -1e13);
        _exec(EXEC);
        vm.revertToStateAndDelete(snap);
        _rollTo(c + 15);
        _sw(hkey, false, -1e13);
        _rollTo(c + 16);
        _exec(EXEC);
    }

    function test_anHonestExecute_passesAtEachFeeTier() public {
        _tierRun(500, 10);
        _tierRun(3000, 60);
        _tierRun(6000, 120);
    }

    function test_aFeeBelowTheFloor_isRefusedAtCreate() public {
        _bootEnv();
        VaultFactory.Params memory p =
            _params(PoolKey(currency0, currency1, 499, SP, IHooks(address(hook))), -600, 600, 10e18);
        vm.expectRevert(VaultFactory.BadCode.selector);
        this.createAs(CURATOR, p);
        p.fee = 500;
        this.createAs(CURATOR, p);
    }

    function test_aFeeAboveSixtyBasisPoints_isRefusedAtCreate() public {
        _bootEnv();
        VaultFactory.Params memory p =
            _params(PoolKey(currency0, currency1, 6001, 120, IHooks(address(hook))), -1200, 1200, 10e18);
        vm.expectRevert(VaultFactory.FeeTooHigh.selector);
        this.createAs(CURATOR, p);
        p.fee = 10_000;
        vm.expectRevert(VaultFactory.FeeTooHigh.selector);
        this.createAs(CURATOR, p);
        p.fee = 6000;
        this.createAs(CURATOR, p);
        assertEq(factory.MAX_FEE(), 6000, "60 bp: the 0.6% guard never sits inside the no-arbitrage band");
    }

    function createAs(address cur, VaultFactory.Params memory p) external {
        _createWith(cur, p, 0);
    }

    function test_aNearZeroFeeBand_refusesASingleTick() public {
        _bootEnv();
        uint160 s = _sq(0);
        assertFalse(planner.guard(_sq(1), s, 0), "zero fee: only an exact price");
        assertFalse(planner.guard(_sq(1), s, 1));
        assertFalse(planner.guard(_sq(1), s, 99));
        assertTrue(planner.guard(_sq(1), s, 100), "one basis point: one tick");
        assertTrue(planner.guard(_sq(4), s, 500), "five: four ticks");
        assertFalse(planner.guard(_sq(6), s, 500));
    }
}

contract HeldPushTest is PushGuardBase {
    struct Held {
        uint24 fee;
        int24 sp;
        uint256 others;
        bool oneSided;
        int24 atCommit;
        int24 atWindow;
        uint256 arbEvery;
        int24 w;
    }

    uint160 sMarket;
    uint256 valueBefore;
    int256 arbTake;

    function _holdThrough(Held memory x, uint256 c, uint160 hold) internal {
        arbTake = 0;
        for (uint256 b = c + 1; b <= c + 9; b++) {
            _rollTo(b);
            if (x.arbEvery != 0 && b % x.arbEvery == 0) {
                (uint256 a0, uint256 a1) = _wallet();
                _swTo(hkey, hid, sMarket);
                arbTake += _pnl(a0, a1, sMarket);
                _swTo(hkey, hid, hold);
            }
        }
    }

    function _touchPrice() internal {
        (, int24 t) = _spot();
        _swTo(hkey, hid, _sq(t + 1));
    }

    function _held(Held memory x) internal returns (int256 vaultPct, int256 pusherPct) {
        int24 half = 600 / x.sp * x.sp;
        _world(x.fee, x.sp, half, x.others);
        if (x.oneSided) {
            _swTo(hkey, hid, _sq(half + 200));
            _next(HZN + 1);
        }
        _touchPrice();
        _next(1 hours);
        int24 tm;
        (sMarket, tm) = _spot();
        valueBefore = planner.vaultValue(address(vault), sMarket);
        (uint256 t0, uint256 t1) = _wallet();
        if (x.atCommit != 0) _swTo(hkey, hid, _sq(tm + x.atCommit));
        _next(1);
        int24 w = x.w != 0 ? x.w : (x.sp < 120 ? 120 / x.sp * x.sp : x.sp);
        uint256 c = _commitAt(-w, w, 10);
        uint160 hold = _sq(tm + x.atWindow);
        _swTo(hkey, hid, hold);
        _holdThrough(x, c, hold);
        _rollTo(c + 10);
        assertTrue(planner.plan(address(vault)).ok, "the held push passes the guards");
        _exec(EXEC);
        _swTo(hkey, hid, uint160(FullMath.mulDiv(sMarket, 2e6 + (x.fee < 6000 ? x.fee : 6000), 2e6)));
        vaultPct = _pctVault(int256(planner.vaultValue(address(vault), sMarket)) - int256(valueBefore), valueBefore);
        pusherPct = _pctVault(_pnl(t0, t1, sMarket) - arbTake, valueBefore);
    }

    function _row(string memory s, Held memory x) internal {
        uint256 snap = vm.snapshotState();
        (int256 v, int256 p) = _held(x);
        vm.revertToStateAndDelete(snap);
        emit log_named_string("world", s);
        emit log_named_decimal_int("  vault %", v, 6);
        emit log_named_decimal_int("  pusher % of vault", p, 6);
    }

    function _table(uint24 fee, int24 sp, bool one) internal {
        Held memory x = Held(fee, sp, 20e18, one, 0, 120, 0, 0);
        string memory tag = string.concat(one ? "one-sided" : "50/50", " fee ", vm.toString(fee));
        _row(string.concat(tag, ", 120 ticks, no arbitrageur"), x);
        x.arbEvery = 5;
        _row(string.concat(tag, ", 120 ticks, an arbitrageur every 5 blocks"), x);
        x.arbEvery = 1;
        _row(string.concat(tag, ", 120 ticks, an arbitrageur every block"), x);
        x.arbEvery = 0;
        x.w = sp;
        _row(string.concat(tag, ", narrow, 120 ticks, no arbitrageur"), x);
        x.arbEvery = 5;
        _row(string.concat(tag, ", narrow, 120 ticks, an arbitrageur every 5 blocks"), x);
        x.arbEvery = 0;
        x.atCommit = 60;
        x.atWindow = 180;
        _row(string.concat(tag, ", narrow, 180 ticks with 60 at the commit, no arbitrageur"), x);
        x.arbEvery = 5;
        _row(string.concat(tag, ", narrow, 180 ticks with 60 at the commit, an arbitrageur every 5 blocks"), x);
        x.arbEvery = 1;
        _row(string.concat(tag, ", narrow, 180 ticks with 60 at the commit, an arbitrageur every block"), x);
        x.arbEvery = 0;
        x.w = 0;
        _row(string.concat(tag, ", 180 ticks with 60 at the commit, no arbitrageur"), x);
        x.arbEvery = 5;
        _row(string.concat(tag, ", 180 ticks with 60 at the commit, an arbitrageur every 5 blocks"), x);
        x.arbEvery = 1;
        _row(string.concat(tag, ", 180 ticks with 60 at the commit, an arbitrageur every block"), x);
        x.arbEvery = 0;
        x.others = 0;
        _row(string.concat(tag, ", 180 ticks, no other liquidity"), x);
    }

    function test_whatStaysOfTheHeldPush_5bp_5050() public {
        _table(500, 10, false);
    }

    function test_whatStaysOfTheHeldPush_5bp_oneSided() public {
        _table(500, 10, true);
    }

    function test_whatStaysOfTheHeldPush_30bp_5050() public {
        _table(3000, 60, false);
    }

    function test_whatStaysOfTheHeldPush_30bp_oneSided() public {
        _table(3000, 60, true);
    }

    function test_whatStaysOfTheHeldPush_60bp_5050() public {
        _table(6000, 120, false);
    }

    function test_whatStaysOfTheHeldPush_60bp_oneSided() public {
        _table(6000, 120, true);
    }
}
