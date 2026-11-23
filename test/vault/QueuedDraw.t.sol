// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RaceLib} from "../../src/libraries/RaceLib.sol";
import {DrawLib} from "../../src/libraries/DrawLib.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {AttackBase} from "../utils/AttackBase.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockArrakisModule} from "../mocks/MockArrakisModule.sol";

contract QueuedDrawTest is AttackBase {
    function _up(uint160 s, uint256 pips) internal pure returns (uint160) {
        return uint160(FullMath.mulDiv(s, 2e6 + pips, 2e6));
    }

    function _down(uint160 s, uint256 pips) internal pure returns (uint160) {
        return uint160(FullMath.mulDivRoundingUp(s, 2e6, 2e6 + pips));
    }

    function _beyond(uint160 s, uint24 fee, uint256 extra) internal pure returns (uint160) {
        uint256 a = (2e6 + uint256(fee < 6000 ? fee : 6000)) * (2e6 + uint256(fee / 4 < 6000 ? fee / 4 : 6000));
        return uint160(FullMath.mulDiv(FullMath.mulDiv(s, a, 4e12), 2e6 + extra, 2e6)) + 1;
    }

    function _beyondDown(uint160 s, uint24 fee, uint256 extra) internal pure returns (uint160) {
        uint256 a = (2e6 + uint256(fee < 6000 ? fee : 6000)) * (2e6 + uint256(fee / 4 < 6000 ? fee / 4 : 6000));
        return uint160(FullMath.mulDiv(FullMath.mulDiv(s, 4e12, a), 2e6, 2e6 + extra)) - 1;
    }

    function _canMove(uint160 o, uint160 ref, uint24 fee) internal view returns (bool) {
        uint24 q = fee / 4;
        uint256 gq = q < 6000 ? q : 6000;
        uint160 lo = uint160(FullMath.mulDivRoundingUp(o, 2e6, 2e6 + gq));
        uint160 hi = uint160(FullMath.mulDiv(o, 2e6 + gq, 2e6));
        uint160 s = ref < lo ? lo : ref > hi ? hi : ref;
        return planner.guard(s, o, q) && planner.guard(s, ref, fee);
    }

    function _armWord() internal view returns (uint256) {
        bytes32[] memory s = new bytes32[](1);
        s[0] = bytes32(Layout.seat(Layout.base(PoolId.unwrap(hid)), 0) + Layout.S_ARM);
        return uint256(hook.sloads(s)[0]);
    }

    function _pushedWindow(uint24 fee, int24 sp) internal returns (uint256 c, uint160 so) {
        _world(fee, sp, 20 * sp, 20e18);
        c = _commitAt(-2 * sp, 2 * sp, 10);
        _rollTo(c + 10);
        (so,) = _spot();
        _swTo(hkey, hid, _beyond(so, fee, 10));
    }

    function test_aCommitQueuesAFreshDraw_onlyWhenItsReferenceWasInTheBand_andNoLaterBlockLetTheGuardsPass() public {
        uint256 s0 = vm.snapshotState();
        (uint256 c, uint160 so) = _pushedWindow(3000, 60);
        uint256 s = vm.snapshotState();
        _rollTo(c + 41);
        assertTrue(planner.refused(address(vault)), "no later block let the guards pass: the price refused it");
        vault.redraw();
        assertEq(vault.commitment().at, c + 41);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        _rollTo(c + 25);
        _swTo(hkey, hid, _up(so, 2990));
        _rollTo(c + 26);
        _swTo(hkey, hid, _beyond(so, 3000, 10));
        _rollTo(c + 41);
        assertFalse(planner.refused(address(vault)), "one later block opened inside the fee: the curator could move");
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        _rollTo(c + 25);
        _swTo(hkey, hid, _up(so, 3300));
        _rollTo(c + 26);
        assertTrue(planner.plan(address(vault)).ok == false, "past the fee at the open");
        _swTo(hkey, hid, _up(so, 3000));
        assertTrue(planner.plan(address(vault)).ok, "but a quarter-fee swap back lets the guards pass in that block");
        _swTo(hkey, hid, _beyond(so, 3000, 10));
        _rollTo(c + 41);
        assertFalse(planner.refused(address(vault)), "so a curator that stays idle there still lapses");
        vm.revertToStateAndDelete(s);
        vm.revertToStateAndDelete(s0);
        _world(3000, 60, 1200, 20e18);
        (, int24 t0) = _spot();
        c = _commitAt(-120, 120, 10);
        _rollTo(c + 9);
        _swTo(hkey, hid, _sq(t0 + 121));
        _rollTo(c + 10);
        (uint160 held,) = _spot();
        _swTo(hkey, hid, _beyond(held, 3000, 10));
        _rollTo(c + 41);
        assertFalse(
            planner.refused(address(vault)), "a reference past the commit-tick band lapses, however far later opens sat"
        );
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE);
    }

    function test_theWindowsLastOpens_comeFromTheFirstEntryAfterThem_orSpot() public {
        (uint256 c, uint160 so) = _pushedWindow(3000, 60);
        uint256 s = vm.snapshotState();
        _rollTo(c + 30);
        _swTo(hkey, hid, _up(so, 1000));
        _rollTo(c + 41);
        assertFalse(planner.refused(address(vault)), "the blocks after the last swap open at spot, inside the guard");
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        _rollTo(c + 30);
        _swTo(hkey, hid, _up(so, 1000));
        _rollTo(c + 41);
        _swTo(hkey, hid, _beyond(so, 3000, 10));
        assertFalse(planner.refused(address(vault)), "or at the first entry after the window, still inside");
        vm.revertToStateAndDelete(s);
        _rollTo(c + 40);
        _swTo(hkey, hid, _up(so, 1000));
        _rollTo(c + 41);
        _swTo(hkey, hid, _beyond(so, 3000, 10));
        assertTrue(planner.refused(address(vault)), "a move back inside after the window's last open is too late");
    }

    function test_aDrawnBlockWithNoSwap_opensItsNextBlockAtTheReference_andNeverQueues() public {
        _world(3000, 60, 1200, 20e18);
        (uint160 so,) = _spot();
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 5);
        _swTo(hkey, hid, _beyond(so, 3000, 1500));
        _rollTo(c + 11);
        _swTo(hkey, hid, _beyond(_beyond(so, 3000, 1500), 3000, 10));
        _rollTo(c + 41);
        assertFalse(planner.refused(address(vault)), "block c + 11 opened at the reference, so the curator could move");
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
    }

    function test_reachable_isBothGuardsAtTheirEdges() public {
        _bootEnv();
        uint160 r = uint160(1 << 96);
        uint24[3] memory fees = [uint24(500), 3000, 100_000];
        for (uint256 i; i < 3; i++) {
            uint256 g = fees[i] < 6000 ? fees[i] : 6000;
            uint256 q = fees[i] / 4 < 6000 ? fees[i] / 4 : 6000;
            uint160 top = uint160(FullMath.mulDiv(r, (2e6 + g) * (2e6 + q), 4e12));
            uint160 bottom = uint160(FullMath.mulDivRoundingUp(r, 4e12, (2e6 + g) * (2e6 + q)));
            assertTrue(planner.reachable(top, r, fees[i]), "a quarter-fee swap back reaches the fee's edge");
            assertFalse(planner.reachable(top + 2, r, fees[i]));
            assertTrue(planner.reachable(bottom, r, fees[i]));
            assertFalse(planner.reachable(bottom - 2, r, fees[i]));
        }
    }

    function test_anyOtherCommitLapsesExactlyAsToday_aCuratorThatDoesNotExecuteWhileTheGuardsPass() public {
        _world(3000, 60, 1200, 20e18);
        uint256 c = _commitAt(-120, 120, 10);
        for (uint256 b = c + 10; b <= c + 40; b++) {
            _rollTo(b);
            assertTrue(planner.plan(address(vault)).ok, "the guards pass in every block, and the curator stays idle");
            if (b % 3 == 0) _sw(hkey, b % 2 == 0, -1e12);
        }
        _rollTo(c + 41);
        assertFalse(planner.refused(address(vault)));
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        _rollTo(c + 230);
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE, "the commit stays binding");
    }

    function test_aRedrawKeepsTheOffsetsAndCommitTick_andMovesTheLapseBlock() public {
        (uint256 c,) = _pushedWindow(3000, 60);
        _rollTo(c + 41);
        ScoredVault.Commit memory a = vault.commitment();
        uint256 arm = _armWord();
        vm.expectEmit(address(vault));
        emit ScoredVault.Redrawn(
            DrawLib.commitId(address(vault), a.nonce, a.at), DrawLib.commitId(address(vault), a.nonce + 1, c + 41)
        );
        vm.prank(BOB);
        vault.redraw();
        ScoredVault.Commit memory b = vault.commitment();
        assertEq(b.at, c + 41, "a fresh draw from the re-draw's block");
        assertEq(b.nonce, a.nonce + 1);
        assertEq(b.lowerOffset, a.lowerOffset);
        assertEq(b.upperOffset, a.upperOffset);
        assertEq(b.full, a.full);
        assertEq(b.state, 1);
        assertEq(_armWord(), arm, "offsets and commit tick unchanged at the hook");
        assertTrue(lens.header(hid).lapseArmed);
        assertEq(lens.header(hid).lapseBlock, c + 41 + 231, "the lapse block moves with the draw");
        (bool pending, bool open,, uint256 lb) = vault.window();
        assertTrue(pending);
        assertFalse(open, "no window before the re-draw's block + 10");
        assertEq(lb, c + 41 + 231);
        _rollTo(c + 231);
        vm.expectRevert(ScoredVault.TooEarly.selector);
        vault.lapse();
        _sw(hkey, true, -1e12);
        assertEq(_vaultRace().flags & F_OPEN, 0, "no swap opens the old lapse");
    }

    function test_aRedrawOpensAtTheWindowsLastBlock_andEndsBeforeTheLapseBlock() public {
        (uint256 c,) = _pushedWindow(3000, 60);
        _rollTo(c + 39);
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        _rollTo(c + 40);
        uint256 s = vm.snapshotState();
        vault.redraw();
        assertEq(vault.commitment().at, c + 40, "from the window's last block, when its open is known");
        vm.revertToStateAndDelete(s);
        _rollTo(c + 230);
        s = vm.snapshotState();
        vault.redraw();
        assertEq(vault.commitment().at, c + 230, "up to the block before the lapse block");
        vm.revertToStateAndDelete(s);
        _rollTo(c + 231);
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE, "too late: it lapses");
    }

    function test_aRedrawNeedsTheRingToReachBackToTheDrawnBlock() public {
        (uint256 c, uint160 so) = _pushedWindow(3000, 60);
        uint160 hold = _beyond(so, 3000, 10);
        for (uint256 b = c + 11; b <= c + 43; b++) {
            _rollTo(b);
            _swTo(hkey, hid, b % 2 == 0 ? hold : hold - 1);
            if (b == c + 41) assertTrue(planner.refused(address(vault)), "the first block after the window: yes");
        }
        assertFalse(planner.refused(address(vault)), "the drawn block's entry has left the ring");
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
    }

    function test_aCommitWithNoDrawLapses() public {
        _world(3000, 60, 1200, 20e18);
        uint256 c = _bn();
        _commit(-120, 120);
        bytes32 id = vault.commitId();
        for (uint256 n = c; n <= c + 231; n++) {
            bytes32 h = keccak256(abi.encode("none", n));
            for (uint256 j; _due(h, id); j++) {
                h = keccak256(abi.encode(h, j));
            }
            plan[n] = h;
        }
        _rollTo(c + 210);
        (, bool open, uint256 n,) = vault.window();
        assertFalse(open);
        assertEq(n, 0, "no block was drawn");
        vm.expectRevert(ScoredVault.NotRefused.selector);
        vault.redraw();
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE);
    }

    function test_aRedrawnCommitMovesInItsFreshWindow_centredOnItsReference() public {
        (uint256 c,) = _pushedWindow(3000, 60);
        _rollTo(c + 41);
        vault.redraw();
        _seedDueAt(c + 41, vault.commitId(), c + 41 + 10);
        _rollTo(c + 51);
        ScoredVault.ExecOut memory o = _exec(EXEC);
        (, int24 t) = _spot();
        int24 centre = (t / 60) * 60;
        assertEq(o.tickLower, centre - 120, "the fresh window's reference is the pushed price that stood");
        assertEq(o.tickUpper, centre + 120);
        assertEq(_vaultRace().flags & F_OPEN, F_OPEN, "a race opened by the move");
        assertFalse(lens.header(hid).lapseArmed);
    }

    function test_onlyTheVaultMayRearmItsLapse_andOnlyLater() public {
        (uint256 c,) = _pushedWindow(3000, 60);
        _rollTo(c + 41);
        vm.expectRevert();
        hook.rearm(c + 1000);
        vm.prank(address(vault));
        vm.expectRevert(RaceLib.Refused.selector);
        hook.rearm(c + 231);
        vm.prank(address(vault));
        hook.rearm(c + 232);
        assertEq(lens.header(hid).lapseBlock, c + 232);
        _rollTo(c + 232);
        vm.prank(address(vault));
        vm.expectRevert(RaceLib.Refused.selector);
        hook.rearm(c + 1000);
        vault.lapse();
        vm.prank(address(vault));
        vm.expectRevert(RaceLib.Refused.selector);
        hook.rearm(c + 2000);
    }

    function test_anOutsideSeat_cannotRearmThePoolsLapse() public {
        _world(3000, 60, 1200, 20e18);
        MockArrakisModule m = new MockArrakisModule(manager, hkey, false, true, 300_000);
        arrakisFactory.add(address(m), false);
        MockERC20(Currency.unwrap(currency0)).transfer(address(m), 1e27);
        MockERC20(Currency.unwrap(currency1)).transfer(address(m), 1e27);
        MockArrakisModule.Range[] memory rg = new MockArrakisModule.Range[](1);
        rg[0] = MockArrakisModule.Range(-1200, 1200);
        uint128[] memory l = new uint128[](1);
        l[0] = 8e18;
        m.place(rg, l);
        _next(12);
        hook.enrol(hkey, address(m));
        uint256 c = _commitAt(-120, 120, 10);
        vm.prank(address(m));
        vm.expectRevert(RaceLib.NotVault.selector);
        hook.rearm(c + 1000);
        assertEq(lens.header(hid).lapseBlock, c + 231);
    }

    function test_aCommitIsPending_acrossAFreshDraw_untilTheMoveOrTheLapseBlock() public {
        uint256 s = vm.snapshotState();
        (uint256 c,) = _pushedWindow(3000, 60);
        assertTrue(vault.commitPending(), "from the commit");
        _rollTo(c + 41);
        vault.redraw();
        assertTrue(vault.commitPending(), "across a queued fresh draw");
        _rollTo(c + 41 + 230);
        assertTrue(vault.commitPending());
        _rollTo(c + 41 + 231);
        assertFalse(vault.commitPending(), "the lapse block ends it, before anyone calls lapse");
        vault.lapse();
        assertFalse(vault.commitPending());
        vm.revertToStateAndDelete(s);
        _world(3000, 60, 1200, 20e18);
        assertFalse(vault.commitPending(), "none before a commit");
        uint256 c2 = _commitAt(-120, 120, 10);
        _rollTo(c2 + 10);
        _exec(EXEC);
        assertFalse(vault.commitPending(), "the move ends it");
    }

    bytes4 constant COMMIT_PENDING = bytes4(keccak256("CommitPending()"));

    function _depositRefused() internal {
        vm.prank(ALICE);
        vm.expectRevert(COMMIT_PENDING);
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
    }

    function test_aDeposit_isRefusedWhileACommitIsPending_andExitsStayOpen() public {
        _world(3000, 60, 1200, 20e18);
        _deposit(ALICE, 2e18);
        uint256 c = _commitAt(-120, 120, 10);
        _depositRefused();
        _withdraw(ALICE, 1e17);
        _rollTo(c + 10);
        _depositRefused();
        _withdraw(ALICE, 1e17);
        _exec(EXEC);
        _deposit(ALICE, 1e18);
        _at(_vaultRace().end + 1);
        vault.accrue();
        uint256 c2 = _commitAt(-120, 120, 10);
        _rollTo(c2 + 230);
        _depositRefused();
        _withdraw(ALICE, 1e17);
        _rollTo(c2 + 231);
        _deposit(ALICE, 1e18);
        assertTrue(lens.header(hid).lapseArmed, "open from the lapse block, before anyone opens the lapse");
    }

    function test_aDeposit_staysRefusedAcrossAQueuedRedraw_untilTheMove() public {
        (uint256 c,) = _pushedWindow(3000, 60);
        _depositRefused();
        _rollTo(c + 41);
        vault.redraw();
        _depositRefused();
        _withdraw(CURATOR, 1e17);
        _seedDueAt(c + 41, vault.commitId(), c + 41 + 10);
        _rollTo(c + 51);
        _depositRefused();
        _exec(EXEC);
        _deposit(ALICE, 1e18);
    }

    function test_aDeposit_staysRefusedAcrossAQueuedRedraw_untilItsLapseBlock() public {
        (uint256 c,) = _pushedWindow(3000, 60);
        _rollTo(c + 41);
        vault.redraw();
        _rollTo(c + 41 + 230);
        _depositRefused();
        _rollTo(c + 41 + 231);
        _deposit(ALICE, 1e18);
    }

    function test_gas_aRedraw_withAFullRing() public {
        (uint256 c, uint160 so) = _pushedWindow(3000, 60);
        uint160 hold = _beyond(so, 3000, 10);
        for (uint256 b = c + 11; b <= c + 40; b++) {
            _rollTo(b);
            _swTo(hkey, hid, b % 2 == 0 ? hold : hold - 1);
        }
        _rollTo(c + 41);
        uint256 g = gasleft();
        vault.redraw();
        g -= gasleft();
        console2.log("gas: a re-draw reading a full ring", g);
        assertLt(g, 200_000);
    }

    function test_aMovedCommit_cannotBeRearmed() public {
        _world(3000, 60, 1200, 20e18);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        vm.prank(address(vault));
        vm.expectRevert(RaceLib.Refused.selector);
        hook.rearm(c + 1000);
    }

    function testFuzz_aRedrawIsAllowedExactlyWhenNoLaterBlockLetTheGuardsPass(uint256 seed, uint8 tier) public {
        uint24 fee = tier % 3 == 0 ? 500 : tier % 3 == 1 ? 3000 : 6000;
        int24 sp = tier % 3 == 0 ? int24(10) : tier % 3 == 1 ? int24(60) : int24(120);
        _world(fee, sp, 20 * sp, 20e18);
        uint256 c = _commitAt(-2 * sp, 2 * sp, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        bool past = seed % 2 == 0;
        for (uint256 b = c + 10; b <= c + 40; b++) {
            if (b > c + 10) _rollTo(b);
            uint256 r = uint256(keccak256(abi.encode(seed, b)));
            if (b > c + 10 && r % 4 == 0) continue;
            bool up = (r >> 12) % 2 == 0;
            if (past) {
                _swTo(hkey, hid, up ? _beyond(so, fee, 1 + r % fee) : _beyondDown(so, fee, 1 + r % fee));
            } else {
                uint256 pips = (r >> 4) % (2 * uint256(fee));
                _swTo(hkey, hid, up ? _up(so, pips) : _down(so, pips));
            }
        }
        _rollTo(c + 41);
        bool want = true;
        for (uint256 b = c + 11; b <= c + 40; b++) {
            if (_canMove(planner.openPrice(address(hook), hid, b), so, fee)) want = false;
        }
        if (past) assertTrue(want);
        assertEq(planner.refused(address(vault)), want, "the rule, read from the ring");
        if (want) {
            vault.redraw();
            assertEq(vault.commitment().at, c + 41);
        } else {
            vm.expectRevert(ScoredVault.NotRefused.selector);
            vault.redraw();
        }
    }

    function _nearAnEdge(uint160 o, uint160 ref, uint24 fee) internal pure returns (bool) {
        uint256 a = (2e6 + uint256(fee < 6000 ? fee : 6000)) * (2e6 + uint256(fee / 4 < 6000 ? fee / 4 : 6000));
        uint256 up = uint256(ref) * a;
        uint256 lo = uint256(o) * a;
        uint256 x = uint256(o) * 4e12;
        uint256 y = uint256(ref) * 4e12;
        return (x > up ? x - up : up - x) <= up / 1e9 || (y > lo ? y - lo : lo - y) <= lo / 1e9;
    }

    function testFuzz_reachableIsTheOverlapOfTheTwoGuards(uint160 o, uint160 ref, uint8 tier) public {
        _bootEnv();
        uint24 fee = tier % 4 == 0 ? 500 : tier % 4 == 1 ? 3000 : tier % 4 == 2 ? 6000 : 100_000;
        o = uint160(bound(o, 1e18, type(uint128).max));
        ref = uint160(bound(ref, o / 2, o * 2 > type(uint128).max ? type(uint128).max : o * 2));
        if (planner.reachable(o, ref, fee) != _canMove(o, ref, fee)) {
            assertTrue(_nearAnEdge(o, ref, fee), "the two agree but within rounding of an edge");
        }
    }

    function testFuzz_aRedrawWritesOnlyTheCommitAndTheArmedLapseBlock(uint256 seed, uint8 tier) public {
        uint24 fee = tier % 3 == 0 ? 500 : tier % 3 == 1 ? 3000 : 6000;
        int24 sp = tier % 3 == 0 ? int24(10) : tier % 3 == 1 ? int24(60) : int24(120);
        _world(fee, sp, 20 * sp, 20e18);
        uint256 c = _commitAt(-2 * sp, 2 * sp, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint256 extra = 1 + seed % (4 * uint256(fee));
        _swTo(hkey, hid, seed % 3 == 0 ? _beyondDown(so, fee, extra) : _beyond(so, fee, extra));
        _rollTo(c + 41 + (seed >> 8) % 5);
        ScoredVault.Position memory p0 = vault.position(0);
        uint256 supply = vault.totalSupply();
        (uint256 i0, uint256 i1) = (vault.idle0(), vault.idle1());
        vm.record();
        vault.redraw();
        (, bytes32[] memory wv) = vm.accesses(address(vault));
        (, bytes32[] memory wh) = vm.accesses(address(hook));
        (, bytes32[] memory wm) = vm.accesses(address(manager));
        for (uint256 i; i < wv.length; i++) {
            assertEq(wv[i], wv[0], "the vault writes one word: the commit");
        }
        assertGt(wv.length, 0);
        for (uint256 i; i < wh.length; i++) {
            assertEq(uint256(wh[i]), Layout.base(PoolId.unwrap(hid)), "the hook writes its header only");
        }
        assertEq(wm.length, 0, "the pool is untouched");
        assertEq(vault.position(0).liquidity, p0.liquidity);
        assertEq(vault.totalSupply(), supply);
        assertEq(vault.idle0(), i0);
        assertEq(vault.idle1(), i1);
        assertEq(lens.header(hid).lapseBlock, vault.commitment().at + 231);
    }
}
