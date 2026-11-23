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

contract CheapGriefingTest is AttackBase {
    function _forced(uint24 fee, int24 sp, uint256 dollars) internal returns (uint256 cost) {
        _world(fee, sp, 20 * sp, 20e18);
        uint256 c = _commitAt(-2 * sp, 2 * sp, 10);
        _rollTo(c + 10);
        (uint160 so, int24 t0) = _spot();
        uint256 v = planner.vaultValue(address(vault), so);
        (uint256 w0, uint256 w1) = _wallet();
        uint256 g = fee < 6000 ? fee : 6000;
        uint256 q = fee / 4 < 6000 ? fee / 4 : 6000;
        _swTo(
            hkey, hid, uint160(FullMath.mulDiv(so, (2e6 + g) * (2e6 + q), 4e12)) + uint160(FullMath.mulDiv(so, 1, 1e6))
        );
        int256 p = _pnl(w0, w1, so);
        cost = FullMath.mulDiv(uint256(-p), dollars, v);
        for (uint256 b = c + 11; b <= c + 40; b += 3) {
            _rollTo(b);
            assertFalse(
                planner.plan(address(vault)).ok, "one push past the fee from the reference holds the whole window"
            );
        }
        _rollTo(c + 41);
        assertTrue(planner.refused(address(vault)), "the price refused the whole window");
        uint256 s = vm.snapshotState();
        vm.prank(BOB);
        vault.redraw();
        _rollTo(c + 231);
        vm.expectRevert(ScoredVault.TooEarly.selector);
        vault.lapse();
        assertEq(vault.commitment().state, 1, "a fresh draw, not a lapse");
        vm.revertToStateAndDelete(s);
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE);
        vm.prank(CURATOR);
        vm.expectRevert();
        vault.commit(-2 * sp, 2 * sp);
        assertGt(_tick(hid), t0, "it stays inside the band");
        vm.prank(CURATOR);
        vault.withdraw(1e18, 0, 0);
    }

    function test_onePushPastTheFee_refusesOneWindow_thatNowQueuesAFreshDraw_stated() public {
        uint24[3] memory fees = [uint24(500), 3000, 6000];
        int24[3] memory sps = [int24(10), 60, 120];
        for (uint256 i; i < 3; i++) {
            uint256 s = vm.snapshotState();
            uint256 c = _forced(fees[i], sps[i], 1e6);
            vm.revertToStateAndDelete(s);
            console2.log(
                "fee pips, dollars on a $1M vault to refuse one window; before, a push past the fee alone forced a lapse for $19 / $174 / $359",
                fees[i],
                c
            );
            assertLt(c, 2000);
        }
    }

    function _fakeLoss() internal returns (uint256 e, RefereeLens.Card memory k) {
        _world(3000, 10, 600, 0);
        uint256 c = _bn();
        vm.prank(CURATOR);
        vault.commitFullRange();
        _seedDueAt(c, vault.commitId(), c + 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _at(_vaultRace().end + 1);
        vault.accrue();
        _setCum(1e16);
        vault.accrue();
        e = vault.balanceOf(address(vault));
        assertGt(e, 0);
        _next(16 minutes);
        _sw(hkey, true, -1);
        _next(1);
        _move(-120, 120, 10);
        RefereeLens.Race memory r = _vaultRace();
        assertEq(r.twinTicks[0], minU, "its twin is the full range it left");
        _swTo(hkey, hid, _sq(60_000));
        _at(r.end + 1);
        vault.accrue();
        k = lens.card(address(vault), lens.cards(address(vault)) - 1);
    }

    function test_aFreeFakeLoss_inAnEmptyPool_stated() public {
        (uint256 e, RefereeLens.Card memory k) = _fakeLoss();
        console2.log("a free push through the mark window: the loss written, and the burn");
        console2.logInt(k.cons);
        console2.log(e, vault.balanceOf(address(vault)));
        assertLt(k.cons, -5e17, "towards -100%, for gas");
        assertEq(vault.balanceOf(address(vault)), 0, "all the unvested pay burns; records and escrow only");
    }

    function test_aFakeLoss_stopsAllPayUntilTheRecordClimbsBack_stated() public {
        _fakeLoss();
        (int256 cum,) = lens.series(address(vault));
        (int256 mark,) = vault.payState();
        console2.log("record to win back before any pay, 1e18 = the whole holding");
        console2.logInt(mark - cum);
        assertGt(mark - cum, 8e17, "about nine tenths of the holding");
        _setCum(cum + 5e16);
        vault.accrue();
        assertEq(vault.balanceOf(address(vault)), 0, "a later gain of 5% of the record pays nothing");
        _setCum(mark + 1e15);
        vault.accrue();
        assertGt(vault.balanceOf(address(vault)), 0, "pay resumes only above the mark");
    }
}
