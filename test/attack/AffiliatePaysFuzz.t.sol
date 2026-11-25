// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {CreditMath} from "../../src/core/libraries/CreditMath.sol";

contract AffiliatePaysFuzzTest is Test {
    uint256 constant MAX = 1e30;

    function _score(uint256 f, uint256 lk, uint256 lr, uint256 lo) internal pure returns (int256) {
        uint256 liq = lr + lo;
        (, uint256 cons, uint256 capd, bool thin) = CreditMath.twinCredits(f, lk, lo + lk, liq);
        uint256 real = f * lr / liq;
        if (thin) return int256(real) - int256(capd > real ? capd : real);
        uint256 ex = CreditMath.realExcess(f, lk, lr, lo, liq);
        if (ex > real) ex = real;
        return int256(real - ex) - int256(cons);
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

    function testFuzz_addedLiquidity_payGainAtMostATenthOfItsOwnFees(
        uint256 f,
        uint256 lk,
        uint256 lr,
        uint256 lo,
        uint256 d
    ) public pure {
        (f, lk, lr, lo) = _inputs(f, lk, lr, lo);
        d = bound(d, 1, MAX);
        (,,, bool thin) = CreditMath.twinCredits(f, lk, lo + lk, lr + lo);
        vm.assume(!thin);
        int256 gain = _score(f, lk, lr, lo + d) - _score(f, lk, lr, lo);
        uint256 e = f * d / (lr + lo + d);
        assertLe(gain, int256(e / 2) + 3, "score gain at most half the added liquidity's own fees: pay at most a tenth");
    }

    function testFuzz_payGainAtMostATenthOfTheOtherLpsFees(uint256 f, uint256 lk, uint256 lr, uint256 lo) public pure {
        (f, lk, lr, lo) = _inputs(f, lk, lr, lo);
        uint256 others = f * lo / (lr + lo);
        assertLe(_score(f, lk, lr, lo), int256(others / 2) + 3, "a wash buys at most half of what it pays other LPs");
    }

    function testFuzz_theClipOnlyRemovesAGain(uint256 f, uint256 lk, uint256 lr, uint256 lo) public pure {
        (f, lk, lr, lo) = _inputs(f, lk, lr, lo);
        uint256 liq = lr + lo;
        (, uint256 cons,,) = CreditMath.twinCredits(f, lk, lo + lk, liq);
        uint256 ex = CreditMath.realExcess(f, lk, lr, lo, liq);
        if (ex != 0) assertGe(f * lr / liq + 3, cons + ex, "a clipped step stays at least even for the twin");
    }
}
