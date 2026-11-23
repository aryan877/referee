// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract PayTest is VaultBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 constant WEEK = 1 weeks;

    uint256 seedShares;

    function setUp() public {
        _bootVault(-600, 600, 2e18);
        seedShares = vault.balanceOf(CURATOR);
    }

    function _vested() internal view returns (uint256) {
        return vault.balanceOf(CURATOR) - seedShares;
    }

    function _setCum(ScoredVault v, int256 cum) internal {
        vm.store(
            address(hook), bytes32(Layout.series(address(v))), bytes32(Layout.ALLOC | uint256(uint120(int120(cum))))
        );
    }

    function _tr() internal view returns (uint256 sh, uint256 val, uint256 last, uint256 week) {
        return vault.tranche((_now() / WEEK) % 14);
    }

    function _escrow() internal view returns (uint256) {
        return vault.balanceOf(address(vault));
    }

    function _winRace() internal returns (RefereeLens.Card memory c) {
        _next(HZN + 1);
        _raceTheLaunch();
        _move(-120, 120);
        _noise(24, 1 hours, -5e16);
        c = _settleVault();
    }

    struct Life {
        RefereeLens.Card w;
        uint256 sh;
        uint256 vested;
        uint256 wk;
        int256 gain;
    }

    function test_lifecycle_win_pay_vest_lossClawback() public {
        _deposit(ALICE, 1e18);
        Life memory x = _lifeWin();
        _lifeExitMidRace();
        _lifeLoss(x);
        _deposit(BOB, 1e18);
        _withdraw(ALICE, vault.balanceOf(ALICE));
        uint256 own_ = vault.balanceOf(CURATOR);
        vm.prank(CURATOR);
        vault.withdraw(own_, 0, 0);
        assertEq(vault.commitment().state, 0);
    }

    function _lifeWin() internal returns (Life memory x) {
        x.w = _winRace();
        assertEq(x.w.verdict, Layout.WIN);
        assertEq(x.w.flags & Layout.GAIN_BLOCK, 0, "a clean win");
        assertGt(x.w.cons, 0);
        (int256 cum, int256 mk) = lens.series(address(vault));
        assertGt(cum, 0);
        assertLe(cum, x.w.cons);
        x.gain = cum;
        assertEq(mk, x.gain);
        (int256 pm, int256 pl) = vault.payState();
        assertEq(pm, x.gain);
        assertEq(pl, x.gain);
        uint256 val;
        uint256 last;
        (x.sh, val, last, x.wk) = _tr();
        assertEq(val, uint256(x.gain) * 2 / 10, "pay is 20% of the rise of the mark");
        assertGt(x.sh, 0);
        assertEq(_escrow(), x.sh, "minted into escrow, not to the curator");
        assertEq(_vested(), 0);
        console2.log("race gain (1e18 fraction), pay fraction, pay shares", uint256(x.gain), val, x.sh);
        _at(last + 13 * WEEK / 4);
        vault.releasePay();
        x.vested = _vested();
        assertApproxEqAbs(x.vested, x.sh / 4, 1, "a quarter vested");
    }

    function _lifeExitMidRace() internal {
        _move(-60, 60);
        _next(60);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(700));
        _noise(12, 1 hours, -2e16);
        uint256 half = vault.balanceOf(ALICE) / 2;
        (uint256 e0, uint256 e1) = _expectedExit(half);
        (uint256 o0, uint256 o1) = _withdraw(ALICE, half);
        assertEq(o0, e0, "exit mid-race is exact");
        assertEq(o1, e1);
        assertEq(_vaultRace().flags & F_OPEN, F_OPEN, "the race goes on");
        _noise(12, 1 hours, -2e16);
    }

    function _clawLogs(Vm.Log[] memory logs)
        internal
        view
        returns (uint256 clawed, uint256 burned, uint256 vestedNow)
    {
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != address(vault)) continue;
            if (logs[i].topics[0] == ScoredVault.PayClawedBack.selector) {
                (clawed, burned) = abi.decode(logs[i].data, (uint256, uint256));
            } else if (logs[i].topics[0] == ScoredVault.PayVested.selector) {
                vestedNow += abi.decode(logs[i].data, (uint256));
            }
        }
    }

    function _lifeLoss(Life memory x) internal {
        (, uint256 valBefore,,) = vault.tranche(x.wk % 14);
        vm.recordLogs();
        RefereeLens.Card memory l = _settleVault();
        (uint256 clawed, uint256 burned, uint256 vestedNow) = _clawLogs(vm.getRecordedLogs());
        assertEq(l.verdict, Layout.LOSS);
        assertLt(l.cons, 0);
        (int256 cum,) = lens.series(address(vault));
        assertEq(cum, x.gain + l.cons, "every loss counts");
        assertGt(clawed, 0, "unvested pay is clawed back");
        assertLe(clawed, uint256(-l.cons) * 2 / 10, "by at most 20% of the loss");
        assertLe(clawed, valBefore);
        assertEq(_vested(), x.vested + vestedNow, "vested pay is never taken back");
        assertEq(_escrow(), x.sh - x.vested - vestedNow - burned);
        (int256 pm,) = vault.payState();
        assertEq(pm, x.gain - int256(clawed * 5), "the pay mark falls by what was taken back");
    }

    function test_unseasonedWin_paysNothing() public {
        _next(1 hours);
        _move(-120, 120);
        assertEq(_vaultRace().flags & F_UNSEASONED, F_UNSEASONED);
        _noise(24, 1 hours, -5e16);
        RefereeLens.Card memory c = _settleVault();
        assertEq(c.verdict, Layout.WIN);
        (int256 cum,) = lens.series(address(vault));
        assertEq(cum, 0);
        assertEq(_escrow(), 0);
    }

    function test_pay_twentyPercentOfMarkRise_asAFractionOfTheVault() public {
        uint256 s0 = vault.totalSupply();
        _setCum(vault, 1e14);
        vault.accrue();
        (uint256 sh, uint256 val,,) = _tr();
        assertEq(val, 2e13);
        assertEq(vault.totalSupply(), s0 + sh);
        assertApproxEqRel(
            FullMath.mulDiv(1e18, sh, s0 + sh), 2e13, 1e12, "the new shares are that fraction of the vault"
        );
        vault.accrue();
        assertEq(_escrow(), sh, "no change, no pay");
        _setCum(vault, 1.5e14);
        vault.accrue();
        (, val,,) = _tr();
        assertEq(val, 3e13, "pay follows the mark");
    }

    function test_pay_vestsLinearlyOver13Weeks() public {
        _setCum(vault, 1e14);
        vault.accrue();
        (uint256 sh,, uint256 last, uint256 wk) = _tr();
        assertEq(last, (wk + 1) * WEEK, "vesting starts at the next week boundary");
        vault.releasePay();
        assertEq(_vested(), 0);
        _at(last + 13 * WEEK / 2);
        vault.releasePay();
        assertApproxEqAbs(_vested(), sh / 2, 1);
        _at(last + 13 * WEEK);
        vault.releasePay();
        assertEq(_vested(), sh);
        assertEq(_escrow(), 0);
        vm.prank(CURATOR);
        (uint256 o0, uint256 o1) = vault.withdraw(sh, 0, 0);
        assertGt(o0 + o1, 0, "the curator exits its pay like any holder");
    }

    function test_pay_clawsBackUnvestedOnly_andNetsToTwentyPercent() public {
        _setCum(vault, 1e15);
        vault.accrue();
        (uint256 sh,, uint256 last,) = _tr();
        _at(last + 13 * WEEK / 2);
        _setCum(vault, 0);
        vault.accrue();
        uint256 vested = _vested();
        assertApproxEqAbs(vested, sh / 2, 1, "half had vested and is kept");
        (int256 pm, int256 pl) = vault.payState();
        assertApproxEqAbs(pm, 5e14, 10, "mark lowered by five times the clawed value");
        assertEq(pl, 0);
        assertLe(_escrow(), sh / 1000, "the second order of a fraction at most");
        _setCum(vault, 1e15);
        vault.accrue();
        (, uint256 val,,) = _tr();
        assertApproxEqAbs(val, 1e14, 2, "recovering the loss re-earns only what was taken back");
    }

    function test_pay_lossAfterFullVest_mustRecoverBeforeNewPay() public {
        _setCum(vault, 1e15);
        vault.accrue();
        (uint256 sh,, uint256 last,) = _tr();
        _at(last + 13 * WEEK);
        _setCum(vault, -1e15);
        vault.accrue();
        assertEq(_vested(), sh, "vested pay is never taken back");
        (int256 pm,) = vault.payState();
        assertEq(pm, 1e15, "the never-reset mark stands");
        _setCum(vault, 9e14);
        vault.accrue();
        assertEq(_escrow(), 0, "no pay below the mark");
        _setCum(vault, 1.25e15);
        vault.accrue();
        (, uint256 val,,) = _tr();
        assertEq(val, 5e13, "pay only above the mark");
    }

    function testFuzz_pay_netNeverAboveTwentyPercentOfPeak(int64[6] memory steps) public {
        int256 cum;
        int256 peak;
        vm.recordLogs();
        for (uint256 i; i < steps.length; i++) {
            cum += int256(steps[i]) % 1e15;
            if (cum > peak) peak = cum;
            _setCum(vault, cum);
            _next(3 days);
            vault.accrue();
            (int256 pm, int256 pl) = vault.payState();
            assertEq(pl, cum);
            assertGe(pm, cum, "the pay mark is never below the series");
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();
        int256 net;
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter != address(vault)) continue;
            if (logs[i].topics[0] == ScoredVault.PayAccrued.selector) {
                (uint256 v,) = abi.decode(logs[i].data, (uint256, uint256));
                net += int256(v);
            } else if (logs[i].topics[0] == ScoredVault.PayClawedBack.selector) {
                (uint256 v,) = abi.decode(logs[i].data, (uint256, uint256));
                net -= int256(v);
            }
        }
        assertGe(net, 0);
        assertLe(net, peak / 5, "net pay at most 20% of the highest netted gain");
    }

    function test_pay_tranchesBoundedAcrossManyWeeks() public {
        for (uint256 i = 1; i <= 20; i++) {
            _setCum(vault, int256(i) * 1e13);
            vault.accrue();
            _next(WEEK);
        }
        _next(15 * WEEK);
        vault.releasePay();
        assertEq(_escrow(), 0, "everything vests within 14 weeks of its week");
        assertGt(_vested(), 0);
    }

    function createAs(address cur, PoolKey memory k) external {
        _create(cur, k, -600, 600, 2e18);
    }

    function test_aPriceMovedBeforeAccrue_changesNoShareCount() public {
        _next(HZN + 1);
        _raceTheLaunch();
        _move(-120, 120);
        _noise(24, 1 hours, -5e16);
        _at(_vaultRace().end + 1);
        hook.settle(address(vault));
        RefereeLens.Card memory c = lens.card(address(vault), lens.cards(address(vault)) - 1);
        assertGt(c.cons, 0);
        assertEq(c.flags & Layout.GAIN_BLOCK, 0);
        uint256 snap = vm.snapshotState();
        _next(12);
        vault.accrue();
        (uint256 a,,,) = _tr();
        vm.revertToStateAndDelete(snap);
        _next(12);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(c.markTick + 900));
        _next(12);
        vault.accrue();
        (uint256 b,,,) = _tr();
        assertGt(a, 0);
        assertEq(b, a, "pay needs no price");
    }

    function test_clawbackBurnsSharesRoundedAgainstTheCurator() public {
        _next(15 minutes);
        _deposit(ALICE, 3);
        vm.prank(CURATOR);
        vault.commit(-600, 600);
        _setCum(vault, 1e14);
        vault.accrue();
        (uint256 rem, uint256 tv,,) = vault.tranche(block.timestamp / 1 weeks % 14);
        uint256 c = 7;
        uint256 s0 = vault.totalSupply();
        assertTrue((c * rem) % tv != 0, "the burn does not divide evenly");
        _setCum(vault, 1e14 - int256(5 * c));
        vault.accrue();
        assertEq(s0 - vault.totalSupply(), FullMath.mulDivRoundingUp(rem, c, tv), "rounded up");
    }

    uint256 b0;
    uint256 b1;

    function _wealth(uint256 sh) internal view returns (int256) {
        (uint160 sp,,,) = manager.getSlot0(hid);
        (uint256 t0, uint256 t1) = _bal(CURATOR);
        int256 d0 = int256(t0) - int256(b0);
        int256 d1 = int256(t1) - int256(b1);
        int256 v0 = d0 >= 0 ? int256(_value1(uint256(d0), 0, sp)) : -int256(_value1(uint256(-d0), 0, sp));
        return v0 + d1 + int256(FullMath.mulDiv(_vaultValue(), sh, vault.totalSupply()));
    }

    function _curatorShares() internal view returns (uint256) {
        return vault.balanceOf(CURATOR) + vault.balanceOf(address(vault));
    }

    function test_washThroughADominantVault_leavesTheCuratorPoorer() public {
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _lpd(hkey, -2400, 2400, -60e18, bytes32(uint256(14)));
        _deposit(CURATOR, 270e18);
        _deposit(ALICE, 30e18);
        _next(HZN + 1);
        _move(-600, 1200);
        _next(60);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(1000));
        vm.startPrank(CURATOR);
        MockERC20(Currency.unwrap(currency0)).approve(address(swapRouter), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(swapRouter), type(uint256).max);
        vm.stopPrank();
        (b0, b1) = _bal(CURATOR);
        uint256 snap = vm.snapshotState();
        _settleVault();
        int256 a = _wealth(_curatorShares());
        vm.revertToStateAndDelete(snap);
        for (uint256 i; i < 100; i++) {
            _next(60);
            vm.prank(CURATOR);
            swap(hkey, true, -3e18, "");
            vm.prank(CURATOR);
            swap(hkey, false, 3e18, "");
        }
        _settleVault();
        int256 b = _wealth(_curatorShares());
        assertEq(_escrow(), 0, "a wash through a dominant vault outside its twin buys no pay");
        assertLt(b, a, "and leaves the curator poorer");
    }
}
