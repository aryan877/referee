// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {FlashFlowsBase} from "../vault/FlashFlowsAndWeights.t.sol";

abstract contract RaceWorldBase is FlashFlowsBase {
    using StateLibrary for IPoolManager;

    function _openRace(int24 lo, int24 hi) internal {
        uint256 c = _commitAt(lo, hi, 10);
        _rollTo(c + 10);
        _exec(EXEC);
    }

    function _lossRace() internal returns (RefereeLens.Race memory r) {
        _openRace(-120, 120);
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(-1500));
        r = _vaultRace();
    }

    function _feeValue(int24 tick) internal view returns (uint256) {
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        return RangeMath.valueInToken1(f0 - x0, f1 - x1, _sq(tick));
    }

    function _consValue(int24 tick) internal view returns (uint256) {
        (uint256 c0, uint256 c1) = lens.twinCons(hid, 0);
        return RangeMath.valueInToken1(c0, c1, _sq(tick));
    }

    function _abs(int256 x) internal pure returns (uint256) {
        return x < 0 ? uint256(-x) : uint256(x);
    }
}

contract FlashFlowsInvarianceTest is RaceWorldBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _h1(uint256 lambda) internal returns (int256) {
        RefereeLens.Race memory r = _lossRace();
        if (lambda != 0) {
            _at(r.end - 3600);
            uint256 sh = lambda * vault.totalSupply();
            _deposit(ALICE, sh);
            _withdraw(ALICE, sh);
        }
        _at(r.end + 1);
        _sw(hkey, true, -1);
        hook.settle(address(vault));
        return _cumV();
    }

    function test_aFlashThenASwapPastH_changesNothing() public {
        uint256 s = vm.snapshotState();
        int256 a = _h1(0);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        int256 b = _h1(100);
        vm.revertToStateAndDelete(s);
        int256 c = _h1(1000);
        assertLt(a, 0);
        assertEq(b, a, "a flash is not in the race");
        assertEq(c, a);
    }

    function _soleHolder(bool flash, bool swapsAfter) internal returns (RefereeLens.Card memory k, int256 cum) {
        _openRace(-120, 120);
        _next(1 hours);
        _swTo(hkey, hid, _sq(-1500));
        _next(12);
        if (flash) {
            uint256 sh = vault.balanceOf(CURATOR);
            _withdraw(CURATOR, sh);
            _deposit(CURATOR, sh);
        }
        if (swapsAfter) _noise(6, 1 hours, -1e16);
        k = _settleVault();
        cum = _cumV();
    }

    function test_aSoleHoldersFlashExit_keepsTheLoss() public {
        uint256 s = vm.snapshotState();
        (RefereeLens.Card memory a, int256 ca) = _soleHolder(false, false);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        (RefereeLens.Card memory b, int256 cb) = _soleHolder(true, false);
        assertLt(ca, 0);
        assertEq(cb, ca, "a zero-second exit changes nothing");
        assertEq(b.flags, a.flags);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        (, int256 ca2) = _soleHolder(false, true);
        vm.revertToStateAndDelete(s);
        (RefereeLens.Card memory b2, int256 cb2) = _soleHolder(true, true);
        assertApproxEqRel(cb2, ca2, 1e12, "and the rest of the race keeps counting");
        assertEq(b2.flags & F_BLIND, 0);
    }

    function _lateCapital(uint256 mult) internal returns (int256) {
        RefereeLens.Race memory r = _lossRace();
        if (mult != 0) {
            _at(r.end - 3600);
            _deposit(ALICE, mult * vault.totalSupply());
        }
        _settleVault();
        return _cumV();
    }

    function test_lateCapital_cannotMultiplyALoss() public {
        uint256 s = vm.snapshotState();
        int256 a = _lateCapital(0);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        int256 b = _lateCapital(100);
        vm.revertToStateAndDelete(s);
        int256 c = _lateCapital(1000);
        assertLt(a, 0);
        assertEq(b, a, "a loss per unit is that loss per unit, whoever arrived later");
        assertEq(c, a);
    }

    function _repeatedFlash(bool flash) internal returns (int256) {
        _lossRace();
        for (uint256 i; i < 10; i++) {
            _next(1 hours);
            if (flash) {
                uint256 sh = vault.balanceOf(CURATOR) * 90 / 100;
                _withdraw(CURATOR, sh);
                _deposit(CURATOR, sh);
            }
            _sw(hkey, true, -1);
        }
        _settleVault();
        return _cumV();
    }

    function test_repeatedFlashExits_eraseNoWeight() public {
        uint256 s = vm.snapshotState();
        int256 a = _repeatedFlash(false);
        vm.revertToStateAndDelete(s);
        int256 b = _repeatedFlash(true);
        assertLt(a, 0);
        assertEq(b, a, "there is no weight to erase");
    }

    function test_aFlashAtTheOpen_isRefused_fromTheCommitToTheMove() public {
        _raceTheLaunch();
        uint256 c = _commitAt(-300, 300, 10);
        uint256 sh = 100 * vault.totalSupply();
        _rollTo(c + 10);
        vm.prank(ALICE);
        vm.expectRevert(bytes4(keccak256("CommitPending()")));
        vault.deposit(sh, type(uint256).max, type(uint256).max);
        _exec(EXEC);
        _deposit(ALICE, sh);
        _withdraw(ALICE, sh);
    }

    function _lapseFlash(uint256 mult) internal returns (RefereeLens.Card memory k, int256 cum) {
        uint256 c = _commitAt(-1200, 1200, 10);
        _rollTo(c + 231);
        uint256 sh = mult * vault.totalSupply();
        if (mult != 0) _deposit(ALICE, sh);
        vault.lapse();
        if (mult != 0) _withdraw(ALICE, sh);
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(550));
        k = _settleVault();
        cum = _cumV();
    }

    function test_aFlashAtALapse_isNotInItsSnapshot() public {
        uint256 s = vm.snapshotState();
        (RefereeLens.Card memory a, int256 ca) = _lapseFlash(0);
        vm.revertToStateAndDelete(s);
        (RefereeLens.Card memory b, int256 cb) = _lapseFlash(100);
        assertEq(a.flags & F_LAPSE, F_LAPSE);
        assertLt(ca, 0);
        assertEq(b.flags, a.flags);
        assertEq(cb, ca, "the lapse opens on the hook's stored snapshot");
    }

    function _shares(uint256 total, uint256 seed) internal pure returns (uint256) {
        return 1 + FullMath.mulDiv(total - 1, (seed % 1000) + 1, 1000);
    }

    function _inMarkWindow() internal view returns (bool) {
        RefereeLens.Race memory r = _vaultRace();
        return r.flags & F_OPEN != 0 && _now() >= r.markStart && _now() < r.end;
    }

    function _flowStep(uint256 seed) internal {
        uint256 kind = seed % 4;
        if (kind == 0) {
            if (!_inMarkWindow()) _deposit(ALICE, (1 + (seed >> 8) % 500) * 1e18);
        } else if (kind == 1) {
            uint256 sh = vault.balanceOf(CURATOR);
            if (sh > 1) _withdraw(CURATOR, _shares(sh, seed >> 8));
        } else if (kind == 2) {
            uint256 sh = vault.balanceOf(ALICE);
            if (sh > 1) _withdraw(ALICE, _shares(sh, seed >> 8));
        } else if (!_inMarkWindow()) {
            uint256 sh = (1 + (seed >> 8) % 1000) * vault.totalSupply();
            _deposit(BOB, sh);
            _withdraw(BOB, sh);
        }
    }

    function _flows(uint256 seed, uint256 n) internal {
        for (uint256 i; i < n; i++) {
            _flowStep(uint256(keccak256(abi.encode(seed, i))));
        }
    }

    function _flowless(bool lost, uint256 seed) internal returns (RefereeLens.Card memory k, int256 cum) {
        _openRace(-300, 300);
        _noise(6, 1 hours, -5e16);
        if (lost) _swTo(hkey, hid, _sq(-1500));
        RefereeLens.Race memory r = _vaultRace();
        if (seed != 0) {
            _at(r.start + 20 hours);
            _flows(seed, 3);
            _at(r.markStart + 60);
            _flows(seed >> 8, 3);
            _at(r.end - 1);
            _flows(seed >> 16, 3);
        }
        k = _settleVault();
        cum = _cumV();
    }

    function testFuzz_flowInvariance_noSwapsBetween(uint256 seed, bool lost) public {
        seed = bound(seed, 1, type(uint256).max);
        uint256 s = vm.snapshotState();
        (RefereeLens.Card memory a, int256 ca) = _flowless(lost, 0);
        vm.revertToStateAndDelete(s);
        (RefereeLens.Card memory b, int256 cb) = _flowless(lost, seed);
        assertEq(cb, ca, "delta");
        assertEq(b.flags, a.flags, "flags");
        assertEq(b.verdict, a.verdict, "verdict");
        assertEq(b.trade, a.trade, "trade");
        assertEq(b.cons, a.cons, "cons");
    }

    function _deadShares() internal {
        uint256 sh = vault.balanceOf(CURATOR);
        _withdraw(CURATOR, sh);
    }

    function _toDead(bool returns_) internal returns (RefereeLens.Card memory k, int256 cum) {
        RefereeLens.Race memory r = _lossRace();
        _at(r.end - 3600);
        uint256 sh = vault.balanceOf(CURATOR);
        _withdraw(CURATOR, sh);
        assertEq(vault.totalSupply(), 1e6, "the dead shares");
        if (returns_) _deposit(CURATOR, sh);
        k = _settleVault();
        cum = _cumV();
    }

    function test_flowInvariance_downToTheDeadShares() public {
        uint256 s = vm.snapshotState();
        int256 a = _lateCapital(0);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        (RefereeLens.Card memory b, int256 cb) = _toDead(false);
        vm.revertToStateAndDelete(s);
        (RefereeLens.Card memory c, int256 cc) = _toDead(true);
        assertEq(cb, a, "out and gone");
        assertEq(cc, a, "out and back");
        assertEq(b.flags & F_BLIND, 0);
        assertEq(c.flags & F_BLIND, 0);
    }

    function test_flowInvariance_betweenHAndSettle() public {
        RefereeLens.Race memory r = _lossRace();
        _at(r.end + 1);
        _sw(hkey, true, -1);
        int256 before = _cumV();
        uint256 sh = 100 * vault.totalSupply();
        _deposit(ALICE, sh);
        assertLt(_cumV(), before, "the deposit settles the due race first");
        int256 settled = _cumV();
        _withdraw(ALICE, sh);
        assertEq(_cumV(), settled, "and nothing after it reads the flow");
    }

    function test_noHookWrites_onADepositOrAWithdrawal() public {
        _openRace(-300, 300);
        _noise(3, 1 hours, -1e16);
        vm.record();
        _deposit(ALICE, 7e18);
        (, bytes32[] memory w) = vm.accesses(address(hook));
        assertEq(w.length, 0, "a mid-race deposit writes nothing in the hook");
        vm.record();
        _withdraw(ALICE, 3e18);
        (, w) = vm.accesses(address(hook));
        assertEq(w.length, 0, "a mid-race withdrawal writes nothing");
        _settleVault();
        vm.record();
        _deposit(ALICE, 1e18);
        _withdraw(ALICE, 1e18);
        (, w) = vm.accesses(address(hook));
        assertEq(w.length, 0, "nor with no race");
    }

    function _swapsBetween(uint256 seed) internal returns (RefereeLens.Card memory k, int256 cum, uint256 most) {
        _openRace(-300, 300);
        RefereeLens.Race memory r = _vaultRace();
        for (uint256 i; i < 6; i++) {
            _next(2 hours);
            if (seed != 0) _flowStep(uint256(keccak256(abi.encode(seed, i))));
            _sw(hkey, i % 2 == 0, -5e16);
        }
        _swTo(hkey, hid, _sq(-400));
        _at(r.end - 1);
        _sw(hkey, true, -1e9);
        most = _feeValue(-400) + _consValue(-400);
        k = _settleVault();
        cum = _cumV();
    }

    function testFuzz_flowInvariance_withSwapsBetween_movesOnlyTheFeeLanes(uint256 seed) public {
        seed = bound(seed, 1, type(uint256).max);
        uint256 s = vm.snapshotState();
        (RefereeLens.Card memory a, int256 ca, uint256 ma) = _swapsBetween(0);
        vm.revertToStateAndDelete(s);
        (RefereeLens.Card memory b, int256 cb, uint256 mb) = _swapsBetween(seed);
        assertEq(b.flags & F_BLIND, a.flags & F_BLIND, "a flow never blinds");
        assertEq(b.flags & Layout.F_HELD, 0, "and is never held");
        uint256 d = FullMath.mulDiv(ma + mb, 1e18, a.realValue) + 1e6;
        assertLe(_abs(cb - ca), d, "the result moves by at most the fee credits of the two worlds");
    }
}
