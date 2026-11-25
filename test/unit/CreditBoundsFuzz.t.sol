// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {CreditMath} from "../../src/core/libraries/CreditMath.sol";
import {VaultPlanner} from "../../src/vault/VaultPlanner.sol";

contract CreditBoundsFuzzTest is Test {
    uint256 constant MAX = 1e30;

    VaultPlanner planner;

    function setUp() public {
        planner = new VaultPlanner(IPoolManager(address(1)));
    }

    function _inputs(uint256 f, uint256 lk, uint256 lr, uint256 lo)
        internal
        pure
        returns (uint256, uint256, uint256, uint256)
    {
        f = bound(f, 1e6, MAX);
        lk = bound(lk, 1, MAX);
        lr = bound(lr, 0, MAX);
        lo = bound(lo, lr == 0 ? 1 : 0, MAX);
        return (f, lk, lr, lo);
    }

    function _step(uint256 f, uint256 lk, uint256 lr, uint256 lo) internal pure returns (int256 s, bool thin) {
        uint256 liq = lr + lo;
        (, uint256 cons, uint256 capd, bool t) = CreditMath.twinCredits(f, lk, lo + lk, liq);
        uint256 real = f * lr / liq;
        if (t) return (int256(real) - int256(capd > real ? capd : real), true);
        uint256 ex = CreditMath.realExcess(f, lk, lr, lo, liq);
        if (ex > real) ex = real;
        return (int256(real - ex) - int256(cons), false);
    }

    function testFuzz_aThinStep_countsItsLossCappedAndNeverAGain(uint256 f, uint256 lk, uint256 lr, uint256 lo)
        public
        pure
    {
        (f, lk, lr, lo) = _inputs(f, lk, lr, lo);
        (uint256 tw,,, bool thin) = CreditMath.twinCredits(f, lk, lo + lk, lr + lo);
        vm.assume(thin);
        (int256 s,) = _step(f, lk, lr, lo);
        uint256 real = f * lr / (lr + lo);
        assertLe(s, 0, "a left-out step never adds a gain");
        assertGe(s, -int256(tw + (tw + 1) / 2), "its loss is capped at one and a half times the trade share");
        if (real + 1 < tw + tw / 2) assertLt(s, 0, "and it counts");
    }

    function testFuzz_addedLiquidity_movesAThinStepByAtMostOneAndAHalfItsOwnFees(
        uint256 f,
        uint256 lk,
        uint256 lr,
        uint256 lo,
        uint256 d
    ) public pure {
        (f, lk, lr, lo) = _inputs(f, lk, lr, lo);
        d = bound(d, 1, MAX);
        (int256 s0, bool thin) = _step(f, lk, lr, lo);
        (int256 s1,) = _step(f, lk, lr, lo + d);
        uint256 e = f * d / (lr + lo + d);
        assertLe(s1 - s0, int256(thin ? e + e / 2 : e / 2) + 3, "a thin step moves by at most 1.5x the fees, else half");
    }

    function test_theConservativeCreditRoundsUp() public pure {
        (uint256 tw, uint256 cons,, bool thin) = CreditMath.twinCredits(1, 1, 3, 3);
        assertEq(tw, 0);
        assertEq(cons, 1, "a third of a wei of credit counts as a whole one");
        assertFalse(thin, "and rounding alone never makes a step thin");
    }

    function testFuzz_theConservativeCreditIsNeverBelowEitherBound(uint256 f, uint256 lk, uint256 lr, uint256 lo)
        public
        pure
    {
        (f, lk, lr, lo) = _inputs(f, lk, lr, lo);
        (uint256 tw, uint256 cons, uint256 capd, bool thin) = CreditMath.twinCredits(f, lk, lo + lk, lr + lo);
        assertGe(cons, FullMath.mulDivRoundingUp(f, lk, lo + lk), "at least the trade share, rounded up");
        assertGe(cons, FullMath.mulDivRoundingUp(f, lk, lr + lo), "at least the path bound, rounded up");
        assertLe(capd, cons, "the left-out credit never exceeds the conservative credit");
        if (thin) assertEq(capd, tw + (tw + 1) / 2);
    }

    function testFuzz_theGuardBoundsALogPushByTheFee(uint24 fee, int24 t0, uint24 k) public view {
        uint256 lp = bound(fee, 0, 1_000_000);
        int24 open = int24(bound(t0, -800_000, 800_000));
        int24 push = int24(uint24(bound(k, 0, 20_000)));
        uint160 so = TickMath.getSqrtPriceAtTick(open);
        bool up = planner.guard(TickMath.getSqrtPriceAtTick(open + push), so, uint24(lp));
        bool down = planner.guard(TickMath.getSqrtPriceAtTick(open - push), so, uint24(lp));
        uint256 g = lp < 6000 ? lp : 6000;
        if (up || down) {
            assertLe(
                uint256(uint24(push)) * 99_900, g * 1000 + 1000, "a push the guard lets through is at most the fee"
            );
        }
        if (push > 0 && uint256(uint24(push)) * 100_300 < g * 1000) {
            assertTrue(up && down, "and nothing smaller is refused");
        }
    }
}
