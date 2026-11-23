// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {VaultFactory} from "../../src/VaultFactory.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract EmptyPoolPushTest is AttackBase {
    function _empty() internal returns (uint160 sm, uint256 v0) {
        _world(3000, 10, 600, 0);
        _swTo(hkey, hid, _sq(700));
        _next(HZN + 1);
        sm = _sq(700);
        v0 = planner.vaultValue(address(vault), sm);
    }

    function _push(int24 target) internal returns (int256 pnl, uint256 vAfter, uint256 v0) {
        uint160 sm;
        (sm, v0) = _empty();
        (uint256 t0, uint256 t1) = _wallet();
        _swTo(hkey, hid, _sq(target));
        _rotate(target);
        ScoredVault.ExecOut memory o = _move(-10, 10, 10);
        assertEq(o.tickUpper, 600 + vault.maxStep(), "the bid ends one step from the last range");
        assertEq(o.tickLower, 600 + vault.maxStep() - 20, "at the committed width");
        assertEq(o.sideLiquidity, 0, "nothing else is placed");
        _swTo(hkey, hid, _sq(o.tickLower));
        pnl = _pnl(t0, t1, sm);
        vAfter = planner.vaultValue(address(vault), sm);
    }

    function test_theEmptyPoolAttack_takesAtMostOneStep_atAnySize() public {
        int24[4] memory sz = [int24(1700), 3700, 8000, 20_700];
        for (uint256 i; i < 4; i++) {
            uint256 s = vm.snapshotState();
            (int256 p, uint256 a, uint256 v0) = _push(sz[i]);
            vm.revertToStateAndDelete(s);
            console2.log("push to tick, pusher and vault after");
            console2.logInt(sz[i]);
            _pct("  pusher, % of V; before: 9.20, 25.66, 51.64, 86.42", p, v0);
            _pct("  vault change %", int256(a) - int256(v0), v0);
            assertLe(p * 100, int256(v0) * 5, "one step of 480 ticks from a market 100 past the range: under 5%");
            assertGe(a * 100, v0 * 95);
        }
    }

    function test_theStep_atEachHorizon() public {
        _bootEnv();
        uint32[6] memory h = [uint32(600), 3600, 1 days, 2 days, 7 days, 30 days];
        int24[6] memory want = [int24(40), 40, 480, 960, 1000, 1000];
        for (uint256 i; i < 6; i++) {
            ScoredVault.Config memory c = _cfg(CURATOR, PoolKey(currency0, currency1, 3000, 10, IHooks(address(hook))));
            c.horizon = h[i];
            c.markWindow = h[i] / 4;
            assertEq(new ScoredVault(c).maxStep(), want[i]);
        }
        ScoredVault.Config memory w = _cfg(CURATOR, PoolKey(currency0, currency1, 3000, 400, IHooks(address(hook))));
        w.maxWidth = 2400;
        w.horizon = 600;
        w.markWindow = 150;
        assertEq(new ScoredVault(w).maxStep(), 800, "never under two spacings");
    }

    function test_theSpan_seedsFromTheLaunch_andFollowsTheHolding() public {
        _empty();
        assertEq(vault.spanLo(), -600);
        assertEq(vault.spanHi(), 600);
        _rotate(700);
        ScoredVault.ExecOut memory o = _move(-60, 60, 10);
        assertEq(o.liquidity, 0, "token1 only, spot inside the range: the holding is the side range");
        assertEq(vault.spanLo(), o.sideLower);
        assertEq(vault.spanHi(), o.sideUpper);
    }

    function test_aSideRangeOfDust_doesNotWidenTheSpan() public {
        _world(3000, 60, 600, 20e18);
        _swTo(hkey, hid, _sq(240));
        _swTo(hkey, hid, _sq(0));
        _next(HZN + 1);
        _swTo(hkey, hid, _sq(1));
        _next(1);
        ScoredVault.ExecOut memory o = _move(-600, 600, 10);
        assertGt(o.sideLiquidity, 0, "the fees swept are over the dust line");
        assertGt(o.sideUpper, o.tickUpper, "and reach a spacing past the main range");
        assertEq(vault.spanLo(), o.tickLower);
        assertEq(vault.spanHi(), o.tickUpper, "but do not count");
    }

    function test_aWideRangeOfRealCapital_isTheSpan() public {
        _world(3000, 60, 600, 20e18);
        _sw(hkey, true, -1);
        ScoredVault.ExecOut memory o = _move(-1200, 1200, 10);
        assertGt(o.liquidity, 0);
        assertEq(vault.spanLo(), o.sideLiquidity != 0 && o.sideLower < o.tickLower ? o.sideLower : o.tickLower);
        assertEq(vault.spanHi(), o.sideLiquidity != 0 && o.sideUpper > o.tickUpper ? o.sideUpper : o.tickUpper);
    }

    function test_withinTheStep_isTodaysMove_upToItsEdge() public {
        _empty();
        int24 edge = 600 + vault.maxStep();
        _swTo(hkey, hid, _sq(edge));
        _rotate(edge);
        ScoredVault.ExecOut memory o = _move(-60, 60, 10);
        assertEq(o.tickLower, edge - 60, "centred on the reference");
        assertEq(o.tickUpper, edge + 60);
        assertEq(o.liquidity, 0, "token1 only, spot inside the range");
        assertGt(o.sideLiquidity, 0, "the side range as ever");
    }

    function test_aTickPastTheStep_onlyBids() public {
        _empty();
        int24 edge = 600 + vault.maxStep();
        _swTo(hkey, hid, _sq(edge + 1));
        _rotate(edge + 1);
        ScoredVault.ExecOut memory o = _move(-60, 60, 10);
        assertEq(o.tickUpper, edge);
        assertEq(o.tickLower, edge - 120);
        assertGt(o.liquidity, 0, "all below spot, in token1");
        assertEq(o.sideLiquidity, 0);
        (uint256 a0, uint256 a1) = (vault.idle0(), vault.idle1());
        assertEq(a0, 0);
        assertLe(a1, 1e6, "all of it placed, dust aside");
    }

    function test_aBidLeavesTheOtherTokenIdle() public {
        _bootEnv();
        minU = TickMath.minUsableTick(60);
        maxU = TickMath.maxUsableTick(60);
        vault = _create(CURATOR, PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook))), -900, 420, 10e18);
        hkey = vault.poolKey();
        hid = vault.poolId();
        _fund(CURATOR);
        _lp(hkey, minU, maxU, 20e18, S_FULL);
        _next(HZN + 1);
        ScoredVault.ExecOut memory o = _move(-1140, 60, 10);
        assertEq(o.tickUpper, 360);
        assertGt(o.sideLiquidity, 0, "the token0 rest sits above");
        assertEq(vault.spanHi(), 360, "under an eighth of the value: not in the span");
        assertGt(o.sideUpper, 360 + vault.maxStep(), "and it reaches past the step");
        _at(_vaultRace().end + 1);
        vault.accrue();
        _swTo(hkey, hid, _sq(870));
        _rotate(870);
        o = _move(-60, 60, 10);
        assertEq(o.tickUpper, 840, "a bid one step from the span");
        assertEq(o.tickLower, 720);
        assertEq(o.sideLiquidity, 0, "no side range for a bid");
        assertGt(vault.idle0(), 1e6, "the token0 left in the old side range stays idle");
    }

    function _lowPrice(int24 t) internal returns (uint256 v0, uint160 sm) {
        _bootEnv();
        minU = TickMath.minUsableTick(60);
        maxU = TickMath.maxUsableTick(60);
        VaultFactory.Params memory p =
            _params(PoolKey(currency0, currency1, 3000, 60, IHooks(address(hook))), t - 60, t + 60, 1e28);
        p.sqrtPriceX96 = _sq(t + 100);
        vault = _createWith(CURATOR, p, 0);
        hkey = vault.poolKey();
        hid = vault.poolId();
        _fund(CURATOR);
        _next(HZN + 1);
        sm = _sq(t + 100);
        v0 = planner.vaultValue(address(vault), sm);
    }

    function test_aDustSideRange_cannotCarryTheSpan_atALowPrice() public {
        int24 t = -392_040;
        (uint256 v0, uint160 sm) = _lowPrice(t);
        (uint256 t0, uint256 t1) = _wallet();
        _sw(hkey, true, -9e9);
        _swTo(hkey, hid, sm);
        ScoredVault.ExecOut memory o = _move(-60, 2340, 10);
        int24 hi = vault.spanHi();
        console2.log("main liquidity, side liquidity, the span's top above the launch's (before: 0, 1, 1260)");
        console2.log(o.liquidity, o.sideLiquidity);
        console2.logInt(hi - t - 60);
        assertEq(o.sideUpper, t + 60, "the larger remainder by value, token1, goes below spot");
        assertLe(vault.idle1(), 1e6, "and none of it sits idle");
        _at(_vaultRace().end + 1);
        vault.accrue();
        _swTo(hkey, hid, _sq(t + 1801));
        _rotate(t + 1801);
        o = _move(-60, 60, 10);
        swapRouter.swap(
            hkey,
            SwapParams({zeroForOne: true, amountSpecified: -1e40, sqrtPriceLimitX96: _sq(o.tickLower)}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        int256 p = _pnl(t0, t1, sm);
        console2.log("the next race's bid, its top above the launch's");
        console2.logInt(o.tickUpper - t - 60);
        _pct("pusher in the next race, % of V (before: 14.87)", p, v0);
        assertLe(hi, t + 60 + vault.maxStep(), "a side range of dust does not carry the span");
        assertLe(p * 100, int256(v0) * 5, "one step");
    }

    function test_theSpanCountsWhatTheSideRangePlaced_notTheRemainder() public {
        int24 t = -392_040;
        (, uint160 sm) = _lowPrice(t);
        _sw(hkey, true, -9e9);
        _swTo(hkey, hid, sm);
        vm.mockCall(
            address(planner), abi.encodeWithSelector(planner.side.selector), abi.encode(t + 120, t + 1320, uint128(1))
        );
        ScoredVault.ExecOut memory o = _move(-60, 2340, 10);
        assertEq(o.liquidity, 0);
        assertEq(o.sideLiquidity, 1, "the side range takes dust, the rest stays idle");
        assertGt(vault.idle1(), 0);
        assertEq(vault.spanLo(), t - 60, "before: the remainder counted and the span became the dust range");
        assertEq(vault.spanHi(), t + 60);
    }

    function test_theMirror_belowTheSpan() public {
        _world(3000, 10, 600, 0);
        _swTo(hkey, hid, _sq(-700));
        _next(HZN + 1);
        int24 edge = -600 - vault.maxStep();
        _swTo(hkey, hid, _sq(edge - 1000));
        _rotate(edge - 1000);
        ScoredVault.ExecOut memory o = _move(-60, 60, 10);
        assertEq(o.tickLower, edge);
        assertEq(o.tickUpper, edge + 120);
        assertGt(o.liquidity, 0, "all above spot, in token0");
        assertEq(o.sideLiquidity, 0);
    }

    function test_aFullRangeCommitPastTheStep_refuses_andWithinItRuns() public {
        _empty();
        uint256 snap = vm.snapshotState();
        int24 edge = 600 + vault.maxStep();
        _swTo(hkey, hid, _sq(edge));
        _rotate(edge);
        uint256 c = _bn();
        vm.prank(CURATOR);
        vault.commitFullRange();
        _seedDueAt(c, vault.commitId(), c + 10);
        _rollTo(c + 10);
        assertTrue(planner.plan(address(vault)).ok);
        vm.revertToStateAndDelete(snap);
        _swTo(hkey, hid, _sq(edge + 1));
        _rotate(edge + 1);
        c = _bn();
        vm.prank(CURATOR);
        vault.commitFullRange();
        _seedDueAt(c, vault.commitId(), c + 10);
        _rollTo(c + 10);
        _refused();
    }

    function test_anEmptyHolding_keepsTheLastTicks() public {
        _bootEnv();
        VaultFactory.Params memory p = _params(hkey, 240, 360, 1e7);
        vault = _createWith(CURATOR, p, 0);
        _fund(CURATOR);
        _swTo(hkey, hid, _sq(400));
        _next(HZN + 1);
        _swTo(hkey, hid, _sq(401));
        _next(1);
        ScoredVault.ExecOut memory o = _move(-60, 60, 10);
        assertEq(o.liquidity, 0, "token1 only, spot inside the range");
        assertEq(o.sideLiquidity, 0, "and under the dust line: all idle");
        assertEq(vault.spanLo(), 240);
        assertEq(vault.spanHi(), 360);
    }

    function _dustToken0() internal {
        _swTo(hkey, hid, _sq(599));
        _swTo(hkey, hid, _sq(700));
        _next(HZN + 1);
        _swTo(hkey, hid, _sq(701));
        _next(1);
    }

    function test_aWideRangeOfDust_doesNotWidenTheSpan() public {
        (uint160 sm, uint256 v0) = _empty();
        _dustToken0();
        ScoredVault.ExecOut memory o = _move(-10, 2000, 10);
        assertGt(o.liquidity, 0, "the fee dust gives the wide range a little liquidity");
        assertGt(o.sideLiquidity, 0, "and the holding sits beside it");
        assertEq(
            vault.spanLo(), o.sideLower, "before: the wide range set the span to 2,700, and the next push took 17.43%"
        );
        assertEq(vault.spanHi(), o.sideUpper);
        _at(_vaultRace().end + 1);
        vault.accrue();
        (uint256 t0, uint256 t1) = _wallet();
        int24 target = 2650;
        _swTo(hkey, hid, _sq(target));
        _rotate(target);
        o = _move(-10, 10, 10);
        int24 stop = o.liquidity != 0 ? o.tickLower : o.sideLower;
        _swTo(hkey, hid, _sq(stop));
        int256 p = _pnl(t0, t1, sm);
        _pct("pusher after a wide range of dust, % of V", p, v0);
        assertLe(p * 100, int256(v0) * 5, "still one step");
    }
}
