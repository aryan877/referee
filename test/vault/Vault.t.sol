// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Pool} from "@uniswap/v4-core/src/libraries/Pool.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract Squatter {
    function refereeConfig() external pure returns (address, uint32, uint32) {
        return (address(0xBAD), 1 days, 30 minutes);
    }

    function squat(IPoolManager pm, PoolKey memory k, uint160 p) external {
        pm.initialize(k, p);
    }
}

contract Reverter {
    fallback() external payable {
        revert();
    }
}

contract VaultTest is VaultBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
    }

    function _fees(uint256 n) internal {
        for (uint256 i; i < n; i++) {
            _next(60);
            _sw(hkey, i % 2 == 0, -3e17);
        }
    }

    function test_launch_seatsVaultAsSeat0_andStartsRecord() public view {
        (uint256 h, uint256 mw, address v) = lens.config(hid);
        assertEq(v, address(vault));
        assertEq(h, HZN);
        assertEq(mw, MW);
        assertEq(lens.seat(hid, 0).owner, address(vault));
        assertEq(lens.seat(hid, 0).nPos, 1);
        assertEq(lens.seat(hid, 0).liquidity[0], 10e18);
        assertEq(lens.seat(hid, 0).heldSince, type(uint40).max, "a launch holding was never raced");
        assertEq(_vaultRace().flags & F_OPEN, 0, "launch opens no race");
        (address pmOwner, IRefereeSource.PositionRef[] memory r) = vault.positions(address(0));
        assertEq(pmOwner, address(vault));
        assertEq(r.length, 1);
        assertEq(r[0].tickLower, -600);
        assertEq(r[0].salt, bytes32(0));
        assertEq(vault.keptPips(address(0)), 1e6);
        assertEq(vault.totalSupply(), 10e18);
        assertEq(vault.balanceOf(CURATOR), 10e18 - 1e6);
        assertEq(vault.balanceOf(address(0xdEaD)), 1e6);
        (uint128 l,,) = manager.getPositionInfo(hid, address(vault), -600, 600, bytes32(0));
        assertEq(l, 10e18);
    }

    function test_configFixedAtConstruction_noSeed() public {
        (address cur, uint32 h, uint32 mw) = vault.refereeConfig();
        assertEq(cur, CURATOR);
        assertEq(h, HZN);
        assertEq(mw, MW);
        PoolKey memory k = vault.poolKey();
        assertEq(address(k.hooks), address(hook));
        assertEq(k.fee, 3000);
        assertEq(PoolId.unwrap(vault.poolId()), PoolId.unwrap(hid));
        assertEq(vault.hook(), address(hook));
        assertEq(vault.curator(), CURATOR);
        assertEq(vault.deployer(), address(factory));
        (bool ok,) = address(vault).call(
            abi.encodeWithSignature("seed((address,address,uint24,int24,address),address,int24,int24,uint128,uint256)")
        );
        assertFalse(ok, "no seed entry point");
        (ok,) = address(vault).call(abi.encodeWithSignature("setHook(address)", address(this)));
        assertFalse(ok);
    }

    function test_launch_onlyDeployerOnce() public {
        vm.expectRevert(ScoredVault.NotDeployer.selector);
        vault.launch(address(this), P0, -600, 600, 10e18);
        vm.prank(address(factory));
        vm.expectRevert(ScoredVault.AlreadyLaunched.selector);
        vault.launch(address(this), P0, -600, 600, 10e18);
        ScoredVault direct =
            new ScoredVault(_cfg(address(0xC0DE), PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)))));
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.NotDeployer.selector);
        direct.launch(ALICE, P0, -600, 600, 10e18);
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.NotLaunched.selector);
        direct.deposit(1e18, type(uint256).max, type(uint256).max);
    }

    function test_vaultNotFromTheFactory_cannotLaunch() public {
        ScoredVault direct =
            new ScoredVault(_cfg(address(0xC0DE), PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)))));
        MockERC20(Currency.unwrap(currency0)).approve(address(direct), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(direct), type(uint256).max);
        vm.expectRevert();
        direct.launch(address(this), P0, -600, 600, 10e18);
        assertEq(direct.totalSupply(), 0, "the hook seats only factory vaults");
    }

    function test_squatterCannotInitialize_curatorIsTheCreator() public {
        PoolKey memory k = PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)));
        Squatter sq = new Squatter();
        vm.expectRevert();
        sq.squat(manager, k, P0);
        address cur = address(0xC0DE);
        ScoredVault v = _create(cur, k, -600, 600, 10e18);
        assertEq(v.curator(), cur, "the factory names its caller as curator");
        (,, address seat0) = lens.config(k.toId());
        assertEq(seat0, address(v));
        assertEq(v.balanceOf(cur), 10e18 - 1e6, "the creator holds the seed shares");
        vm.expectRevert(Pool.PoolAlreadyInitialized.selector);
        this.createAs(address(0xD00D), k);
    }

    function createAs(address cur, PoolKey memory k) external {
        _create(cur, k, -600, 600, 10e18);
    }

    function test_launch_refusesBadRange() public {
        PoolKey memory k = PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)));
        int24[2][5] memory bad = [
            [int24(-600), int24(600)],
            [int24(600), int24(600)],
            [int24(-590), int24(600)],
            [minU - SP, int24(600)],
            [int24(-600), maxU + SP]
        ];
        for (uint256 i; i < 5; i++) {
            vm.expectRevert(ScoredVault.BadRange.selector);
            this.createAt(k, bad[i][0], bad[i][1], i == 0 ? 2e6 : 1e18);
        }
    }

    function createAt(PoolKey memory k, int24 lo, int24 hi, uint128 l) external {
        _create(address(0xC0DE), k, lo, hi, l);
    }

    function test_constructor_refusesBadConfig() public {
        ScoredVault.Config memory c = _cfg(CURATOR, hkey);
        c.curator = address(0);
        vm.expectRevert(ScoredVault.BadConfig.selector);
        new ScoredVault(c);
        c = _cfg(CURATOR, hkey);
        c.fee = 0x800000;
        vm.expectRevert(ScoredVault.BadConfig.selector);
        new ScoredVault(c);
        c = _cfg(CURATOR, hkey);
        (c.currency0, c.currency1) = (c.currency1, c.currency0);
        vm.expectRevert(ScoredVault.BadConfig.selector);
        new ScoredVault(c);
        c = _cfg(CURATOR, hkey);
        c.horizon = 599;
        vm.expectRevert(ScoredVault.BadConfig.selector);
        new ScoredVault(c);
        c = _cfg(CURATOR, hkey);
        c.markWindow = c.horizon / 4 + 1;
        vm.expectRevert(ScoredVault.BadConfig.selector);
        new ScoredVault(c);
        c = _cfg(CURATOR, hkey);
        c.maxWidth = 90;
        vm.expectRevert(ScoredVault.BadConfig.selector);
        new ScoredVault(c);
    }

    function test_deposit_proRataInKind_touchesNoSnapshot() public {
        _fees(6);
        _next(12);
        uint256 s = vault.totalSupply();
        (uint256 e0, uint256 e1) = _expectedExit(s / 2);
        (uint256 a0, uint256 a1) = _deposit(ALICE, s / 2);
        assertEq(vault.balanceOf(ALICE), s / 2);
        assertEq(vault.totalSupply(), s + s / 2);
        assertGe(a0, e0, "pays at least a pro rata slice");
        assertGe(a1, e1);
        assertLe(a0 - e0, 2);
        assertLe(a1 - e1, 2);
        assertEq(vault.position(0).liquidity, 15e18);
        assertEq(lens.seat(hid, 0).liquidity[0], 10e18, "no race runs, so the deposit does not call the referee");
        hook.sync(address(vault));
        assertEq(lens.seat(hid, 0).liquidity[0], 10e18, "nor does a sync: the next move snapshots");
        assertEq(_vaultRace().flags & F_OPEN, 0, "a deposit is not a move");
        assertEq(manager.balanceOf(address(vault), currency0.toId()), vault.idle0(), "claims match the books");
    }

    function test_deposit_revertPaths() public {
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.BadShares.selector);
        vault.deposit(0, 1, 1);
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.Slippage.selector);
        vault.deposit(1e18, 1, type(uint256).max);
        address poor = address(0x9009);
        vm.prank(poor);
        vm.expectRevert(ScoredVault.TransferFailed.selector);
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
        vm.expectRevert(ScoredVault.NotManager.selector);
        vault.unlockCallback(abi.encode(uint8(3), abi.encode(address(this), uint256(1), uint256(1))));
    }

    function test_withdraw_proRataExact() public {
        _deposit(ALICE, 5e18);
        _fees(12);
        uint256 sh = vault.balanceOf(ALICE);
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        (uint256 b0, uint256 b1) = _bal(ALICE);
        (uint256 o0, uint256 o1) = _withdraw(ALICE, sh);
        (uint256 c0, uint256 c1) = _bal(ALICE);
        assertEq(o0, e0, "token0 exactly pro rata");
        assertEq(o1, e1, "token1 exactly pro rata");
        assertEq(c0 - b0, o0);
        assertEq(c1 - b1, o1);
        assertEq(vault.balanceOf(ALICE), 0);
        assertEq(manager.balanceOf(address(vault), currency0.toId()), vault.idle0());
        assertEq(manager.balanceOf(address(vault), currency1.toId()), vault.idle1());
    }

    function test_withdraw_burnsProRataLiquidityRoundedDown() public {
        _deposit(ALICE, 5e18);
        _next(HZN + 1);
        _move(-300, 300);
        uint256 s = vault.totalSupply();
        uint128 l0 = vault.position(0).liquidity;
        uint128 l1 = vault.position(1).liquidity;
        uint256 sh = vault.balanceOf(ALICE) / 3 + 1;
        assertTrue(uint256(l0) * sh % s != 0, "the slice has a remainder");
        _withdraw(ALICE, sh);
        assertEq(
            vault.position(0).liquidity, l0 - uint128(FullMath.mulDiv(l0, sh, s)), "base range burned rounded down"
        );
        assertEq(vault.position(1).liquidity, l1 - uint128(FullMath.mulDiv(l1, sh, s)), "side range too");
    }

    function test_withdraw_revertPaths() public {
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.BadShares.selector);
        vault.withdraw(0, 0, 0);
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.BadShares.selector);
        vault.withdraw(1, 0, 0);
        _deposit(ALICE, 1e18);
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.Slippage.selector);
        vault.withdraw(1e18, type(uint256).max, 0);
    }

    function test_withdraw_writesNothingInTheHookWithoutADueRace() public {
        _deposit(ALICE, 5e18);
        _fees(6);
        vm.record();
        _withdraw(ALICE, 2e18);
        (, bytes32[] memory hw) = vm.accesses(address(hook));
        assertEq(hw.length, 0, "with no race due, the exit only reads the referee");
    }

    function test_withdraw_worksWhileHookRevertsEveryCall() public {
        _deposit(ALICE, 5e18);
        _fees(6);
        uint256 sh = vault.balanceOf(ALICE);
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        vm.etch(address(hook), address(new Reverter()).code);
        vm.expectRevert();
        _sw(hkey, true, -1e15);
        vm.prank(BOB);
        vm.expectRevert();
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
        (uint256 o0, uint256 o1) = _withdraw(ALICE, sh);
        assertEq(o0, e0);
        assertEq(o1, e1);
        (o0, o1) = _withdraw(CURATOR, 1e18);
        assertGt(o0 + o1, 0, "the curator exits too");
    }

    /// Past the floor, before and after anyone parks the ranges: the exit needs nothing from the hook.
    function test_withdraw_worksWhileHookRevertsEveryCall_afterFire() public {
        _deposit(ALICE, 5e18);
        _fees(6);
        _next(HZN + 1);
        _fireNow();
        for (uint256 parkFirst; parkFirst < 2; parkFirst++) {
            uint256 s = vm.snapshotState();
            if (parkFirst == 1) vault.fire();
            uint256 sh = vault.balanceOf(ALICE);
            (uint256 e0, uint256 e1) = _expectedExit(sh);
            vm.etch(address(hook), address(new Reverter()).code);
            vm.expectRevert();
            vault.fire();
            vm.prank(BOB);
            vm.expectRevert();
            vault.deposit(1e18, type(uint256).max, type(uint256).max);
            (uint256 o0, uint256 o1) = _withdraw(ALICE, sh);
            assertEq(o0, e0, "the exit pays its pro rata slice");
            assertEq(o1, e1);
            (o0, o1) = _withdraw(CURATOR, 1e18);
            assertGt(o0 + o1, 0, "the curator exits too");
            vm.revertToStateAndDelete(s);
        }
    }

    function test_withdraw_completesWithHookStorageOverwritten() public {
        _deposit(ALICE, 5e18);
        _fees(6);
        uint256 snap = vm.snapshotState();
        (uint256 a0, uint256 a1) = _withdraw(ALICE, 3e18);
        vm.revertToStateAndDelete(snap);
        uint256 b = _baseSlot();
        for (uint256 k; k < 460; k++) {
            vm.store(address(hook), bytes32(b + k), keccak256(abi.encode("garbage", k)));
        }
        vm.store(address(hook), bytes32(Layout.seriesSlot(address(vault))), keccak256("g1"));
        vm.store(address(hook), bytes32(Layout.cardSlot(address(vault))), keccak256("g3"));
        vm.store(address(hook), bytes32(Layout.indexSlot(address(vault))), keccak256("g4"));
        (uint256 c0, uint256 c1) = _withdraw(ALICE, 3e18);
        assertGt(c0 + c1, 0, "the exit completes");
        assertLe(c0, a0, "whatever the referee reports, pay can only dilute, never add");
        assertLe(c1, a1);
    }

    function test_withdraw_claimsWhenTransferFails() public {
        _deposit(ALICE, 5e18);
        (uint256 e0, uint256 e1) = _expectedExit(2e18);
        vm.mockCallRevert(
            Currency.unwrap(currency0), abi.encodeWithSelector(IERC20Minimal.transfer.selector, ALICE), bytes("")
        );
        (uint256 b0, uint256 b1) = _bal(ALICE);
        (uint256 o0, uint256 o1) = _withdraw(ALICE, 2e18);
        (uint256 c0, uint256 c1) = _bal(ALICE);
        assertEq(o0, e0);
        assertEq(o1, e1);
        assertEq(c0, b0, "token0 transfer failed");
        assertEq(manager.balanceOf(ALICE, currency0.toId()), e0, "paid as claims instead");
        assertEq(c1 - b1, e1, "token1 paid normally");
        assertEq(manager.balanceOf(address(vault), currency0.toId()), vault.idle0());
    }

    function test_firstDepositor_inflationImpossible() public {
        swapRouter.swap(
            hkey,
            SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1}),
            PoolSwapTest.TestSettings({takeClaims: true, settleUsingBurn: false}),
            ""
        );
        uint256 claims = manager.balanceOf(address(this), currency1.toId());
        assertGt(claims, 0);
        _next(12);
        uint256 v0 = _vaultValue();
        uint256 s0 = vault.totalSupply();
        MockERC20(Currency.unwrap(currency0)).transfer(address(vault), 1e24);
        MockERC20(Currency.unwrap(currency1)).transfer(address(vault), 1e24);
        manager.transfer(address(vault), currency1.toId(), claims);
        assertEq(vault.idle1(), 0, "donated claims are not counted");
        (uint256 i0, uint256 i1) = vault.idle(address(0));
        assertEq(i0 + i1, 0, "the referee does not see donations either");
        assertEq(_vaultValue(), v0, "donations do not move the value of a share");
        (uint256 a0, uint256 a1) = _deposit(ALICE, 1);
        assertGt(a0 + a1, 0, "no share is free");
        (uint256 o0, uint256 o1) = _withdraw(ALICE, 1);
        assertLe(o0, a0);
        assertLe(o1, a1);
        assertEq(vault.totalSupply(), s0);
        _withdraw(CURATOR, vault.balanceOf(CURATOR));
        assertEq(vault.totalSupply(), 1e6, "dead shares keep the vault alive");
        assertGt(vault.position(0).liquidity, 0);
        (a0, a1) = _deposit(BOB, 1e6);
        (o0, o1) = _withdraw(BOB, vault.balanceOf(BOB));
        assertLe(o0, a0, "no gain from a near-empty vault");
        assertLe(o1, a1);
    }

    function testFuzz_depositWithdrawRoundTrip_neverProfits(uint96 raw, uint8 swaps) public {
        uint256 sh = bound(raw, 1, 40e18);
        _fees(bound(swaps, 0, 4));
        _next(12);
        (uint256 a0, uint256 a1) = _deposit(ALICE, sh);
        (uint256 o0, uint256 o1) = _withdraw(ALICE, sh);
        assertLe(o0, a0);
        assertLe(o1, a1);
    }

    function testFuzz_exit_proRata(uint96 raw, uint8 swaps) public {
        _deposit(ALICE, 8e18);
        _fees(bound(swaps, 1, 6));
        uint256 sh = bound(raw, 1, vault.balanceOf(ALICE));
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        (uint256 o0, uint256 o1) = _withdraw(ALICE, sh);
        assertEq(o0, e0);
        assertEq(o1, e1);
    }

    function _raceWithIdle() internal {
        _next(HZN + 1);
        _move(-1200, 1200);
        _fees(8);
        _next(12);
        _deposit(ALICE, 6e18);
        _fees(6);
    }

    function test_exitMidRace_sameScoreSeenAtASwapOrASync() public {
        _raceWithIdle();
        uint256 sh = vault.balanceOf(ALICE);
        uint256 snap = vm.snapshotState();
        _withdraw(ALICE, sh);
        _fees(6);
        int256 a = _settleVault().cons;
        vm.revertToStateAndDelete(snap);
        _withdraw(ALICE, sh);
        hook.sync(address(vault));
        _fees(6);
        int256 b = _settleVault().cons;
        assertApproxEqAbs(a, b, 64, "idle and fees scale with the exit whether a swap or a sync sees it");
    }

    function test_exitBeforeH_withNoLaterSwap_scaledAtTheClose() public {
        _raceWithIdle();
        uint256 sh = vault.balanceOf(ALICE);
        _at(_vaultRace().end - 600);
        uint256 snap = vm.snapshotState();
        _withdraw(ALICE, sh);
        int256 a = _settleVault().cons;
        vm.revertToStateAndDelete(snap);
        _withdraw(ALICE, sh);
        hook.sync(address(vault));
        int256 b = _settleVault().cons;
        assertApproxEqAbs(a, b, 64, "the close reads the exit from live liquidity");
        assertEq(_vaultRace().flags & F_BLIND, 0);
    }
}
