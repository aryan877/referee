// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Vm} from "forge-std/Vm.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {RefereeHook} from "../../src/RefereeHook.sol";
import {VaultPlanner} from "../../src/VaultPlanner.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {RaceLib} from "../../src/libraries/RaceLib.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {DrawLib} from "../../src/libraries/DrawLib.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract DrawWindowTest is VaultBase {
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _h(bytes32 salt, uint256 n) internal pure returns (bytes32) {
        return keccak256(abi.encode(salt, n));
    }

    function _due(bytes32 parent, bytes32 id) internal pure returns (bool) {
        return uint256(keccak256(abi.encodePacked(parent, id))) < type(uint256).max / 24;
    }

    mapping(uint256 => bytes32) plan;

    function _seed(uint256 c, bytes32 salt) internal {
        for (uint256 n = c; n <= c + 231; n++) {
            plan[n] = _h(salt, n);
        }
    }

    function _offchainDraw(uint256 c, bytes32 id, bytes32 salt) internal pure returns (uint256) {
        for (uint256 n = c + 10; n < c + 200; n++) {
            if (_due(_h(salt, n - 1), id)) return n;
        }
        return 0;
    }

    function _seedNoneDue(uint256 c, bytes32 id) internal {
        for (uint256 n = c; n <= c + 231; n++) {
            bytes32 h = _h("none", n);
            for (uint256 j; _due(h, id); j++) {
                h = keccak256(abi.encode(h, j));
            }
            plan[n] = h;
        }
    }

    function _seedDueAt(uint256 c, bytes32 id, uint256 nStar) internal {
        _seedNoneDue(c, id);
        bytes32 h = _h("due", nStar);
        for (uint256 j; !_due(h, id); j++) {
            h = keccak256(abi.encode(h, j));
        }
        plan[nStar - 1] = h;
    }

    function _commitAt(int24 lo, int24 hi, uint256 nStar) internal returns (uint256 c) {
        c = _bn();
        _commit(lo, hi);
        _seedDueAt(c, vault.commitId(), nStar == 0 ? c + 10 : nStar);
    }

    function _rollTo(uint256 n) internal {
        uint256 b = _bn();
        while (b < n) {
            bytes32 h = plan[b];
            if (h != 0) vm.setBlockhash(b, h);
            b++;
            vm.roll(b);
            vm.warp(_now() + 1);
        }
    }

    function _open() internal view returns (bool o) {
        (, o,,) = vault.window();
    }

    function test_constantsWithinBlockhashRange() public pure {
        assertEq(DrawLib.MIN_WAIT, 10);
        assertEq(DrawLib.MAX_WAIT, 200);
        assertEq(DrawLib.WINDOW, 30);
        assertEq(DrawLib.LAPSE, 231);
        assertLt(DrawLib.LAPSE, 256, "every hash a window reads exists");
        assertEq(DrawLib.P_DUE, type(uint256).max / 24);
        uint256 oldest = (DrawLib.MAX_WAIT + DrawLib.WINDOW) - (DrawLib.MIN_WAIT - 1);
        assertEq(oldest, 221, "oldest parent hash read in the last window block");
    }

    function test_theRingHoldsTheWholeWindow() public pure {
        assertLe(DrawLib.WINDOW + 2, Layout.RING, "the planner's deepest read stays inside the ring");
    }

    function test_drawDependsOnlyOnParentHashAndCommitId() public {
        uint256 c = _bn();
        _commit(-600, 600);
        bytes32 id = vault.commitId();
        assertEq(id, keccak256(abi.encode(address(vault), uint256(1), c)));
        _seed(c, "A");
        uint256 expect = _offchainDraw(c, id, "A");
        assertGt(expect, 0, "this seed draws");
        _rollTo(expect - 1);
        assertFalse(_open(), "not before the drawn block");
        vm.prevrandao(bytes32(uint256(7)));
        _rollTo(expect);
        (, bool open, uint256 nStar,) = vault.window();
        assertTrue(open);
        assertEq(nStar, expect, "vault scan equals the off-chain draw");
        vm.setBlockhash(expect, keccak256("later block"));
        vm.setBlockhash(c - 1, keccak256("earlier block"));
        vm.prevrandao(bytes32(uint256(99)));
        vm.warp(_now() + 1000);
        (,, nStar,) = vault.window();
        assertEq(nStar, expect, "hashes outside the scan, prevrandao and time change nothing");
        bytes32 h = keccak256("not due");
        for (uint256 j; _due(h, id); j++) {
            h = keccak256(abi.encode(h, j));
        }
        vm.setBlockhash(expect - 1, h);
        (,, nStar,) = vault.window();
        assertGt(nStar == 0 ? type(uint256).max : nStar, expect, "the parent hash decides");
    }

    function test_noHitByTheLastDrawBlock_hasNoDraw_andTheCommitLapses() public {
        uint256 c = _bn();
        _commit(-600, 600);
        _seedNoneDue(c, vault.commitId());
        for (uint256 b = c + 199; b <= c + 230; b += 31) {
            _rollTo(b);
            (, bool open, uint256 nStar,) = vault.window();
            assertFalse(open, "before: forced at c + 200, known from the start of c + 199");
            assertEq(nStar, 0);
            vm.prank(EXEC);
            vm.expectRevert(ScoredVault.NotOpen.selector);
            vault.execute();
        }
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE, "the commit lapses, scored");
    }

    function test_theLastDrawBlock_isCPlus199_withItsWholeWindow() public {
        uint256 c = _commitAt(-600, 600, _bn() + 199);
        _rollTo(c + 198);
        assertFalse(_open());
        _rollTo(c + 199);
        (, bool open, uint256 nStar,) = vault.window();
        assertTrue(open);
        assertEq(nStar, c + 199);
        _rollTo(c + 229);
        assertTrue(_open(), "the window runs to n* + 30");
        _rollTo(c + 230);
        assertFalse(_open());
        _rollTo(c + 231);
        vault.lapse();
    }

    function test_window_notOpenBeforeMinWait() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 9);
        vm.expectRevert(ScoredVault.NotOpen.selector);
        _exec(EXEC);
        _rollTo(c + 10);
        (,, uint256 nStar,) = vault.window();
        assertEq(nStar, c + 10);
        _exec(EXEC);
    }

    function test_window_ignoresDueHashesBeforeMinWait() public {
        uint256 c = _bn();
        _commit(-600, 600);
        bytes32 id = vault.commitId();
        _seedNoneDue(c, id);
        for (uint256 n = c + 1; n <= c + 10; n++) {
            bytes32 h = _h("early", n);
            for (uint256 j; !_due(h, id); j++) {
                h = keccak256(abi.encode(h, j));
            }
            plan[n - 1] = h;
        }
        _rollTo(c + 9);
        (, bool open, uint256 nStar,) = vault.window();
        assertFalse(open, "blocks c + 1 to c + 9 are due by hash but never open a window");
        assertEq(nStar, 0);
        vm.expectRevert(ScoredVault.NotOpen.selector);
        _exec(EXEC);
        _rollTo(c + 10);
        (,, nStar,) = vault.window();
        assertEq(nStar, c + 10);
    }

    function test_lateExecute_lapses_andExpiredHashesAreNeverRead() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 41);
        assertFalse(_open());
        vm.expectRevert(ScoredVault.WindowClosed.selector);
        _exec(EXEC);
        vm.expectRevert(ScoredVault.TooEarly.selector);
        vault.lapse();
        _rollTo(c + 1000);
        (bool pending, bool open,, uint256 lapseAt) = vault.window();
        assertTrue(pending);
        assertFalse(open);
        assertEq(lapseAt, c + 231);
        assertEq(blockhash(c + 9), bytes32(0), "the parent hashes have expired");
        vm.expectRevert(ScoredVault.WindowClosed.selector);
        _exec(EXEC);
        vault.lapse();
        assertEq(_vaultRace().flags & (F_OPEN | F_LAPSE), F_OPEN | F_LAPSE, "the lapse is scored");
        assertEq(vault.commitment().state, 0);
    }

    function test_recommitReverts_whilePending() public {
        uint256 c = _commitAt(-600, 600, 0);
        vm.startPrank(CURATOR);
        vm.expectRevert(RaceLib.Armed.selector);
        vault.commit(-1200, 1200);
        vm.expectRevert(RaceLib.Armed.selector);
        vault.commitFullRange();
        vm.stopPrank();
        _rollTo(c + 10);
        assertTrue(_open());
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.Armed.selector);
        vault.commit(-60, 60);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.Armed.selector);
        vault.commit(-60, 60);
        _rollTo(c + 231);
        vault.lapse();
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.RaceOpen.selector);
        vault.commit(-60, 60);
        assertEq(vault.commitment().nonce, 1, "one commit, no re-roll");
    }

    function test_offsetsFixedAtCommit() public {
        uint256 c = _commitAt(-420, 780, 0);
        ScoredVault.Commit memory w = vault.commitment();
        assertEq(w.lowerOffset, -420);
        assertEq(w.upperOffset, 780);
        assertEq(w.at, c);
        _rollTo(c + 10);
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertEq(o.tickLower, 300 - 420);
        assertEq(o.tickUpper, 300 + 780);
    }

    function test_aCommitNeverExecuted_stillLapsesAtFixedBlock_scoredAsLapse() public {
        uint256 c = _commitAt(-180, 180, 0);
        _rollTo(c + 230);
        vm.expectRevert(ScoredVault.TooEarly.selector);
        vault.lapse();
        _rollTo(c + 231);
        vault.lapse();
        RefereeLens.Race memory r = _vaultRace();
        assertEq(r.flags & F_LAPSE, F_LAPSE);
        assertEq(r.start, _now());
        assertEq(r.nTwin, 1);
        assertEq(r.twinTicks[0], 300 - 180, "virtual range is the committed move centred on the open price");
        assertEq(r.twinTicks[1], 300 + 180);
        assertEq(vault.position(0).tickLower, -600, "the vault kept its range");
    }

    function test_lapseRace_lossCounts() public {
        uint256 c = _commitAt(-180, 180, 0);
        _rollTo(c + 231);
        vault.lapse();
        _noise(24, 1 hours, -5e16);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_LAPSE, F_LAPSE);
        assertEq(k.verdict, Layout.LOSS, "the narrow move not made would have earned more");
        (int256 cum,) = lens.series(address(vault));
        assertEq(cum, k.cons, "a lapse's loss counts");
    }

    function test_lapseRace_gainNeverCounts() public {
        uint256 c = _commitAt(-180, 180, 0);
        _rollTo(c + 231);
        vault.lapse();
        _next(60);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(60));
        _noise(24, 1 hours, -2e16);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.verdict, Layout.WIN, "keeping the wide range beat the move not made");
        (int256 cum,) = lens.series(address(vault));
        assertEq(cum, 0);
        (uint256 sh,,,) = vault.tranche((_now() / 1 weeks) % 14);
        assertEq(sh, 0, "no pay");
    }

    function test_pushWithinGuard_doesNotMoveCentre() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        uint256 snap = vm.snapshotState();
        ScoredVault.ExecOut memory a = _exec(EXEC);
        vm.revertToStateAndDelete(snap);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(295));
        assertEq(_tick(hid), 295);
        ScoredVault.ExecOut memory b = _exec(EXEC);
        assertEq(b.tickLower, a.tickLower, "centre stays on the window's opening price");
        assertEq(b.tickUpper, a.tickUpper);
        assertEq(a.tickLower, -300);
    }

    function test_pushBeyondGuard_refusesTheMove() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        uint128 l0 = vault.position(0).liquidity;
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(430));
        _refused();
        assertEq(vault.commitment().state, 1, "the commit stays pending");
        assertEq(_vaultRace().flags & F_OPEN, 0, "nothing moved: no race");
        assertEq(vault.position(0).liquidity, l0, "the positions stay");
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(300));
        _rollTo(c + 11);
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertGt(o.liquidity, 0, "any later call runs the whole move");
        assertEq(vault.commitment().state, 0);
        assertEq(vault.position(0).tickLower, -300);
    }

    function test_openingPrice_isTheDrawnBlocks() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        _rollTo(c + 12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(290));
        _rollTo(c + 14);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(285));
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertEq(o.tickLower, -300, "centred on the price at the open of n*, not on later blocks");
    }

    function _heldValue(uint160 p) internal view returns (uint256) {
        return planner.vaultValue(address(vault), p);
    }

    function test_twinValueMatchedAtWindowOpeningPrice() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(290));
        _rollTo(c + 12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(285));
        uint160 sOpen = planner.openPrice(address(hook), hid, c + 10);
        (uint256 bn, uint160 sBlock,,) = lens.ringAt(hid, lens.header(hid).ringIdx);
        assertEq(bn, _bn());
        assertEq(sOpen, TickMath.getSqrtPriceAtTick(300), "the window opened at tick 300");
        assertEq(sBlock, TickMath.getSqrtPriceAtTick(290), "the execute block opened at tick 290");
        uint256 atOpen = _heldValue(sOpen);
        assertTrue(_heldValue(sBlock) != atOpen, "not at the execute block's opening price");
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertEq(o.tickLower, -300, "the new range is centred on the window's opening price");
        RefereeLens.Race memory r = _vaultRace();
        assertGe(r.valueOpen, atOpen, "at least the holding before the move, valued at the window's opening price");
        assertEq(r.valueOpen, _heldValue(sOpen), "here the holding after it, the larger at that price");
        (uint256 a0, uint256 a1) = _amounts(sOpen, r.twinTicks[0], r.twinTicks[1], uint128(r.twinL[0]));
        assertApproxEqRel(_value1(a0, a1, sOpen), r.valueOpen, 1e3, "twin worth that at that price");
        assertLe(_value1(a0, a1, sOpen), r.valueOpen + 1);
    }

    function test_notifyFrom_refusals() public {
        vm.prank(address(vault));
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.recordMove(0, 0);
        vm.prank(ALICE);
        vm.expectRevert(Layout.NotSeated.selector);
        hook.recordMove(P0, 0);
        vm.prank(address(vault));
        hook.recordMove(P0, 0);
        assertEq(_vaultRace().flags & F_OPEN, F_OPEN, "every recordMove is a move");
    }

    function test_execute_noTrade_whatDoesNotFitSitsOneSided() public {
        uint256 c = _commitAt(-120, 180, 0);
        _rollTo(c + 10);
        uint256 v = _vaultValue();
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertGt(o.liquidity, 0);
        assertGt(o.sideLiquidity, 0, "what the range could not take at spot");
        int24 t = _tick(hid);
        assertTrue(o.sideUpper <= t || o.sideLower > t, "out of range at the price");
        (, IRefereeSource.PositionRef[] memory r) = vault.positions(address(0));
        assertEq(r.length, 2);
        assertEq(r[1].salt, bytes32(uint256(1)));
        assertEq(lens.seat(hid, 0).nPos, 2, "the referee watches both");
        assertApproxEqRel(_vaultValue(), v, 1e12, "nothing left the vault");
    }

    function test_noShareCap_aThinPoolCannotBlockTheMove() public {
        _deposit(ALICE, 60e18);
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        _lpd(hkey, -2400, 2400, -60e18, bytes32(uint256(14)));
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertGt(o.liquidity, 0, "the move runs whatever share of the pool the vault holds");
        assertEq(_vaultRace().flags & F_OPEN, F_OPEN);
    }

    function test_aMarketMoveBetweenBlocks_doesNotBlockTheMove() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 11);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(280));
        _rollTo(c + 12);
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertEq(o.tickLower, -300, "still centred on the window's opening price");
    }

    function test_aPushInsideTheBlock_refusesOnlyThatBlock() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 11);
        _sw(hkey, true, -1e12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(560));
        _refused();
        assertEq(_vaultRace().flags & F_OPEN, 0, "the push moves nothing");
        assertEq(vault.commitment().state, 1);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(300));
        _rollTo(c + 12);
        _exec(EXEC);
        assertEq(vault.position(0).tickLower, -300, "the next block's call moves the vault");
    }

    function test_execute_revertPaths() public {
        vm.expectRevert(ScoredVault.NoCommit.selector);
        _exec(EXEC);
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.NotCurator.selector);
        vault.execute();
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.NotCurator.selector);
        vault.commit(-600, 600);
        vm.expectRevert(ScoredVault.TooEarly.selector);
        vault.lapse();
        _exec(EXEC);
        vm.expectRevert(ScoredVault.NoCommit.selector);
        vault.lapse();
    }

    function test_commit_refusesBadOffsets() public {
        vm.startPrank(CURATOR);
        vm.expectRevert(ScoredVault.BadRange.selector);
        vault.commit(0, 600);
        vm.expectRevert(ScoredVault.BadRange.selector);
        vault.commit(-600, 0);
        vm.expectRevert(ScoredVault.BadRange.selector);
        vault.commit(-590, 600);
        vm.expectRevert(ScoredVault.BadRange.selector);
        vault.commit(-1260, 1200);
        vault.commit(-1200, 1200);
        vm.stopPrank();
    }

    function test_execute_opensRaceInNotify_twinIsLeftRange() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        assertEq(_vaultRace().flags & F_OPEN, 0, "commit opens nothing");
        _exec(EXEC);
        RefereeLens.Race memory r = _vaultRace();
        assertEq(r.flags & F_OPEN, F_OPEN);
        assertEq(r.flags & F_UNSEASONED, F_UNSEASONED, "the launch range was never raced");
        assertEq(r.start, _now());
        assertEq(r.end, _now() + HZN);
        assertEq(r.twinTicks[0], -600);
        assertEq(r.twinTicks[1], 600);
        assertEq(lens.seat(hid, 0).ticks[0], -300);
        assertEq(lens.seat(hid, 0).ticks[1], 900);
    }

    function test_execute_firstMoveBeforeH_isUnseasoned() public {
        _bootVault(-600, 600, 10e18);
        _next(15 minutes);
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        _exec(EXEC);
        assertEq(_vaultRace().flags & F_UNSEASONED, F_UNSEASONED);
    }

    function test_commit_beforeLaunch_andByStrangers_reverts() public {
        ScoredVault v = new ScoredVault(_cfg(CURATOR, PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)))));
        vm.prank(CURATOR);
        vm.expectRevert(ScoredVault.NotLaunched.selector);
        v.commit(-600, 600);
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.NotCurator.selector);
        vault.commitFullRange();
    }

    function test_commit_closesDueRaceFirst() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(4, 1 hours, -1e16);
        _at(_vaultRace().end + 1);
        _commit(-600, 600);
        assertEq(lens.cards(address(vault)), 1, "the race closed before the commit");
        assertEq(_vaultRace().flags & F_OPEN, 0);
        assertEq(vault.commitment().state, 1);
    }

    function test_execute_dustAsClaims_booksMatch() public {
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        _exec(EXEC);
        assertEq(manager.balanceOf(address(vault), currency0.toId()), vault.idle0());
        assertEq(manager.balanceOf(address(vault), currency1.toId()), vault.idle1());
        (uint256 i0, uint256 i1) = vault.idle(address(0));
        assertEq(i0, vault.idle0());
        assertEq(i1, vault.idle1());
    }

    function test_vault_neverSwapsItsPool() public {
        vm.recordLogs();
        _deposit(ALICE, 2e18);
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(3, 1 hours, -1e16);
        _withdraw(ALICE, 1e18);
        _at(_vaultRace().end + 1);
        uint256 c2 = _commitAt(-300, 300, 0);
        _rollTo(c2 + 231);
        vault.lapse();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bytes32 swapSig = IPoolManager.Swap.selector;
        uint256 swaps;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(manager) && logs[i].topics[0] == swapSig) {
                swaps++;
                assertTrue(logs[i].topics[2] != bytes32(uint256(uint160(address(vault)))), "the vault swapped");
            }
        }
        assertEq(swaps, 3, "only the noise swaps");
    }

    function test_aMoveIsMatchedToTheHoldingBeforeIt_atNoCost() public {
        uint256 c = _commitAt(-600, 600, 0);
        uint256 nStar = c + 10;
        _rollTo(nStar + 30);
        uint160 sOpen = planner.openPrice(address(hook), hid, nStar);
        uint256 vPre = planner.vaultValue(address(vault), sOpen);
        _exec(EXEC);
        assertApproxEqAbs(planner.vaultValue(address(vault), sOpen), vPre, 1e6, "at no cost");
        assertEq(_vaultRace().valueOpen, vPre, "the twin is matched to the holding before the move");
        RefereeLens.Card memory k = _settleVault();
        assertApproxEqAbs(k.cons, 0, 1e6, "a move with nothing else in the race scores nothing");
    }

    function test_lateLapse_startsAndCentresAtTheLapseBlock() public {
        uint256 c = _commitAt(-180, 180, 0);
        _rollTo(c + 231);
        (uint160 pL,,,) = manager.getSlot0(hid);
        uint256 vL = _heldValue(pL);
        _sw(hkey, true, -1e12);
        uint256 tL = _now();
        _rollTo(c + 260);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(900));
        _rollTo(c + 400);
        vault.lapse();
        RefereeLens.Race memory r = _vaultRace();
        assertEq(r.flags & F_LAPSE, F_LAPSE, "opened by the first swap at the lapse block");
        assertEq(r.start, tL, "the race starts at the lapse block, not at the call");
        assertEq(r.end, tL + HZN);
        int24 t = TickMath.getTickAtSqrtPrice(pL);
        int24 cL = (t / SP) * SP;
        assertEq(r.twinTicks[0], cL - 180, "centred on the lapse block's opening price");
        assertEq(r.twinTicks[1], cL + 180);
        assertApproxEqRel(r.valueOpen, vL, 1e12, "the holding valued at the lapse block's price");
        _settleVault();
        RefereeLens.Card memory k = lens.card(address(vault), lens.cards(address(vault)) - 1);
        assertEq(k.lapseDelay, 0, "opened in the lapse block itself");
    }

    function test_aLapseNobodyCalls_opensAtTheFirstSwapAnyway() public {
        uint256 c = _commitAt(-180, 180, 0);
        _rollTo(c + 240);
        _sw(hkey, true, -1e12);
        RefereeLens.Race memory r = _vaultRace();
        assertEq(r.flags & (F_OPEN | F_LAPSE), F_OPEN | F_LAPSE, "the swap opened it");
        assertEq(r.start, _now());
        _at(r.end + 1);
        vault.accrue();
        RefereeLens.Card memory k = lens.card(address(vault), 0);
        assertEq(k.lapseDelay, 9, "the card shows how many blocks after the lapse block it opened");
    }

    function test_lapseAtTheTickBound_clampsInsteadOfReverting() public {
        uint256 c = _commitAt(-60, 60, 0);
        _rollTo(c + 100);
        _lpd(hkey, minU, maxU, -20e18, S_FULL);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(-887_250));
        assertLt(_tick(hid), TickMath.minUsableTick(SP), "the price sits below the lowest usable tick");
        for (uint256 i = 1; i < 3; i++) {
            _next(16 minutes);
            _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(-887_250) + uint160(i));
        }
        _next(16 minutes);
        _rollTo(c + 231);
        vault.lapse();
        RefereeLens.Race memory r = _vaultRace();
        assertEq(r.flags & F_LAPSE, F_LAPSE, "the lapse runs");
        assertEq(r.twinTicks[0], TickMath.minUsableTick(SP));
        assertEq(r.twinTicks[1], TickMath.minUsableTick(SP) + SP, "one spacing at the bound");
        assertEq(vault.commitment().state, 0, "and the commit clears");
    }

    function test_gas_executeAtTheLastDrawBlock_drawScanBounded() public {
        uint256 snap = vm.snapshotState();
        uint256 c = _commitAt(-600, 600, 0);
        _rollTo(c + 10);
        vm.prank(EXEC);
        vault.execute();
        uint256 g0 = vm.lastCallGas().gasTotalUsed;
        vm.revertToStateAndDelete(snap);
        c = _commitAt(-600, 600, _bn() + 199);
        _rollTo(c + 199);
        (, bool open, uint256 nStar,) = vault.window();
        assertTrue(open);
        assertEq(nStar, c + 199, "every earlier draw block passed: the longest scan");
        vm.prank(EXEC);
        vault.execute();
        uint256 g = vm.lastCallGas().gasTotalUsed;
        console2.log("execute at n* = c + 10", g0);
        console2.log("execute at the last draw block (190 draw blocks scanned)", g);
        assertLt(g - g0, 40_000, "the longest draw scan adds a bounded amount");
    }
}
