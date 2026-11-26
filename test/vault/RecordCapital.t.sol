// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {VaultBase} from "../utils/VaultBase.sol";

/// The vault keeps one number, its drawdown: how far the curator's record sits below its best. A loss adds its loss
/// against the twin's fair share, at most 1% a race; a counted gain takes it back down, never below zero; a lapse and
/// a no call add nothing. At 3% the curator is fired, for good.
contract FiringTest is VaultBase {
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _deposit(ALICE, 5e18);
        _next(HZN + 1);
    }

    function _cardOf(uint256 verdict, uint256 flags, int256 trade, int256 delta) internal {
        _next(1 hours);
        _cardWith(verdict, flags, trade);
        uint256 cb = Layout.cardSlot(address(vault));
        uint256 n = lens.cards(address(vault)) - 1;
        vm.store(
            address(hook),
            bytes32(cb + 2 + 3 * n),
            bytes32(uint256(uint128(int128(trade))) | (uint256(uint128(int128(delta))) << 128))
        );
        (int256 cum,) = lens.series(address(vault));
        _setCum(cum + delta);
        vault.accrue();
    }

    function _winOf(int256 gain) internal {
        _cardOf(Layout.WIN, 0, gain, gain);
    }

    function _twoRanges() internal {
        _raceTheLaunch();
        _move(-120, 120);
        assertGt(vault.position(0).liquidity, 0);
        assertGt(vault.position(1).liquidity, 0, "the move left a side range");
        for (uint256 i; i < 6; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -3e17);
        }
        _at(_vaultRace().end + 1);
        vault.accrue();
    }

    function test_aLoss_addsItsFairLoss_cappedAtOnePercent() public {
        _cardOf(Layout.LOSS, 0, -0.4e16, -0.7e16);
        assertEq(vault.drawdown(), 0.4e16, "the loss against the fair share, not the stricter credit");
        _cardOf(Layout.LOSS, 0, -2.5e16, -3e16);
        assertEq(vault.drawdown(), 1.4e16, "at most 1% a race");
    }

    function test_aLapse_neverMovesTheDrawdown() public {
        _cardOf(Layout.LOSS, Layout.F_LAPSE, -5e16, -5e16);
        _cardOf(Layout.NO_CALL, Layout.F_LAPSE, 0.1e16, -0.4e16);
        assertEq(vault.drawdown(), 0, "a lapse never moves the vault, so it never moves its drawdown");
        _lose(-0.3e16);
        assertEq(vault.drawdown(), 0.3e16, "a moved race's loss counts");
    }

    function test_aNoCallShortfall_neverMovesTheDrawdown() public {
        _cardOf(Layout.NO_CALL, 0, 0.05e16, -0.6e16);
        _cardOf(Layout.NO_CALL, Layout.F_THIN, 0, -0.9e16);
        assertEq(vault.drawdown(), 0, "a no call is no evidence of a loss");
    }

    function test_aCountedGain_winsBackTheDrawdown_butBanksNothingBelowZero() public {
        _lose(-1e16);
        _winOf(0.4e16);
        assertEq(vault.drawdown(), 0.6e16, "a counted gain wins back its size");
        _winOf(2e16);
        assertEq(vault.drawdown(), 0, "never below zero");
        _lose(-0.5e16);
        assertEq(vault.drawdown(), 0.5e16, "the earlier surplus banked nothing");
        _cardOf(Layout.WIN, Layout.F_MARK, 0.8e16, 0);
        assertEq(vault.drawdown(), 0.5e16, "a blocked win counts nothing");
    }

    function test_threeOnePercentLosses_passTheFloor_twoDoNot() public {
        _lose(-2.5e16);
        _lose(-1e16);
        assertEq(vault.drawdown(), 2e16);
        assertFalse(vault.fired(), "two losses, however large, never fire");
        _lose(-1e16);
        assertEq(vault.drawdown(), vault.FIRE_DRAWDOWN());
        assertTrue(vault.fired(), "the third, exactly at 3%, fires");
    }

    function test_pastTheFloor_commitAndDepositRevertFired_withdrawPays() public {
        _fireNow();
        vm.prank(CURATOR);
        vm.expectRevert(ScoredVault.Fired.selector);
        vault.commit(-600, 600);
        vm.prank(CURATOR);
        vm.expectRevert(ScoredVault.Fired.selector);
        vault.commitFullRange();
        vm.prank(BOB);
        vm.expectRevert(ScoredVault.Fired.selector);
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
        uint256 sh = vault.balanceOf(ALICE);
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        (uint256 o0, uint256 o1) = _withdraw(ALICE, sh);
        assertEq(o0, e0, "the exit pays its pro rata slice");
        assertEq(o1, e1);
        vault.fire();
        sh = vault.balanceOf(CURATOR);
        (e0, e1) = _expectedExit(sh);
        (o0, o1) = _withdraw(CURATOR, sh);
        assertEq(o0, e0, "and so it does once parked");
        assertEq(o1, e1);
    }

    function test_fire_refusedAboveTheFloor_andTwice() public {
        vm.expectRevert(ScoredVault.NotFired.selector);
        vault.fire();
        _lose(-1e16);
        _lose(-1e16);
        vm.expectRevert(ScoredVault.NotFired.selector);
        vault.fire();
        _lose(-1e16);
        vm.prank(BOB);
        vault.fire();
        assertTrue(vault.parked());
        (uint128 i0, uint128 i1) = (vault.idle0(), vault.idle1());
        vm.expectRevert(ScoredVault.NotFired.selector);
        vault.fire();
        assertEq(vault.idle0(), i0, "a second call changes nothing");
        assertEq(vault.idle1(), i1);
    }

    function test_fire_isAnyones_burnsBothRangesIntoClaims_andEveryHolderExitsAtItsShare() public {
        _twoRanges();
        _fireNow();
        uint256 before = _vaultValue();
        uint256 supply = vault.totalSupply();
        vm.recordLogs();
        vm.prank(address(0xF00));
        vault.fire();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool emitted;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(vault) && logs[i].topics[0] == ScoredVault.CuratorFired.selector) {
                emitted = true;
            }
        }
        assertTrue(emitted, "CuratorFired");
        for (uint256 k; k < 2; k++) {
            ScoredVault.Position memory p = vault.position(k);
            (uint128 l,,) = manager.getPositionInfo(hid, address(vault), p.tickLower, p.tickUpper, bytes32(k));
            assertEq(l, 0, "both ranges are out of the pool");
            assertEq(p.liquidity, 0);
        }
        assertEq(manager.balanceOf(address(vault), currency0.toId()), vault.idle0(), "all of it is claims");
        assertEq(manager.balanceOf(address(vault), currency1.toId()), vault.idle1());
        assertApproxEqAbs(_vaultValue(), before, 4, "parking at the same price keeps the value");
        (uint256 i0, uint256 i1) = (vault.idle0(), vault.idle1());
        address[3] memory holders = [ALICE, CURATOR, address(vault)];
        for (uint256 h; h < 2; h++) {
            uint256 sh = vault.balanceOf(holders[h]);
            (uint256 o0, uint256 o1) = _withdraw(holders[h], sh);
            assertEq(o0, FullMath.mulDiv(i0, sh, supply), "its share of the idle claims");
            assertEq(o1, FullMath.mulDiv(i1, sh, supply));
            (i0, i1, supply) = (i0 - o0, i1 - o1, supply - sh);
        }
    }

    function test_fireAtAPushedPrice_leavesHoldersNoWorseAtTheMarketPrice() public {
        _twoRanges();
        _fireNow();
        int24[2] memory pushes = [int24(900), -900];
        for (uint256 j; j < 2; j++) {
            uint256 s = vm.snapshotState();
            (uint160 market,,,) = manager.getSlot0(hid);
            uint256 held = planner.vaultValue(address(vault), market);
            _next(1);
            _swTo(hkey, hid, _sq(_tick(hid) + pushes[j]));
            vault.fire();
            _swTo(hkey, hid, market);
            uint256 parkedValue = planner.vaultValue(address(vault), market);
            console2.log("push ticks, value held at the market price before and after parking at the push");
            console2.logInt(pushes[j]);
            console2.log(held, parkedValue);
            assertGe(parkedValue, held, "a burn at any price leaves holders at least the position's market value");
            vm.revertToStateAndDelete(s);
        }
    }

    function test_aFiredVault_keepsVestingEscrow_andMintsOrClawsNothing() public {
        _winOf(5e16);
        _fireNow();
        uint256 escrow = vault.balanceOf(address(vault));
        assertGt(escrow, 0, "pay still in escrow after the claw-backs");
        uint256 curator = vault.balanceOf(CURATOR);
        uint256 supply = vault.totalSupply();
        vault.fire();
        vm.recordLogs();
        _next(15 weeks);
        vault.releasePay();
        vm.prank(CURATOR);
        vm.expectRevert(ScoredVault.Fired.selector);
        vault.commit(-600, 600);
        vault.accrue();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            assertTrue(logs[i].topics[0] != ScoredVault.PayAccrued.selector, "no new pay");
            assertTrue(logs[i].topics[0] != ScoredVault.PayClawedBack.selector, "no new claw-back");
        }
        assertEq(vault.balanceOf(address(vault)), 0, "the escrow vested by its schedule");
        assertEq(vault.balanceOf(CURATOR), curator + escrow);
        assertEq(vault.totalSupply(), supply);
    }

    function test_aFiredVault_staysFired_whateverTheRecordDoesNext() public {
        _fireNow();
        _winOf(5e16);
        assertEq(vault.drawdown(), vault.FIRE_DRAWDOWN(), "frozen at the floor");
        assertTrue(vault.fired(), "a fired curator stays fired");
    }

    function test_aZeroDeltaCardBeforeALoss_theLossIsReadFromTheNewestCard() public {
        _cardOf(Layout.WIN, Layout.F_MARK, 0.5e16, 0);
        _cardOf(Layout.LOSS, 0, -0.8e16, -0.8e16);
        assertEq(vault.drawdown(), 0.8e16, "the newest card moved the series");
    }

    function test_gas_aFiredVaultAddsNothingToSwaps() public {
        _fireNow();
        _next(1);
        uint256 s = vm.snapshotState();
        _sw(hkey, true, -1e15);
        uint256 before = vm.lastCallGas().gasTotalUsed;
        vm.revertToStateAndDelete(s);
        vault.fire();
        _next(1);
        _sw(hkey, true, -1e15);
        uint256 afterFire = vm.lastCallGas().gasTotalUsed;
        console2.log("a swap with the vault between races, then parked", before, afterFire);
        assertLe(afterFire, before, "a parked vault adds nothing to a swap");
        try hook.sync(address(vault)) {} catch {}
        assertEq(_vaultRace().flags & F_OPEN, 0, "sync(vault) opens nothing");
        assertEq(lens.header(hid).racing, 0);
        vm.expectRevert(RefereeHook.NotDue.selector);
        hook.settle(address(vault));
    }

    /// The vault's rule against a reference copy over random sequences of cards: losses, counted gains, blocked wins,
    /// no calls and lapses, until it fires.
    function testFuzz_drawdown_matchesTheReferenceRule(uint256 seed) public {
        uint256 ref;
        for (uint256 i; i < 12 && ref < 3e16; i++) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            uint256 kind = r % 5;
            int256 size = int256(1 + (r >> 8) % 3e16);
            int256 extra = int256((r >> 72) % 1e16);
            if (kind == 0) {
                _cardOf(Layout.LOSS, 0, -size, -size - extra);
                ref += uint256(size) < 1e16 ? uint256(size) : 1e16;
            } else if (kind == 1) {
                _cardOf(Layout.WIN, 0, size + extra, size);
                ref = ref > uint256(size) ? ref - uint256(size) : 0;
            } else if (kind == 2) {
                _cardOf(Layout.WIN, Layout.F_UNSEASONED, size, 0);
            } else if (kind == 3) {
                _cardOf(Layout.NO_CALL, 0, extra, -size);
            } else {
                _cardOf(Layout.LOSS, Layout.F_LAPSE, -size, -size - extra);
            }
            assertEq(vault.drawdown(), ref, "the reference rule");
        }
        assertEq(vault.fired(), ref >= 3e16, "fired exactly when the reference reaches 3%");
    }

    function testFuzz_withdraw_neverRevertsOnTheFloor(uint256 seed) public {
        uint256 losses = seed % 5;
        for (uint256 i; i < losses; i++) {
            _lose(-int256(0.5e16 + (seed >> (8 * (i + 1))) % 1e16));
        }
        if ((seed >> 64) % 2 == 0 && vault.fired()) vault.fire();
        address who = (seed >> 72) % 2 == 0 ? ALICE : CURATOR;
        uint256 sh = 1 + (seed >> 80) % vault.balanceOf(who);
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        (uint256 o0, uint256 o1) = _withdraw(who, sh);
        assertEq(o0, e0, "an exit pays its slice, fired, parked or not");
        assertEq(o1, e1);
    }
}
