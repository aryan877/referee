// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RangeMath} from "../../src/libraries/RangeMath.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {VaultFactory} from "../../src/VaultFactory.sol";
import {RaceWorldBase} from "../attack/FlashFlows.t.sol";

contract OneSidedNoTradeTest is RaceWorldBase {
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    bytes32 constant TRANSFER = keccak256("Transfer(address,address,uint256)");

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _noTokenLeaves(Vm.Log[] memory logs) internal view {
        address t0 = Currency.unwrap(currency0);
        address t1 = Currency.unwrap(currency1);
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].topics[0] != TRANSFER) continue;
            if (logs[i].emitter != t0 && logs[i].emitter != t1) continue;
            address from = address(uint160(uint256(logs[i].topics[1])));
            address to = address(uint160(uint256(logs[i].topics[2])));
            bool v = from == address(vault) || to == address(vault);
            bool pm = from == address(manager) || to == address(manager);
            assertTrue(!v || pm, "only the pool manager on the other side");
        }
    }

    function test_acrossExecute_noTokenMovesButThroughThePoolManager() public {
        uint256 c = _commitAt(-120, 180, 10);
        _rollTo(c + 10);
        (uint256 a0, uint256 a1) = _bal(CURATOR);
        uint256 sh = vault.balanceOf(CURATOR);
        uint256 v = _vaultValue();
        vm.recordLogs();
        ScoredVault.ExecOut memory o = _exec(CURATOR);
        _noTokenLeaves(vm.getRecordedLogs());
        (uint256 b0, uint256 b1) = _bal(CURATOR);
        assertEq(b0, a0, "the curator's token0 is untouched");
        assertEq(b1, a1, "its token1 too");
        assertEq(vault.balanceOf(CURATOR), sh, "and its shares");
        assertApproxEqAbs(_vaultValue(), v, 1e6, "the vault holds what it held");
        assertGt(o.liquidity, 0);
        assertGt(o.sideLiquidity, 0);
        assertEq(vault.position(1).liquidity, o.sideLiquidity, "and the rest really is in the side range");
    }

    function test_theSideRange_atTheTopAndBottomTicks() public view {
        int24 top = maxU - SP - 1;
        (int24 lo, int24 hi, uint128 l) = planner.side(SP, top, top, minU, maxU, 1e12, 0, 0);
        assertGt(l, 0);
        assertEq(hi, maxU, "clipped at the top");
        assertLt(lo, hi);
        (lo, hi, l) = planner.side(SP, maxU, maxU, minU, maxU, 1e12, 0, 0);
        assertEq(l, 0, "no room above: the tokens stay idle");
        (lo, hi, l) = planner.side(SP, minU + SP + 1, minU + SP + 1, minU, maxU, 0, 1e12, 0);
        assertGt(l, 0);
        assertEq(lo, minU, "clipped at the bottom");
        assertLt(lo, hi);
        (lo, hi, l) = planner.side(SP, minU, minU, minU, maxU, 0, 1e12, 0);
        assertEq(l, 0, "no room below: the tokens stay idle");
    }

    function test_aMintOffTheReference_staysInTheRealArm() public {
        bool hit;
        for (int24 k = -1; k <= 1; k += 2) {
            uint256 snap = vm.snapshotState();
            uint256 c = _commitAt(-120, 120, 10);
            _rollTo(c + 10);
            _sw(hkey, true, -1e9);
            (, int24 t0) = _spot();
            _swTo(hkey, hid, _sq(t0 + 25 * k));
            _rollTo(c + 11);
            uint160 sRef = planner.openPrice(address(hook), hid, c + 10);
            uint256 vPre = planner.vaultValue(address(vault), sRef);
            _exec(EXEC);
            uint256 vNew = planner.vaultValue(address(vault), sRef);
            assertEq(_vaultRace().valueOpen, vNew > vPre ? vNew : vPre, "the twin matches the larger");
            if (vPre > vNew) {
                hit = true;
                assertLt(_resultAt(0, sRef), 0, "so the real arm starts behind by what the mint cost");
            }
            vm.revertToStateAndDelete(snap);
        }
        assertTrue(hit, "one side of the reference costs the vault");
    }

    function test_theCuratorsOnlyWayToTheVaultsTokens_isItsShares() public {
        (uint256 a0, uint256 a1) = _bal(CURATOR);
        _openRace(-120, 180);
        _noise(6, 1 hours, -1e16);
        _settleVault();
        _next(13 weeks);
        vault.releasePay();
        (uint256 b0, uint256 b1) = _bal(CURATOR);
        assertEq(b0, a0, "a whole race and its pay move no token to the curator");
        assertEq(b1, a1);
        uint256 sh = vault.balanceOf(CURATOR);
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        (uint256 o0, uint256 o1) = _withdraw(CURATOR, sh);
        assertEq(o0, e0, "its tokens come from its shares, pro rata");
        assertEq(o1, e1);
    }

    function test_oneSidedHoldings_goToTheSideRange_noRevert() public {
        _swTo(hkey, hid, _sq(760));
        _next(HZN + 1);
        _sw(hkey, true, -1e9);
        _next(1);
        uint256 c = _commitAt(-60, 60, 10);
        _rollTo(c + 10);
        uint256 v = _vaultValue();
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertEq(o.liquidity, 0, "only token1 above the old range: the main range takes nothing");
        assertGt(o.sideLiquidity, 0, "all of it next to the price");
        assertLe(o.sideUpper, _tick(hid));
        assertEq(lens.seat(hid, 0).nPos, 1, "one watched range");
        assertEq(_vaultRace().flags & F_OPEN, F_OPEN, "the race opens on it");
        assertApproxEqAbs(_vaultValue(), v, 1e6);
        _noise(6, 1 hours, -1e16);
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_BLIND, 0);
    }

    function testFuzz_theSideRange_staysUsableAndOutOfRange(int24 tick, uint256 w, uint256 r0, uint256 r1)
        public
        view
    {
        tick = int24(bound(tick, TickMath.MIN_TICK, TickMath.MAX_TICK - 1));
        w = bound(w, 1, 4000);
        uint256 most = tick > -400_000 && tick < 400_000 ? 1e24 : 1e12;
        r0 = bound(r0, 0, most);
        r1 = bound(r1, 0, most);
        int24 lower = int24(int256(_floorTo(tick))) - int24(int256(w)) * SP;
        int24 upper = int24(int256(_floorTo(tick))) + int24(int256(w)) * SP;
        if (lower < minU) lower = minU;
        if (upper > maxU) upper = maxU;
        (int24 lo, int24 hi, uint128 l) = planner.side(SP, tick, tick, lower, upper, r0, r1, 0);
        if (l == 0) return;
        assertLt(lo, hi);
        assertGe(lo, minU);
        assertLe(hi, maxU);
        assertTrue(hi <= tick || lo > tick, "out of range at the price, so one token is all it needs");
    }

    function _floorTo(int24 t) internal pure returns (int24) {
        int24 c = t / SP;
        if (t < 0 && t % SP != 0) c--;
        return c * SP;
    }

    function test_theGuardsRunBeforeAnyBurn() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        (, int24 t0) = _spot();
        _swTo(hkey, hid, _sq(t0 + 130));
        ScoredVault.Position memory p = vault.position(0);
        vm.record();
        _refused();
        (, bytes32[] memory w) = vm.accesses(address(vault));
        assertEq(w.length, 0, "a refused execute writes nothing in the vault");
        (, w) = vm.accesses(address(hook));
        assertEq(w.length, 0, "nor in the referee");
        assertEq(vault.position(0).liquidity, p.liquidity);
        assertEq(_state(), 1, "the commit stays pending");
    }

    function _pushed(int24 dir) internal returns (uint256 vaultAfter, int256 pnl) {
        uint256 c = _commitAt(-120, 180, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint256 t0 = currency0.balanceOf(address(this));
        uint256 t1 = currency1.balanceOf(address(this));
        if (dir != 0) {
            uint160 target = dir > 0
                ? uint160(FullMath.mulDiv(so, 1_000_375, 1_000_000))
                : uint160(FullMath.mulDivRoundingUp(so, 1_000_000, 1_000_375));
            _swTo(hkey, hid, target);
        }
        _exec(EXEC);
        if (dir != 0) _swTo(hkey, hid, so);
        pnl = _worth(
            int256(currency0.balanceOf(address(this))) - int256(t0),
            int256(currency1.balanceOf(address(this))) - int256(t1),
            so
        );
        vaultAfter = planner.vaultValue(address(vault), so);
    }

    function test_pushExecuteRestore_neverBeatsNoPush() public {
        uint256 s = vm.snapshotState();
        (uint256 v0, int256 p0) = _pushed(0);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        (uint256 v1, int256 p1) = _pushed(1);
        vm.revertToStateAndDelete(s);
        (uint256 v2, int256 p2) = _pushed(-1);
        console2.log("V1 vault after no push, up, down", v0, v1, v2);
        console2.log("V1 pusher pnl no push, up, down");
        console2.logInt(p0);
        console2.logInt(p1);
        console2.logInt(p2);
        assertLe(p1, p0, "no fill to buy: the push only pays fees");
        assertLe(p2, p0);
        assertGe(v1 + 1e6, v0, "and the vault is no worse off");
        assertGe(v2 + 1e6, v0);
    }
}

contract SmallRangeTest is RaceWorldBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootVault(-600, 600, 1e15);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function test_manySmallExits_ofASmallSecondRange_areNeverHeld() public {
        _noise(6, 1 hours, -1e13);
        _swTo(hkey, hid, _sq(305));
        _next(12);
        uint256 c = _commitAt(-900, 300, 10);
        _rollTo(c + 10);
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertEq(o.tickLower, -600, "the same range");
        assertGt(o.sideLiquidity, 0, "the fees swept in one token sit beside it");
        assertLt(uint256(o.sideLiquidity), uint256(o.liquidity) >> 8, "a small second range");
        _noise(2, 1 hours, -1e12);
        for (uint256 i; i < 40; i++) {
            uint256 sh = vault.totalSupply() / vault.position(1).liquidity;
            _withdraw(CURATOR, sh > 1 ? sh - 1 : 1);
        }
        _noise(2, 1 hours, -1e12);
        assertEq(_flags(0) & Layout.F_HELD, 0, "rounding a small range many times is no change of shape");
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_BLIND, 0);
    }
}

contract OneSidedVaultOnlyTest is RaceWorldBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootEnv();
        vault = _create(CURATOR, hkey, -600, 600, 10e18);
        _fund(CURATOR);
        _fund(EXEC);
        _fund(ALICE);
        _next(HZN + 1);
    }

    function test_aRumpInAVaultOnlyPool_neverReverts_andCountsNoGain() public {
        _openRace(-120, 120);
        _next(1 hours);
        _withdraw(CURATOR, vault.balanceOf(CURATOR));
        assertEq(vault.totalSupply(), 1e6);
        for (uint256 i; i < 6; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, -1e3);
        }
        RefereeLens.Card memory k = _settleVault();
        assertEq(k.flags & F_BLIND, 0);
        assertLe(_cumV(), 0, "the concentration cap is per step: no one else earns, nothing counts");
        assertGe(_cumV(), -1e18);
    }
}
