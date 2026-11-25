// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract ForcedLapseTest is AttackBase {
    function _lapseRun(bool push) internal returns (int256 cum, RefereeLens.Race memory r) {
        _world(500, 10, 600, 20e18);
        (, int24 tm) = _spot();
        uint256 c = _commitAt(-120, 120, 10);
        uint256 lb = c + 231;
        if (push) {
            _rollTo(lb - 1);
            _swTo(hkey, hid, _sq(tm + 150));
        }
        _rollTo(lb);
        vault.lapse();
        r = _vaultRace();
        if (push) _swTo(hkey, hid, _sq(tm));
        for (uint256 i; i < 24; i++) {
            _next(1 hours);
            (, int24 t) = _spot();
            _swTo(hkey, hid, _sq(t > tm ? tm - 50 : tm + 50));
        }
        _swTo(hkey, hid, _sq(tm));
        _settleVault();
        (cum,) = lens.series(address(vault));
    }

    function test_aOneBoundaryPush_cannotHideAScoredLapsesLoss() public {
        uint256 s = vm.snapshotState();
        (int256 a, RefereeLens.Race memory ra) = _lapseRun(false);
        vm.revertToStateAndDelete(s);
        (int256 b, RefereeLens.Race memory rb) = _lapseRun(true);
        console2.log("series honest, pushed (before: -2.92e15, 0)");
        console2.logInt(a);
        console2.logInt(b);
        assertLt(a, 0, "the lapse's loss");
        assertApproxEqRel(b, a, 0.1e18, "a push at the lapse boundary changes it by little");
        assertEq(rb.twinTicks[0], ra.twinTicks[0], "the same centre");
        assertEq(rb.centre, ra.centre);
    }

    function test_aLapseCentresOnTheAnchorMean_inASwapToo() public {
        _world(500, 10, 600, 20e18);
        (, int24 tm) = _spot();
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 230);
        _swTo(hkey, hid, _sq(tm + 150));
        _rollTo(c + 231);
        _sw(hkey, true, -1e12);
        RefereeLens.Race memory r = _vaultRace();
        assertEq(r.flags & F_LAPSE, F_LAPSE);
        assertEq(r.centre, tm, "not the pushed price the block opened at");
        int24 floored = (tm / 10) * 10;
        assertEq(r.twinTicks[0], floored - 120);
        assertEq(r.twinTicks[1], floored + 120);
    }

    function test_aRealMoveSinceTheMean_isInTheLapse_stated() public {
        _world(500, 10, 600, 20e18);
        (, int24 tm) = _spot();
        uint256 c = _commitAt(-1200, 1200, 10);
        _rollTo(c + 200);
        _swTo(hkey, hid, _sq(tm + 130));
        _rollTo(c + 231);
        vault.lapse();
        _next(1 hours);
        RefereeLens.Card memory k = _settleVault();
        console2.log("a market that really moved 130 ticks since the mean, stayed there: the lapse reads");
        console2.logInt(k.cons);
        assertEq(k.flags & F_LAPSE, F_LAPSE);
        assertLt(k.cons, 0, "a loss on the record, up to a fifth of it in claw-back; a lapse never gains");
        assertGt(k.cons, -1e16, "under 1% here");
    }

    function _past(uint160 s, uint24 fee) internal pure returns (uint160) {
        uint256 g = fee < 6000 ? fee : 6000;
        uint256 q = fee / 4 < 6000 ? fee / 4 : 6000;
        return uint160(FullMath.mulDiv(s, (2e6 + g) * (2e6 + q), 4e12)) + uint160(FullMath.mulDiv(s, 1, 1e6));
    }

    function _dollars(int256 pnl, uint256 v) internal pure returns (uint256) {
        return pnl >= 0 ? 0 : FullMath.mulDiv(uint256(-pnl), 1e6, v);
    }

    function _refusedWindow(uint24 fee, int24 sp, uint256 arbEvery) internal returns (uint256 cost) {
        _world(fee, sp, 20 * sp, 20e18);
        uint256 c = _commitAt(-2 * sp, 2 * sp, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint256 v = planner.vaultValue(address(vault), so);
        (uint256 w0, uint256 w1) = _wallet();
        uint160 push = _past(so, fee);
        _swTo(hkey, hid, push);
        int256 arbTake;
        for (uint256 b = c + 11; b <= c + 40; b++) {
            _rollTo(b);
            assertFalse(planner.plan(address(vault)).ok, "every block of the window is refused");
            if (arbEvery != 0 && b % arbEvery == 0) {
                (uint256 a0, uint256 a1) = _wallet();
                _swTo(hkey, hid, so);
                arbTake += _pnl(a0, a1, so);
                _swTo(hkey, hid, push);
            }
        }
        cost = _dollars(_pnl(w0, w1, so) - arbTake, v);
        _rollTo(c + 41);
        vm.prank(BOB);
        vault.redraw();
        assertEq(vault.commitment().at, c + 41, "a fresh draw from the first block after the window");
        _rollTo(c + 231);
        vm.expectRevert(ScoredVault.TooEarly.selector);
        vault.lapse();
        assertEq(_vaultRace().flags & F_OPEN, 0, "no lapse race");
    }

    function _costs(uint256 arbEvery) internal returns (uint256[3] memory c) {
        uint24[3] memory fees = [uint24(500), 3000, 6000];
        int24[3] memory sps = [int24(10), 60, 120];
        for (uint256 i; i < 3; i++) {
            uint256 s = vm.snapshotState();
            c[i] = _refusedWindow(fees[i], sps[i], arbEvery);
            vm.revertToStateAndDelete(s);
        }
    }

    function test_aStrangersPushPastTheFee_buysOneWindowNotALapse_againstAnArbitrageurEvery5Blocks_stated() public {
        uint256[3] memory c = _costs(5);
        console2.log("dollars on a $1M vault to refuse one window at 5 / 30 / 60 bp, arbitrageur every 5 blocks");
        console2.log("before, the same pushes forced a lapse for $133 / $1,222 / $2,518");
        console2.log(c[0], c[1], c[2]);
        for (uint256 i; i < 3; i++) {
            assertGt(c[i], 0);
        }
    }

    function test_theCuratorsOwnPush_buysOneRedraw_costsOnePushAWindow_stated() public {
        uint256[3] memory none = _costs(0);
        uint256[3] memory arb = _costs(5);
        console2.log(
            "a curator's second wallet re-draws its own window: dollars a re-draw on a $1M vault, 5 / 30 / 60 bp"
        );
        console2.log("  no arbitrageur", none[0], none[1], none[2]);
        console2.log("  arbitrageur every 5 blocks", arb[0], arb[1], arb[2]);
        uint256[3] memory pinNone = [uint256(25), 236, 487];
        uint256[3] memory pinArb = [uint256(181), 1654, 3409];
        for (uint256 i; i < 3; i++) {
            assertApproxEqAbs(none[i], pinNone[i], 2, "the dodge's price, no arbitrageur");
            assertApproxEqAbs(arb[i], pinArb[i], 2, "the dodge's price, an arbitrageur every 5 blocks");
        }
    }

    function test_aRedrawnCommitStillBinds_anIdleCuratorLapsesAfterItsFreshWindow() public {
        _world(3000, 60, 1200, 20e18);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        _swTo(hkey, hid, _past(so, 3000));
        _rollTo(c + 41);
        vault.redraw();
        uint256 c2 = vault.commitment().at;
        _seedDueAt(c2, vault.commitId(), c2 + 10);
        for (uint256 b = c2 + 10; b <= c2 + 40; b++) {
            _rollTo(b);
            assertTrue(planner.plan(address(vault)).ok, "the fresh window could move, at the price that stood");
        }
        _rollTo(c2 + 41);
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        _rollTo(c2 + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE, "the dodge buys a window, not a way out");
    }

    function test_aKeeperThatSwapsBackInTheDrawnBlock_movesAnyway() public {
        _world(3000, 60, 1200, 20e18);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint256 s = vm.snapshotState();
        _swTo(hkey, hid, _past(so, 3000));
        assertFalse(planner.plan(address(vault)).ok, "the push refuses a plain execute");
        _swTo(hkey, hid, so);
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertGt(o.liquidity, 0, "back at the drawn block's opening price, in the same block, the move runs");
        vm.revertToStateAndDelete(s);
        _swTo(hkey, hid, _past(so, 3000));
        _rollTo(c + 11);
        _swTo(hkey, hid, so);
        _refused();
    }

    function _heldPastTheBand(uint24 fee, int24 sp) internal returns (uint256 cost) {
        _world(fee, sp, 20 * sp, 20e18);
        (uint160 so, int24 t0) = _spot();
        uint256 c = _commitAt(-2 * sp, 2 * sp, 10);
        uint256 v = planner.vaultValue(address(vault), so);
        _rollTo(c + 9);
        (uint256 w0, uint256 w1) = _wallet();
        _swTo(hkey, hid, _sq(t0 + 121));
        for (uint256 b = c + 10; b <= c + 40; b++) {
            _rollTo(b);
            assertFalse(planner.plan(address(vault)).ok, "the reference is 121 ticks from the commit tick");
        }
        cost = _dollars(_pnl(w0, w1, so), v);
        _rollTo(c + 41);
        assertFalse(planner.refused(address(vault)), "a reference past the commit-tick band does not queue");
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE);
    }

    function test_aHeldPushPastTheCommitBand_stillForcesALapse_stated() public {
        uint24[3] memory fees = [uint24(500), 3000, 6000];
        int24[3] memory sps = [int24(10), 60, 120];
        for (uint256 i; i < 3; i++) {
            uint256 s = vm.snapshotState();
            uint256 c = _heldPastTheBand(fees[i], sps[i]);
            vm.revertToStateAndDelete(s);
            console2.log(
                "fee pips, dollars on a $1M vault to hold 121 ticks past the commit tick, no arbitrageur; before, the same",
                fees[i],
                c
            );
            assertLt(c, 20_000);
        }
    }

    function _aDayAfter(bool moved) internal returns (uint256 value, uint256 v0, int256 cons) {
        _world(3000, 60, 1200, 20e18);
        (uint160 so, int24 t0) = _spot();
        v0 = planner.vaultValue(address(vault), so);
        uint256 c = _commitAt(-120, 120, 10);
        if (moved) {
            _rollTo(c + 11);
            _exec(EXEC);
        }
        _rollTo(c + 231);
        if (!moved) vault.lapse();
        for (uint256 i; i < 16; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? t0 + 90 : t0 - 90));
        }
        _next(1 hours);
        _swTo(hkey, hid, so);
        value = planner.vaultValue(address(vault), so);
        cons = _settleVault().cons;
    }

    function test_aForcedLapse_costsDepositorsTheMovesFees_stated() public {
        uint256 s = vm.snapshotState();
        (uint256 moved, uint256 v0,) = _aDayAfter(true);
        vm.revertToStateAndDelete(s);
        (uint256 stayed,, int256 cons) = _aDayAfter(false);
        uint256 harm = moved > stayed ? FullMath.mulDiv(moved - stayed, 1e6, v0) : 0;
        console2.log("30 bp, dollars a day on a $1M vault that the unmade move would have earned", harm);
        console2.log("the lapse's result on the record, 1e18 = the whole holding");
        console2.logInt(cons);
        assertGt(harm, 0, "the vault that stays earns less");
        assertLt(cons, 0, "the lapse writes a loss on the record");
    }

    function test_aLapseValuesAtThatMean() public {
        _world(500, 10, 600, 20e18);
        (, int24 tm) = _spot();
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 230);
        _swTo(hkey, hid, _sq(tm + 150));
        uint256 want = planner.vaultValue(address(vault), _sq(tm));
        _rollTo(c + 231);
        vault.lapse();
        assertApproxEqRel(_vaultRace().valueOpen, want, 1e15, "at the mean, not at the push");
    }
}
