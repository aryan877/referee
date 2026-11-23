// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract StatedPayGamesTest is AttackBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _steppingOut(bool out) internal returns (uint256 before, uint256 afterV) {
        uint256 cur = vault.balanceOf(CURATOR);
        _deposit(ALICE, cur);
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        before = _shareValue(cur);
        uint256 a = vault.balanceOf(ALICE);
        if (out) _withdraw(ALICE, a);
        _raceEnds(1e16);
        vault.accrue();
        _blocks(231);
        if (out) _deposit(ALICE, a);
        _raceEnds(0);
        vault.accrue();
        afterV = _shareValue(cur);
    }

    function test_aBotSteppingOutOfWins_takesFromThoseWhoStay_stated() public {
        uint256 s = vm.snapshotState();
        (uint256 a0, uint256 a1) = _steppingOut(false);
        vm.revertToStateAndDelete(s);
        (uint256 b0, uint256 b1) = _steppingOut(true);
        assertApproxEqAbs(a1, a0, a0 / 1e6, "with nobody stepping out a gain and its loss cancel");
        assertApproxEqRel(
            b0 - b1, b0 / 1000, 0.05e18, "a stayer loses w * g / 5: a tenth of a percent at w = 1/2, g = 1%"
        );
    }

    function test_aRecoveryAfterSupplyGrowth_chargesTheNewShares_stated() public {
        _raceEnds(1e16);
        vault.accrue();
        uint256 m = _escrow();
        _deposit(ALICE, 9 * vault.totalSupply());
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        _raceEnds(0);
        vault.accrue();
        assertEq(_escrow(), 0);
        _raceEnds(1e16);
        vault.accrue();
        assertApproxEqRel(
            _escrow(), 10 * m, 0.02e18, "the mark fell by the tranche, the re-earn is sized on ten times the shares"
        );
    }

    function test_aFakeLossPaysBetterAfterTheSupplyFell_stated() public {
        uint256 s = vault.totalSupply();
        _deposit(ALICE, 9 * s);
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        _raceEnds(1e16);
        vault.accrue();
        _withdraw(ALICE, vault.balanceOf(ALICE));
        uint256 stub = vault.balanceOf(CURATOR);
        uint256 v = _shareValue(stub);
        _raceEnds(0);
        vault.accrue();
        uint256 g = _shareValue(stub) - v;
        emit log_named_decimal_uint("the stub's take of a 1% loss at k = 10, % of its stake", g * 100e6 / v, 6);
        assertApproxEqRel(g, v / 50, 0.02e18, "r > 5 / (w * k): 2% of the stake, ten times a fifth of the loss");
    }

    function _whaleCut(bool cut) internal returns (uint256) {
        uint256 cur = vault.balanceOf(CURATOR);
        _deposit(ALICE, 9 * cur);
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        uint256 a = vault.balanceOf(ALICE);
        if (cut) {
            _withdraw(ALICE, a);
            _blocks(231);
            _deposit(ALICE, a);
        }
        _raceEnds(1e15);
        vault.accrue();
        return _escrow();
    }

    function test_aWhalesExitAfterACommit_andReturnOnceItEnds_cutsPayForGood_stated() public {
        uint256 s = vm.snapshotState();
        uint256 full = _whaleCut(false);
        vm.revertToStateAndDelete(s);
        uint256 cut = _whaleCut(true);
        assertApproxEqRel(cut * 10, full, 0.01e18, "a tenth of the mint, out of the vault only until the commit ends");
        (int256 mark,) = vault.payState();
        assertEq(mark, 1e15, "and the rest is forfeited");
    }

    function test_aLateRecapture_takesItsShareOfABurn_stated() public {
        _raceEnds(1e16);
        vault.accrue();
        uint256 s = vault.totalSupply();
        uint256 e = _escrow();
        uint256 w = 9 * s;
        _deposit(ALICE, w);
        uint256 v0 = _shareValue(w);
        uint256 nav = FullMath.mulDiv(_vaultValue(), e, vault.totalSupply());
        _raceEnds(0);
        vault.accrue();
        uint256 g = _shareValue(w) - v0;
        assertApproxEqRel(g, nav * 9 / 10, 0.02e18, "a whale at 9x takes 90% of a burn; it needs only the mark window");
    }
}
