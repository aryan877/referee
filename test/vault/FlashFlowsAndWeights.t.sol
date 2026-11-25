// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {MarkWindowFlowsBase} from "./MarkWindowFlows.t.sol";

abstract contract FlashFlowsBase is MarkWindowFlowsBase {
    using StateLibrary for IPoolManager;

    function _cumV() internal view returns (int256 cum) {
        (cum,) = lens.series(address(vault));
    }

    function _vEdge(int24 tick) internal view returns (int256) {
        uint256 rb = Layout.raceSlot(_baseSlot(), 0);
        uint256 fl = _flags(0);
        uint256 x = fl & F_LEFT_OUT != 0 ? _sl(rb + Layout.RACE_EXCLUDED_WORD) : 0;
        int256[2] memory e;
        for (uint256 j; j < 2; j++) {
            uint256 w = _sl(rb + Layout.RACE_CREDIT_WORD + j);
            e[j] = int256(w >> 128) - int256(uint256(uint120(x >> (120 * j)))) - int256(uint256(uint128(w) - 1));
        }
        uint160 p = _sq(tick);
        return int256(RangeMath.valueInToken1(e[0] > 0 ? uint256(e[0]) : 0, e[1] > 0 ? uint256(e[1]) : 0, p))
            - int256(RangeMath.valueInToken1(e[0] < 0 ? uint256(-e[0]) : 0, e[1] < 0 ? uint256(-e[1]) : 0, p));
    }

    function _winRace() internal {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(12, 1 hours, -5e15);
    }
}

contract FlashFlowsTest is FlashFlowsBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _markFlash(uint256 kind) internal returns (RefereeLens.Card memory k, int256 cum) {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(-1500));
        _at(_vaultRace().markStart + 60);
        if (kind == 1) {
            uint256 sh = 200 * vault.totalSupply();
            vm.prank(ALICE);
            vm.expectRevert(ScoredVault.MarkWindow.selector);
            vault.deposit(sh, type(uint256).max, type(uint256).max);
            _sw(hkey, true, -1);
        } else if (kind == 2) {
            _lp(hkey, -2400, 2400, 100_000e18, bytes32(uint256(77)));
            _sw(hkey, true, -1);
            _lpd(hkey, -2400, 2400, -100_000e18, bytes32(uint256(77)));
        } else if (kind == 3) {
            _lpd(hkey, minU, maxU, -20e18 + 1e14, S_FULL);
            _lpd(hkey, -2400, 2400, -60e18 + 1e14, bytes32(uint256(14)));
            _sw(hkey, true, -1);
            _lp(hkey, minU, maxU, 20e18 - 1e14, S_FULL);
            _lp(hkey, -2400, 2400, 60e18 - 1e14, bytes32(uint256(14)));
        }
        k = _settleVault();
        cum = _cumV();
    }

    function _flashWorlds(uint256 kind) internal {
        uint256 snap = vm.snapshotState();
        (RefereeLens.Card memory a, int256 ca) = _markFlash(0);
        vm.revertToStateAndDelete(snap);
        (RefereeLens.Card memory b, int256 cb) = _markFlash(kind);
        assertLt(ca, 0, "a losing race");
        assertEq(b.flags & F_VOID, 0, "nothing voids on depth");
        assertEq(b.verdict, a.verdict);
        assertApproxEqRel(cb, ca, 1e13, "a flash in the mark window changes nothing");
    }

    function _heldPush(int24 dir) internal returns (RefereeLens.Card memory k, int256 cum, int256 edge, int256 cost) {
        _raceTheLaunch();
        _winRace();
        (uint160 sm, int24 tm) = _spot();
        if (dir != 0) {
            _at(_vaultRace().markStart + 1);
            BalanceDelta d = _swTo(hkey, hid, _sq(tm + dir));
            cost = -_worth(d.amount0(), d.amount1(), sm);
        }
        k = _settleVault();
        cum = _cumV();
        edge = int256(FullMath.mulDiv(uint256(_vEdge(k.markTick)), 1e18, k.realValue));
        cost = int256(FullMath.mulDiv(uint256(cost), 1e18, k.realValue));
    }

    function test_aHeldPush_raisesAGainOnlyByTheFeesItPaysAndThePriceOfTheFees() public {
        uint256 snap = vm.snapshotState();
        (RefereeLens.Card memory a, int256 ca, int256 ea,) = _heldPush(0);
        assertEq(a.verdict, Layout.WIN);
        assertEq(a.flags & Layout.GAIN_BLOCKING_FLAGS, 0);
        assertGt(ca, 0);
        assertLe(ca, ea);
        for (int24 dir = -150; dir <= 150; dir += 300) {
            vm.revertToStateAndDelete(snap);
            snap = vm.snapshotState();
            (, int256 cb, int256 eb, int256 cost) = _heldPush(dir);
            assertLe(cb, eb, "a pushed mark counts at most to the cap");
            assertGt(cost, 0);
            assertLt((cb - ca) / 5, cost, "what the push buys in pay is less than what it costs");
        }
        vm.revertToStateAndDelete(snap);
    }

    function _attempt() internal {
        vm.prank(CURATOR);
        try vault.execute() {} catch {}
    }

    function _pushedWindow(int24 lo, int24 hi) internal returns (uint256 c) {
        c = _commitAt(lo, hi, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        (, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 130));
        for (uint256 b = c + 10; b <= c + 40; b++) {
            _rollTo(b);
            _attempt();
            assertEq(_state(), 1, "every attempt is refused");
        }
        _rollTo(c + 231);
        vault.lapse();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE);
    }

    function test_aHeldPushThenALapse_keepsItsLoss() public {
        _pushedWindow(-120, 120);
        assertEq(_vaultRace().flags & F_VOID, 0, "a lapse is always scored");
        _noise(12, 1 hours, -5e15);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_VOID, 0);
        assertLt(k.cons, 0, "the committed range would have beaten staying");
        assertEq(_cumV(), k.cons, "and the loss of not moving counts");
    }

    function test_aForcedLapse_costsNothingWhenStayingBeatsTheCommit() public {
        (, int24 t0) = _spot();
        _pushedWindow(-1200, 1200);
        _swTo(hkey, hid, _sq(t0));
        _noise(12, 1 hours, -5e15);
        RefereeLens.Card memory k = _settleVault();
        assertGe(k.cons, 0, "a wider commit earns less than the range the vault stayed in");
        assertEq(_cumV(), 0, "a griefer's forced lapse can only cost what the committed range beat staying by");
    }

    function test_theCuratorCanRestoreAndMove() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        (uint160 s0, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 130));
        _attempt();
        assertEq(_state(), 1);
        _rollTo(c + 11);
        _swTo(hkey, hid, s0);
        _rollTo(c + 12);
        vm.prank(CURATOR);
        vault.execute();
        assertEq(_state(), 0, "a griefer's push costs the curator one restoring swap");
        assertEq(_vaultRace().flags & (F_OPEN | F_LAPSE), F_OPEN);
    }

    function test_aFlashDepositInTheMarkWindow_changesNothing() public {
        _flashWorlds(1);
    }

    function test_aFlashAddInTheMarkWindow_changesNothing() public {
        _flashWorlds(2);
    }

    function test_aFlashRemovalInTheMarkWindow_changesNothing() public {
        _flashWorlds(3);
    }
}

contract RaceWeightTest is FlashFlowsBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _openWorld(bool flash) internal returns (RefereeLens.Card memory k, uint256 escrow, int256 cum) {
        _raceTheLaunch();
        uint256 c = _commitAt(-300, 300, 10);
        _rollTo(c + 10);
        vm.prank(CURATOR);
        vault.execute();
        uint256 sh = 100 * vault.totalSupply();
        if (flash) _deposit(ALICE, sh);
        if (flash) _withdraw(ALICE, sh);
        _noise(23, 1 hours, -5e16);
        k = _settleVault();
        escrow = vault.balanceOf(address(vault));
        cum = _cumV();
    }

    function test_aFlashDepositRightAfterTheMove_movesNoResultAndNoPay() public {
        uint256 snap = vm.snapshotState();
        (RefereeLens.Card memory a, uint256 ea, int256 ca) = _openWorld(false);
        vm.revertToStateAndDelete(snap);
        (RefereeLens.Card memory b, uint256 eb, int256 cb) = _openWorld(true);
        assertEq(a.verdict, Layout.WIN);
        assertGt(ca, 0);
        assertEq(b.cons, a.cons, "a deposit in the vault for zero seconds after the move weighs nothing");
        assertEq(cb, ca, "nor does the series move");
        assertEq(eb, ea, "nor the pay");
    }

    function _lapseWorld(uint256 mult) internal returns (RefereeLens.Card memory k, int256 cum) {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 231);
        uint256 sh = mult * vault.totalSupply();
        if (mult != 0) _deposit(ALICE, sh);
        vault.lapse();
        if (mult != 0) _withdraw(ALICE, sh);
        _noise(23, 1 hours, -5e15);
        k = _settleVault();
        cum = _cumV();
    }

    function test_aFlashDepositAtALapse_doesNotMultiplyItsLoss() public {
        uint256 snap = vm.snapshotState();
        (, int256 a) = _lapseWorld(0);
        vm.revertToStateAndDelete(snap);
        (, int256 b) = _lapseWorld(100);
        assertLt(a, 0, "the lapse loses to the committed range");
        assertApproxEqRel(b, a, 1e16, "a griefer's flash deposit changes nothing");
    }

    function _whaleWorld(bool leaves)
        internal
        returns (uint256 bobValue, uint256 pay_, int256 cum, RefereeLens.Card memory k)
    {
        _raceTheLaunch();
        uint256 s0 = vault.totalSupply();
        _deposit(ALICE, 9 * s0);
        _deposit(BOB, s0);
        _lp(hkey, -2400, 2400, 2000e18, bytes32(uint256(78)));
        uint256 c = _commitAt(-300, 300, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(23, 1 hours, -5e17);
        if (leaves) {
            _at(_vaultRace().end - 60);
            _withdraw(ALICE, vault.balanceOf(ALICE));
        }
        k = _settleVault();
        pay_ = vault.balanceOf(address(vault));
        cum = _cumV();
        bobValue = FullMath.mulDiv(_vaultValue(), vault.balanceOf(BOB), vault.totalSupply());
    }

    function test_aWhaleLeavingBeforeH_putsNoPayOnThoseWhoStayed() public {
        uint256 snap = vm.snapshotState();
        (uint256 ba, uint256 pa, int256 ca,) = _whaleWorld(false);
        vm.revertToStateAndDelete(snap);
        (uint256 bb, uint256 pb, int256 cb, RefereeLens.Card memory k) = _whaleWorld(true);
        assertGt(ca, 0);
        assertEq(cb, ca, "per unit the race is the same");
        assertApproxEqRel(bb, ba, 1e9, "each share pays its own fraction: those who stayed pay no one else's");
        assertLt(pb, pa / 5, "and the share that stepped out across H paid nothing");
        assertEq(k.flags & F_BLIND, 0);
    }

    function _lateFlow(uint256 kind) internal returns (RefereeLens.Card memory k, int256 cum) {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(-1500));
        RefereeLens.Race memory r = _vaultRace();
        if (kind == 1) {
            _at(r.markStart - 60);
            _deposit(ALICE, 100 * vault.totalSupply());
        } else if (kind == 2) {
            uint256 sh = 1000 * vault.totalSupply();
            _at(r.start + 8 hours);
            _deposit(ALICE, sh);
            _withdraw(ALICE, sh);
            _at(r.markStart - 12);
            _deposit(ALICE, sh);
            _sw(hkey, true, -1);
        } else if (kind == 3) {
            _at(r.markStart - 61);
            _sw(hkey, true, -1);
            _at(r.markStart - 60);
            uint256 sh = vault.balanceOf(CURATOR) * 99 / 100;
            _withdraw(CURATOR, sh);
            hook.sync(address(vault));
            _deposit(CURATOR, sh);
        } else if (kind == 4) {
            _at(r.end - 61);
            _sw(hkey, true, -1);
            _at(r.end - 60);
            _withdraw(CURATOR, vault.balanceOf(CURATOR) * 6 / 10);
        } else if (kind == 5 || kind == 6) {
            if (kind == 5) {
                _at(r.markStart - 61);
                hook.sync(address(vault));
            }
            _at(r.markStart - 60);
            uint256 sh = vault.balanceOf(CURATOR) * 99 / 100;
            _withdraw(CURATOR, sh);
            hook.sync(address(vault));
            _deposit(CURATOR, sh);
        }
        k = _settleVault();
        cum = _cumV();
    }

    function test_aFlashInAndOut_thenBackAtTheEnd_cannotInflateALoss() public {
        uint256 snap = vm.snapshotState();
        (, int256 a) = _lateFlow(0);
        vm.revertToStateAndDelete(snap);
        (, int256 b) = _lateFlow(2);
        assertLt(a, 0);
        assertLe(uint256(-b), uint256(-a) * 12 / 10, "a holding gone between two touches weighs nothing");
    }

    function test_aFlashExitAndReturn_cannotEraseALoss() public {
        uint256 snap = vm.snapshotState();
        (, int256 a) = _lateFlow(0);
        vm.revertToStateAndDelete(snap);
        (, int256 b) = _lateFlow(3);
        assertLt(a, 0);
        assertApproxEqRel(b, a, 1e16, "a holder stepping out and back for a moment changes nothing");
    }

    function test_anExitAfterASwapSawTheHolding_keepsTheLoss() public {
        uint256 snap = vm.snapshotState();
        (, int256 a) = _lateFlow(0);
        vm.revertToStateAndDelete(snap);
        (, int256 b) = _lateFlow(4);
        assertLt(a, 0);
        assertApproxEqRel(b, a, 2e15, "the holding was seen a second before the exit, so the loss keeps its size");
    }

    function test_aHugeFlashAtALapse_cannotChargeTheFlashsLoss() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 231);
        uint256 sh = (1 << 34) * vault.totalSupply();
        _deposit(ALICE, sh);
        vault.lapse();
        _withdraw(ALICE, sh);
        _next(1 hours);
        _swTo(hkey, hid, _sq(-1500));
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_BLIND, 0, "the flash was 2^34 times the vault and is not in the race");
        assertGe(_cumV(), -1e18, "and its size never reaches the score");
    }

    function test_flowsNeverHoldOrBlockAGain_withTwoRanges() public {
        _lp(hkey, -2400, 2400, 2000e18, bytes32(uint256(78)));
        _raceTheLaunch();
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        vm.prank(CURATOR);
        vault.execute();
        assertGt(vault.position(1).liquidity, 0, "a second range");
        _noise(4, 1 hours, -5e17);
        _deposit(ALICE, 7e18);
        _noise(2, 1 hours, -5e17);
        _withdraw(CURATOR, vault.balanceOf(CURATOR) / 3);
        _noise(2, 1 hours, -5e17);
        _withdraw(ALICE, vault.balanceOf(ALICE) - 1);
        _noise(2, 1 hours, -5e17);
        _deposit(BOB, 1e12);
        _noise(2, 1 hours, -5e17);
        assertEq(_flags(0) & Layout.F_HELD, 0, "an ordinary flow is never a held change");
        assertEq(_flags(0) & F_BLIND, 0);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & Layout.GAIN_BLOCKING_FLAGS, 0, "and it blocks no gain");
    }

    function test_aLateDeposit_cannotLiftAGainAboveTheRealFees() public {
        _raceTheLaunch();
        uint256 c = _commitAt(-300, 300, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(23, 1 hours, -5e16);
        RefereeLens.Race memory r = _vaultRace();
        (uint256 f0, uint256 f1) = _vaultFees(hid, address(vault), 0);
        (uint256 g0, uint256 g1) = _vaultFees(hid, address(vault), 1);
        (f0, f1) = (f0 + g0, f1 + g1);
        _at(r.markStart - 12);
        _deposit(ALICE, 2000 * vault.totalSupply());
        _sw(hkey, true, -1);
        RefereeLens.Card memory k = _settleVault();
        assertGt(_cumV(), 0);
        assertLe(
            uint256(_cumV()),
            FullMath.mulDiv(_value1(f0, f1, _sq(k.markTick)), 1e18, k.realValue) + 1e9,
            "a deposit for a block earns nothing it can count"
        );
    }
}

contract AcceptedLimitsTest is FlashFlowsBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _lossRace(int24 hold) internal returns (RefereeLens.Card memory k, int256 cum, int256 edge, int256 cost) {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(10, 1 hours, -5e16);
        _swTo(hkey, hid, _sq(-400));
        RefereeLens.Race memory r = _vaultRace();
        _at(r.end - 5 hours);
        _sw(hkey, true, -1);
        if (hold != 0) {
            (uint160 sm, int24 tm) = _spot();
            BalanceDelta d = _swTo(hkey, hid, _sq(tm + hold));
            cost = -_worth(d.amount0(), d.amount1(), sm);
        }
        k = _settleVault();
        cum = _cumV();
        edge = int256(FullMath.mulDiv(uint256(_vEdge(k.markTick)), 1e18, k.realValue));
        cost = int256(FullMath.mulDiv(uint256(cost), 1e18, k.realValue));
    }

    function test_assumption_aPushNobodyArbitrages_hidesAPriceLoss_butPayStaysUnderTheFees() public {
        uint256 snap = vm.snapshotState();
        (RefereeLens.Card memory a, int256 ca,,) = _lossRace(0);
        assertLt(a.cons, 0, "the race lost on price");
        assertEq(ca, a.cons);
        vm.revertToStateAndDelete(snap);
        (RefereeLens.Card memory b, int256 cb, int256 eb, int256 cost) = _lossRace(1100);
        assertEq(b.flags & Layout.F_MARK, 0, "held long enough to pass the band");
        assertGt(cb, ca, "a pool nobody arbitrages has no price to defend");
        assertLe(cb, eb > 0 ? eb : int256(0), "and even then a gain is at most the cap");
        assertGt(cost, 0);
    }

    function test_assumption_exitsAreNeverBlocked() public {
        _lp(hkey, -2400, 2400, 1000e18, bytes32(uint256(78)));
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        (, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 400));
        vm.prank(ALICE);
        vm.expectRevert(bytes4(keccak256("CommitPending()")));
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
        _withdraw(CURATOR, 1e17);
        _rollTo(c + 231);
        vault.lapse();
        _deposit(ALICE, 1e18);
        _withdraw(CURATOR, vault.balanceOf(CURATOR));
        hook.sync(address(vault));
        _withdraw(ALICE, vault.balanceOf(ALICE));
        _at(_vaultRace().end + 1);
        _deposit(ALICE, 1e18);
        _withdraw(ALICE, vault.balanceOf(ALICE));
    }

    function test_assumption_aThirdPartysFakeLoss_costsItTheFeesItPaysTheVault() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(10, 1 hours, -5e15);
        RefereeLens.Race memory r = _vaultRace();
        _at(r.end - 4 hours - 60);
        _sw(hkey, true, -1);
        (uint160 sm, int24 tm) = _spot();
        (uint256 f0, uint256 f1) = _vaultFees(hid, address(vault), 0);
        BalanceDelta d = _swTo(hkey, hid, _sq(tm + 400));
        int256 cost = -_worth(d.amount0(), d.amount1(), sm);
        (uint256 g0, uint256 g1) = _vaultFees(hid, address(vault), 0);
        uint256 paid = _value1(g0 - f0, g1 - f1, sm);
        assertGt(paid, 0, "the push pays the vault");
        assertGe(uint256(cost), paid, "at least that much it costs the griefer");
        RefereeLens.Card memory k = _settleVault();
        assertLt(k.cons, 0, "the loss it forced");
    }

    function _sandwich(bool flash) internal returns (int256 cons, int256 share) {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _swTo(hkey, hid, _sq(-400));
        _next(1 hours);
        (uint256 s0, uint256 s1) = lens.twinCons(hid, 0);
        uint256 sh = 100 * vault.totalSupply();
        if (flash) _deposit(ALICE, sh);
        _sw(hkey, true, -1e17);
        (uint256 e0, uint256 e1) = lens.twinCons(hid, 0);
        if (flash) _withdraw(ALICE, sh);
        (uint160 sm,) = _spot();
        uint256 v = _value1(e0 - s0, e1 - s1, sm);
        RefereeLens.Card memory k = _settleVault();
        cons = k.cons;
        share = int256(FullMath.mulDiv(v, 1e18, k.realValue));
    }

    function test_aFlashDepositAroundOneSwap_changesNothing() public {
        uint256 snap = vm.snapshotState();
        (int256 a, int256 share) = _sandwich(false);
        vm.revertToStateAndDelete(snap);
        (int256 b,) = _sandwich(true);
        assertGt(share, 0, "the swap credits the twin");
        assertEq(
            b, a, "before the fix it hid up to the twin's share of that swap; the step is now at the size at the move"
        );
    }

    function test_limitA_aCuratorOwningAllOtherLiquidity_paysTheFeesItself() public {
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _lpd(hkey, -2400, 2400, -60e18, bytes32(uint256(14)));
        uint256 c = _commitAt(-300, 300, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        uint256 f;
        for (uint256 i; i < 20; i++) {
            _next(1 hours);
            (uint160 s,) = _spot();
            (uint256 a0, uint256 a1) = _vaultFees(hid, address(vault), 0);
            _sw(hkey, i % 2 == 0, -1e17);
            (uint256 b0, uint256 b1) = _vaultFees(hid, address(vault), 0);
            f += _value1(b0 - a0, b1 - a1, s);
        }
        RefereeLens.Card memory k = _settleVault();
        (, uint256 val,,) = vault.tranche((_now() / 1 weeks) % 14);
        assertLe(
            val * 5,
            FullMath.mulDiv(f, 1e18, k.realValue) + 1e9,
            "its record can rise, but pay never exceeds 20% of fees it paid itself"
        );
    }
}

contract PremiumDepositTest is FlashFlowsBase {
    using StateLibrary for IPoolManager;

    address constant SOCK = address(0x50C4);

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _fund(SOCK);
        _next(HZN + 1);
    }

    function test_onlyTheCuratorExecutes() public {
        uint256 c = _commitAt(-300, 300, 10);
        _rollTo(c + 40);
        vm.prank(SOCK);
        vm.expectRevert(ScoredVault.NotCurator.selector);
        vault.execute();
        assertEq(_state(), 1);
    }

    function test_aSecondWallet_collectsNoPremium() public {
        uint256 c = _commitAt(-300, 300, 10);
        _rollTo(c + 40);
        (uint160 s,) = _spot();
        (uint256 a0, uint256 a1) = _bal(SOCK);
        vm.prank(SOCK);
        try vault.execute() {} catch {}
        (uint256 b0, uint256 b1) = _bal(SOCK);
        assertEq(
            _worth(int256(b0) - int256(a0), int256(b1) - int256(a1), s), 0, "the curator's second wallet earns nothing"
        );
    }

    function test_aRefusedGuard_revertsAndChangesNothing() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        (, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 130));
        ScoredVault.Position memory p = vault.position(0);
        uint256 arm = _sl(Layout.seatSlot(_baseSlot(), 0) + Layout.SEAT_COMMIT_WORD);
        vm.prank(CURATOR);
        vm.expectRevert(bytes4(keccak256("Refused()")));
        vault.execute();
        assertEq(vault.position(0).liquidity, p.liquidity);
        assertEq(_state(), 1);
        assertEq(_sl(Layout.seatSlot(_baseSlot(), 0) + Layout.SEAT_COMMIT_WORD), arm, "not even a count");
    }
}

contract SmallVaultTest is FlashFlowsBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootVault(-600, 600, 1e15);
        _fund(CURATOR);
        _next(HZN + 1);
    }
}

contract FlashVaultOnlyTest is FlashFlowsBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootEnv();
        vault = _create(CURATOR, hkey, -600, 600, 10e18);
        _fund(CURATOR);
        _fund(EXEC);
        _next(HZN + 1);
    }

    function test_aVaultOnlyPool_countsNoGain() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        for (uint256 i; i < 12; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -1e15);
        }
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_VOID, 0, "nothing voids on depth");
        assertLe(_cumV(), 0, "the concentration cap is zero when no one else earns fees");
    }

    function test_aPriceGainWithWashFeesAlone_countsAtMostFiveTimesTheFeesLeft() public {
        uint256 c = _commitAt(-60, 600, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        for (uint256 i; i < 12; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -1e15);
        }
        (, int24 t) = _spot();
        _swTo(hkey, hid, _sq(t + 90));
        RefereeLens.Card memory k = _settleVault();
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 0);
        assertGt(l0 + l1, 0, "the wider range against its twin, alone in the pool: thin steps");
        uint256 a0 = f0 > x0 + 20 * l0 ? f0 - x0 - 20 * l0 : 0;
        uint256 a1 = f1 > x1 + 20 * l1 ? f1 - x1 - 20 * l1 : 0;
        uint256 left = _value1(a0, a1, _sq(_vaultRace().centre));
        assertGt(k.cons, 0, "the price paid");
        assertLe(
            _cumV(),
            int256(FullMath.mulDiv(5 * left, 1.02e18, k.realValue)),
            "the gain counts up to five times the fees less twenty times the left-out credit"
        );
    }

    function test_aVaultOnlyPool_aCrossingSwapOutsideTheTwin_countsNoGain() public {
        _raceTheLaunch();
        _swTo(hkey, hid, _sq(800));
        _next(20 minutes);
        _swTo(hkey, hid, _sq(801));
        _next(12);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _lp(hkey, 720, 840, 1e9, bytes32(uint256(55)));
        for (uint256 i; i < 12; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? int24(700) : int24(860)));
        }
        _swTo(hkey, hid, _sq(800));
        _settleVault();
        assertLe(_cumV(), 1e6, "the replay caps fees outside the twin the same way");
    }

    function test_aVaultOnlyPool_outsideTheTwin_countsNoGain() public {
        _raceTheLaunch();
        _swTo(hkey, hid, _sq(800));
        _next(20 minutes);
        _swTo(hkey, hid, _sq(801));
        _next(12);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        assertGe(vault.position(0).tickLower, 600, "the vault left its twin's range");
        for (uint256 i; i < 12; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -1e15);
        }
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_VOID, 0);
        assertLe(_cumV(), 0, "a wash in a pool with no one else pays nothing");
    }
}
