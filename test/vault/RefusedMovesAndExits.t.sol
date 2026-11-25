// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract RefusedMovesAndExitsTest is VaultBase {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant F_HELD = 1 << 22;
    uint256 constant F_EXCLUDED = 1 << 20;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _state() internal view returns (uint8) {
        return vault.commitment().state;
    }

    function test_aPushHeldFromThePreviousBlock_refusesTheCuratorsMove() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 9);
        _swTo(hkey, hid, _sq(560));
        _rollTo(c + 10);
        _refused();
        assertEq(_state(), 1, "the curator never mints more than 120 ticks from the reference");
    }

    function test_aRefusedMove_lapsesAtTheLapseBlock() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 9);
        _swTo(hkey, hid, _sq(560));
        _rollTo(c + 10);
        _refused();
        assertEq(_state(), 1);
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_state(), 0, "a commit always ends at the lapse block");
        _at(_vaultRace().end + 1);
        _sw(hkey, true, -1);
        _next(1);
        vm.prank(CURATOR);
        vault.commitFullRange();
        assertEq(_state(), 1, "and the curator can commit again once the lapse race closes");
    }

    function test_aMainRangeTakingNoLiquidity_goesOneSided() public {
        _swTo(hkey, hid, _sq(760));
        _next(20 minutes);
        _sw(hkey, true, -1e9);
        _blocks(1);
        uint256 c = _commitAt(-60, 60, 10);
        _rollTo(c + 10);
        vm.prank(CURATOR);
        ScoredVault.ExecOut memory o = vault.execute();
        assertEq(o.liquidity, 0, "the vault holds only token1 above its old range: the new range takes nothing");
        assertEq(_state(), 0, "nothing waits for a price that will never come");
        assertGt(vault.position(1).liquidity, 0, "the holding is placed one-sided next to the price");
    }

    function _exitWorld(bool exit) internal returns (int256 cons) {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(-30));
        _at(_vaultRace().end - 61);
        _sw(hkey, true, -1);
        _at(_vaultRace().end - 60);
        if (exit) _withdraw(CURATOR, vault.balanceOf(CURATOR) / 2);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_BLIND, 0);
        cons = k.cons;
    }

    function test_anExitDuringARace_leavesTheScoreUnchanged() public {
        uint256 snap = vm.snapshotState();
        int256 c1 = _exitWorld(false);
        vm.revertToStateAndDelete(snap);
        int256 c2 = _exitWorld(true);
        assertTrue(c1 != 0);
        assertApproxEqRel(c2, c1, 1e15, "an exit moves the holding and the twin together; the score stays where it was");
    }

    function _midRaceWorld(bool exit) internal returns (int256 cons, uint256 shares) {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(2, 1 hours, -1e16);
        uint256 c2 = _bn();
        vm.prank(CURATOR);
        vault.commitFullRange();
        _seedDueAt(c2, vault.commitId(), c2 + 10);
        _rollTo(c2 + 10);
        if (exit) _withdraw(CURATOR, vault.balanceOf(CURATOR) / 2);
        shares = vault.totalSupply();
        _exec(EXEC);
        _noise(6, 1 hours, -1e16);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_BLIND, 0);
        cons = k.cons;
    }

    function test_aPushInsideTheBlockWithinTheReference_isStillRefused() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        _rollTo(c + 14);
        _swTo(hkey, hid, _sq(400));
        _rollTo(c + 15);
        _sw(hkey, true, -1e9);
        _swTo(hkey, hid, _sq(279));
        _refused();
        assertEq(_state(), 1, "a push inside the block is refused even within 120 ticks of the reference");
    }

    function test_aClawbackTakesFromATrancheAtMostWhatItPaid() public {
        _setCum(1e16);
        vault.accrue();
        (uint256 minted, uint256 paid,,) = vault.tranche((_now() / 1 weeks) % 14);
        _setCum(-1e17);
        vm.recordLogs();
        vault.accrue();
        (uint256 got, uint256 burned) = _clawed(vm.getRecordedLogs());
        assertEq(got, paid, "a tranche gives back at most what it paid");
        assertEq(burned, minted, "and burns what it minted");
    }

    function _twoPositions() internal {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        vm.prank(CURATOR);
        vault.execute();
        assertGt(vault.position(1).liquidity, 0, "a side range holds what the main range could not take");
    }

    function test_dustDepositsAndASync_cannotOpenARaceOrBlockACommit() public {
        _twoPositions();
        _settleVault();
        uint256 held = lens.seat(hid, 0).heldSince;
        for (uint256 i; i < 6; i++) {
            _deposit(ALICE, 1);
        }
        hook.sync(address(vault));
        assertEq(_vaultRace().flags & F_OPEN, 0, "a permissionless sync never opens a seat-0 race");
        assertEq(lens.seat(hid, 0).heldSince, held, "nor resets its season");
        _commitAt(-600, 600, 10);
        assertEq(_state(), 1, "the curator's commit is not blocked");
    }

    function _pick(uint256 la, uint256 lb, uint256 s) internal pure returns (uint256 sh) {
        uint256 best;
        for (uint256 k = 1e15; k < 1e15 + 4000; k++) {
            uint256 ra = mulmod(la, k, s);
            uint256 rb = mulmod(lb, k, s);
            uint256 score = (ra > s / 2 ? ra : 0) + (rb < s / 8 ? s / 2 : 0);
            if (la > lb) score = (rb > s / 2 ? rb : 0) + (ra < s / 8 ? s / 2 : 0);
            if (score > best) (best, sh) = (score, k);
        }
    }

    function test_chosenExits_cannotMakeTheVaultHeldOrBlind() public {
        _twoPositions();
        for (uint256 e; e < 3; e++) {
            uint256 sh = _pick(vault.position(0).liquidity, vault.position(1).liquidity, vault.totalSupply());
            _withdraw(CURATOR, sh);
        }
        _noise(2, 10 minutes, -1e16);
        uint256 f = _vaultRace().flags;
        assertEq(f & F_HELD, 0, "an exit is a flow: the vault's swaps stay counted");
        assertEq(f & F_BLIND, 0);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & (F_BLIND | F_HELD), 0, "and the freeze and close scale it");
    }

    function test_aMoveNeverStartsTheRealArmAheadOfTheTwin() public {
        for (int24 k = -1; k <= 1; k += 2) {
            uint256 snap = vm.snapshotState();
            uint256 c = _commitAt(-600, 600, 10);
            _rollTo(c + 10);
            _sw(hkey, true, -1e9);
            (, int24 t0,,) = manager.getSlot0(hid);
            _swTo(hkey, hid, _sq(t0 + 25 * k));
            _rollTo(c + 11);
            _exec(EXEC);
            assertEq(_vaultRace().flags & F_BLIND, 0);
            uint160 sRef = planner.openPrice(address(hook), hid, c + 10);
            assertLe(
                _resultAt(0, sRef), 1e6, "the twin matches the larger of the value before and after, at the reference"
            );
            vm.revertToStateAndDelete(snap);
        }
    }

    function test_aClawbackBurnsThatFractionOfTheTranche() public {
        _setCum(1e16);
        vault.accrue();
        (uint256 minted, uint256 paid,,) = vault.tranche((_now() / 1 weeks) % 14);
        _setCum(5e15);
        vm.recordLogs();
        vault.accrue();
        (uint256 got, uint256 burned) = _clawed(vm.getRecordedLogs());
        assertGt(got, 0);
        assertEq(burned, FullMath.mulDivRoundingUp(minted, got, paid), "rounded against the curator");
    }
}
