// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {VaultFactory} from "../../src/VaultFactory.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {VaultBase} from "../utils/VaultBase.sol";

abstract contract MarkWindowFlowsBase is VaultBase {
    using StateLibrary for IPoolManager;

    uint256 constant F_VOID = 1 << 23;
    uint256 constant F_DEFER_OLD = 1 << 23;

    mapping(uint256 => bytes32) plan;

    function _due(bytes32 parent, bytes32 id) internal pure returns (bool) {
        return uint256(keccak256(abi.encodePacked(parent, id))) < type(uint256).max / 24;
    }

    function _seedDueAt(uint256 c, bytes32 id, uint256 nStar) internal {
        for (uint256 n = c; n <= c + 231; n++) {
            bytes32 h = keccak256(abi.encode("none", n));
            for (uint256 j; _due(h, id); j++) {
                h = keccak256(abi.encode(h, j));
            }
            plan[n] = h;
        }
        bytes32 d = keccak256(abi.encode("due", nStar));
        for (uint256 j; !_due(d, id); j++) {
            d = keccak256(abi.encode(d, j));
        }
        plan[nStar - 1] = d;
    }

    function _commitAt(int24 lo, int24 hi, uint256 dn) internal returns (uint256 c) {
        c = _bn();
        _commit(lo, hi);
        _seedDueAt(c, vault.commitId(), c + dn);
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

    function _raceTheLaunch() internal override {
        (int24 lo, int24 hi) = _sameRange();
        uint256 c = _commitAt(lo, hi, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _at(_vaultRace().end + 1);
        vault.accrue();
        _next(HZN + 1);
    }

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    function _state() internal view returns (uint8) {
        return vault.commitment().state;
    }

    function _spot() internal view returns (uint160 s, int24 t) {
        (s, t,,) = manager.getSlot0(hid);
    }

    function _worth(int256 a0, int256 a1, uint160 p) internal pure returns (int256) {
        int256 v0 =
            int256(FullMath.mulDiv(FullMath.mulDiv(a0 < 0 ? uint256(-a0) : uint256(a0), p, 1 << 96), p, 1 << 96));
        return (a0 < 0 ? -v0 : v0) + a1;
    }
}

contract MarkWindowFlowsTest is MarkWindowFlowsBase {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function test_aRefusedExecute_changesNothing() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        (, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 130));
        ScoredVault.Position memory p0 = vault.position(0);
        uint128 lq = manager.getLiquidity(hid);
        (uint256 e0, uint256 e1) = _bal(EXEC);
        (uint128 i0, uint128 i1) = (vault.idle0(), vault.idle1());
        _refused();
        assertEq(vault.position(0).liquidity, p0.liquidity, "nothing burned");
        assertEq(vault.position(0).tickLower, p0.tickLower);
        assertEq(manager.getLiquidity(hid), lq, "the pool keeps the vault's liquidity");
        (uint256 e0b, uint256 e1b) = _bal(EXEC);
        assertEq(e0b, e0, "no input pulled");
        assertEq(e1b, e1);
        assertEq(vault.idle0(), i0, "no fill");
        assertEq(vault.idle1(), i1);
        assertEq(_state(), 1, "the commit stays pending");
        assertEq(_vaultRace().flags & F_OPEN, 0, "no race opened");
    }

    function test_aRefusedMoveLeavesNothingToComplete() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        (, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 130));
        _refused();
        assertEq(_state(), 1, "a refused execute leaves no waiting mint");
        _swTo(hkey, hid, _sq(t0));
        _rollTo(c + 11);
        _sw(hkey, true, -1e9);
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertGt(o.liquidity, 0, "the next block's execute runs the whole move");
        assertEq(_state(), 0);
        _rollTo(c + 50);
        vm.expectRevert(ScoredVault.NoCommit.selector);
        _exec(EXEC);
    }

    function _flowWorld(uint256 kind) internal returns (int256 cons) {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(-1500));
        uint256 t = kind == 1 ? _vaultRace().markStart : _vaultRace().end;
        _at(t - 61);
        _sw(hkey, true, -1);
        _at(t - 60);
        if (kind == 1) _deposit(ALICE, 3 * vault.totalSupply());
        if (kind >= 2) _withdraw(CURATOR, vault.balanceOf(CURATOR) * 6 / 10);
        if (kind == 3) hook.sync(address(vault));
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_VOID, 0);
        cons = k.cons;
        (int256 cum,) = lens.series(address(vault));
        assertEq(cum, cons < 0 || k.verdict == Layout.WIN ? cons : int256(0), "the series moves by the same");
    }

    function test_aDepositNearTheEnd_leavesTheResultUnchanged() public {
        uint256 snap = vm.snapshotState();
        int256 a = _flowWorld(0);
        vm.revertToStateAndDelete(snap);
        int256 b = _flowWorld(1);
        assertTrue(a != 0);
        assertApproxEqRel(b, a, 3e15, "three times the vault held for a minute weighs three minutes of a day");
    }

    function test_anExitNearTheEnd_leavesALossUnchanged() public {
        uint256 snap = vm.snapshotState();
        int256 a = _flowWorld(0);
        vm.revertToStateAndDelete(snap);
        int256 b = _flowWorld(2);
        assertLt(a, 0, "a losing race");
        assertApproxEqRel(b, a, 1e15, "an exit after a swap saw the holding does not shrink its loss");
    }

    function test_anExitSeenByASync_leavesALossUnchanged() public {
        uint256 snap = vm.snapshotState();
        int256 a = _flowWorld(0);
        vm.revertToStateAndDelete(snap);
        int256 b = _flowWorld(3);
        assertApproxEqRel(b, a, 1e15, "scaled at the touch and divided at the close");
    }

    function _markWindowFlow(uint256 kind) internal returns (int256 cons, int24 mark) {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(6, 1 hours, -1e16);
        _swTo(hkey, hid, _sq(-1500));
        RefereeLens.Race memory r = _vaultRace();
        _at(r.markStart + 600);
        _sw(hkey, true, -1e9);
        _swTo(hkey, hid, _sq(-1200));
        _at(r.end - 60);
        if (kind == 1) {
            uint256 sh = 100 * vault.totalSupply();
            vm.prank(ALICE);
            vm.expectRevert(ScoredVault.MarkWindow.selector);
            vault.deposit(sh, type(uint256).max, type(uint256).max);
        }
        if (kind == 2) _withdraw(CURATOR, vault.balanceOf(CURATOR) * 9 / 10);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & (F_VOID | F_MARK), 0);
        return (k.cons, k.markTick);
    }

    function test_aFlowInTheMarkWindow_cannotCashTheGapToTheMark() public {
        uint256 snap = vm.snapshotState();
        (int256 a, int24 m) = _markWindowFlow(0);
        vm.revertToStateAndDelete(snap);
        snap = vm.snapshotState();
        (int256 b,) = _markWindowFlow(1);
        vm.revertToStateAndDelete(snap);
        (int256 x,) = _markWindowFlow(2);
        assertGe(_tick(hid), m + 100, "the flow's price sits far from the mark it is scored at");
        assertEq(b, a, "a deposit in the window is refused");
        assertEq(x, a, "nor an exit");
    }

    function test_aPushInEveryBlockButOne_letsTheKeeperMove() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        for (uint256 b = c + 10; b <= c + 40; b++) {
            _rollTo(b);
            _sw(hkey, true, -1e9);
            (uint160 s0, int24 t0) = _spot();
            if (b != c + 30) {
                _swTo(hkey, hid, _sq(t0 + 130));
                _refused();
                _swTo(hkey, hid, s0);
            } else {
                _exec(EXEC);
                assertEq(_state(), 0, "the one clean block moves the vault");
                break;
            }
        }
        assertEq(_vaultRace().flags & (F_OPEN | F_LAPSE), F_OPEN);
    }

    function test_noPositionlessRace_soAWashCannotVetoAGain() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        (uint160 s0, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 130));
        _refused();
        _swTo(hkey, hid, s0);
        _lp(hkey, -600, 600, 1000e18, bytes32(uint256(91)));
        for (uint256 i; i < 5; i++) {
            _sw(hkey, true, -3e19);
            _sw(hkey, false, -3e19);
        }
        _lpd(hkey, -600, 600, -1000e18, bytes32(uint256(91)));
        _swTo(hkey, hid, s0);
        _rollTo(c + 11);
        _sw(hkey, true, -1e9);
        _exec(EXEC);
        assertEq(_state(), 0);
        _noise(12, 1 hours, -1e16);
        RefereeLens.Card memory k = _settleVault();
        assertEq(_leftCredit(0), 0, "a wash while a move waits leaves no left-out credit behind");
        assertEq(k.flags & F_DEFER_OLD, 0, "the race never held only claims");
    }

    function _parkPushWorld(int24 dir) internal returns (int256 cons, int256 cost) {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _noise(6, 1 hours, -1e16);
        (uint160 sm, int24 tm) = _spot();
        RefereeLens.Race memory r = _vaultRace();
        _at(r.markStart - 30);
        _sw(hkey, true, -1e9);
        _swTo(hkey, hid, sm);
        for (uint256 t = r.markStart; t < r.end; t += 60) {
            _at(t);
            _sw(hkey, true, -1e9);
            if (dir != 0) {
                _swTo(hkey, hid, sm);
                BalanceDelta d = _swTo(hkey, hid, _sq(tm + dir));
                cost -= _worth(d.amount0(), d.amount1(), sm);
            }
        }
        if (dir != 0) {
            _at(r.end);
            _sw(hkey, true, -1e9);
            _swTo(hkey, hid, sm);
        }
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & (F_MARK | F_VOID), 0, "held inside the band, with depth");
        cons = k.cons;
    }

    function test_aHeldPushInsideTheBand_costsMoreThanThePayItBuys() public {
        uint256 snap = vm.snapshotState();
        (int256 clean,) = _parkPushWorld(0);
        for (int24 dir = -150; dir <= 150; dir += 300) {
            vm.revertToStateAndDelete(snap);
            snap = vm.snapshotState();
            (int256 held, int256 cost) = _parkPushWorld(dir);
            int256 gain = held - clean;
            assertGt(cost, 0);
            assertGt(cost, (gain < 0 ? -gain : gain) / 5, "holding the mark costs more than a fifth of what it moves");
        }
        vm.revertToStateAndDelete(snap);
    }
}

contract VaultOnlyMarkTest is MarkWindowFlowsBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootEnv();
        vault = _create(CURATOR, hkey, -600, 600, 10e18);
        _fund(CURATOR);
        _fund(EXEC);
        _next(HZN + 1);
    }

    function _race() internal {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        assertEq(_state(), 0);
    }

    function test_theDeferAndParkAttack_paysNothing() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        (, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 130));
        _refused();
        assertGt(manager.getLiquidity(hid), 0, "the vault's liquidity stays in its pool");
        swapRouter.swap(
            hkey,
            SwapParams({zeroForOne: false, amountSpecified: -1, sqrtPriceLimitX96: _sq(23_000)}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        (, int24 t1) = _spot();
        assertLt(t1, 1000, "a one-wei swap cannot park the price through the vault's own liquidity");
        _next(HZN);
        vault.accrue();
        _rollTo(_bn() + 300);
        _next(HZN + 1);
        vault.accrue();
        assertLt(vault.balanceOf(address(vault)), vault.totalSupply() / 100, "no pay is minted");
    }
}

contract PushMintRestoreTest is MarkWindowFlowsBase {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;

    PoolKey k;
    PoolId kid;

    function setUp() public {
        _bootEnv();
        _fund(EXEC);
    }

    address curNow;

    function _tierVault(uint24 fee) internal returns (address cur) {
        cur = address(uint160(0xC0DE0000 + uint256(fee)));
        curNow = cur;
        k = PoolKey(currency0, currency1, fee, 10, IHooks(address(hook)));
        VaultFactory.Params memory p = _params(k, -200, 200, 10e18);
        vault = _createWith(cur, p, 0);
        kid = vault.poolId();
        k = vault.poolKey();
        hkey = k;
        hid = kid;
        _fund(cur);
        _lp(k, TickMath.minUsableTick(10), TickMath.maxUsableTick(10), 1e18, bytes32(uint256(5)));
        _swTo(k, kid, _sq(400));
        _next(HZN + 1);
    }

    function _attempt(uint160 target) internal returns (bool minted, int256 attacker, uint256 vaultV) {
        (uint160 sOpen,) = _spot();
        (uint256 a0, uint256 a1) = _bal(curNow);
        uint256 t0 = currency0.balanceOf(address(this));
        uint256 t1 = currency1.balanceOf(address(this));
        if (target != 0) _swTo(k, kid, target);
        vm.prank(curNow);
        try vault.execute() {
            minted = true;
        } catch {}
        if (target != 0) _swTo(k, kid, sOpen);
        (uint256 b0, uint256 b1) = _bal(curNow);
        int256 d0 = int256(b0) - int256(a0) + int256(currency0.balanceOf(address(this))) - int256(t0);
        int256 d1 = int256(b1) - int256(a1) + int256(currency1.balanceOf(address(this))) - int256(t1);
        attacker = _worth(d0, d1, sOpen);
        vaultV = planner.vaultValue(address(vault), sOpen);
    }

    function test_pushMintRestore_neverPaysAtAnyFeeTier() public {
        uint24[3] memory fees = [uint24(500), 3000, 6000];
        for (uint256 f; f < fees.length; f++) {
            address cur = _tierVault(fees[f]);
            uint256 c = _bn();
            vm.prank(cur);
            vault.commit(-120, 120);
            _seedDueAt(c, vault.commitId(), c + 10);
            _rollTo(c + 10);
            uint256 snap = vm.snapshotState();
            (bool m0, int256 honest, uint256 v0) = _attempt(0);
            assertTrue(m0);
            vm.revertToStateAndDelete(snap);
            (uint160 so, int24 tOpen) = _spot();
            uint256 g = fees[f] / 4 < 6000 ? fees[f] / 4 : 6000;
            uint160[6] memory pushes = [
                _sq(tOpen - 119),
                _sq(tOpen + 119),
                uint160(FullMath.mulDivRoundingUp(so, 2e6, 2e6 + g)),
                uint160(FullMath.mulDiv(so, 2e6 + g, 2e6)),
                _sq(tOpen - 1),
                _sq(tOpen + 2)
            ];
            bool any;
            for (uint256 q; q < pushes.length; q++) {
                snap = vm.snapshotState();
                (bool m, int256 att, uint256 v) = _attempt(pushes[q]);
                vm.revertToStateAndDelete(snap);
                if (!m) continue;
                any = true;
                assertLe(att, honest + 1e6, "pushing, minting and restoring never beats an honest execute");
                assertGe(v + 1e6, v0, "and never costs the vault");
            }
            assertTrue(any);
        }
    }
}
