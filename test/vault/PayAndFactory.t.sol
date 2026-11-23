// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Pool} from "@uniswap/v4-core/src/libraries/Pool.sol";
import {Vm} from "forge-std/Vm.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {RefereeHook} from "../../src/RefereeHook.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {VaultFactory} from "../../src/VaultFactory.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract ClawVestingTest is VaultBase {
    uint256 constant WEEK = 1 weeks;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _next(HZN + 1);
    }

    function _setCum(int256 cum) internal {
        vm.store(
            address(hook), bytes32(Layout.series(address(vault))), bytes32(Layout.ALLOC | uint256(uint120(int120(cum))))
        );
    }

    function _card(uint256 n, uint256 end, uint256 flags) internal {
        uint256 cb = Layout.card(address(vault));
        vm.store(address(hook), bytes32(cb), bytes32(Layout.ALLOC | (n + 1)));
        vm.store(
            address(hook),
            bytes32(cb + 1 + 3 * n),
            bytes32((end - HZN) | (end << 40) | (uint256(HZN) << 80) | (flags << 120))
        );
    }

    function _clawed(Vm.Log[] memory logs) internal view returns (uint256 got) {
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(vault) && logs[i].topics[0] == ScoredVault.PayClawedBack.selector) {
                (got,) = abi.decode(logs[i].data, (uint256, uint256));
            }
        }
    }

    function _firstPay() internal returns (uint256 sh, uint256 val, uint256 last, uint256 wk) {
        _card(0, _now(), 0);
        _setCum(1e15);
        vault.accrue();
        return vault.tranche((_now() / WEEK) % 14);
    }

    function test_aDormantVault_stillClawsPayOlderThanThirteenWeeks() public {
        (,, uint256 last, uint256 wk) = _firstPay();
        uint256 end = last + 9 weeks;
        _at((wk + 14) * WEEK + 1 hours);
        _card(1, end, 0);
        _setCum(0);
        vm.recordLogs();
        vault.accrue();
        assertGt(_clawed(vm.getRecordedLogs()), 0, "what was unvested at the loss is what the claw-back can take");
    }

    function test_twoRacesBeforeAnAccrual_vestOnlyToTheEarlier() public {
        (uint256 sh,, uint256 last, uint256 wk) = _firstPay();
        uint256 e1 = last + 3 weeks;
        uint256 e2 = last + 9 weeks;
        _at(e2 + 1);
        _card(1, e1, 0);
        _card(2, e2, 0);
        _setCum(0);
        uint256 before = vault.balanceOf(CURATOR);
        vault.accrue();
        uint256 vested = vault.balanceOf(CURATOR) - before;
        uint256 endV = (wk + 14) * WEEK;
        assertEq(vested, sh * (e1 - last) / (endV - last), "vesting stops at the first race closed since the accrual");
    }

    function test_anEarlierAccrual_movesTheCutoffForward() public {
        (uint256 sh,, uint256 last, uint256 wk) = _firstPay();
        uint256 e1 = last + 3 weeks;
        _at(e1 + 1);
        _card(1, e1, 0);
        _setCum(2e15);
        vault.accrue();
        (uint256 sh2,, uint256 last2,) = vault.tranche((_now() / WEEK) % 14);
        uint256 e2 = e1 + 6 weeks;
        _at(e2 + 1);
        _card(2, e2, 0);
        _setCum(1e15);
        uint256 before = vault.balanceOf(CURATOR);
        vault.accrue();
        uint256 vested = vault.balanceOf(CURATOR) - before;
        uint256 v1 = sh * (e2 - last) / ((wk + 14) * WEEK - last);
        uint256 v2 = sh2 * (e2 - last2) / ((((e1 + 1) / WEEK) + 14) * WEEK - last2);
        assertApproxEqAbs(vested, v1 + v2, 2, "the race accrued earlier no longer holds vesting back");
    }
}

contract TakenKeyTest is VaultBase {
    function setUp() public {
        _bootEnv();
        vault = _create(CURATOR, hkey, -600, 600, 1e18);
    }

    function test_aTakenKey_reverts_andTheNextFeeLaunches() public {
        VaultFactory.Params memory p = _params(hkey, -600, 600, 1e18);
        address cur = address(0xBFFF);
        bytes memory code = type(ScoredVault).creationCode;
        vm.prank(cur);
        vm.expectRevert(Pool.PoolAlreadyInitialized.selector);
        factory.create(code, p);
        p.fee = hkey.fee + 1;
        ScoredVault v = _createWith(cur, p, 0);
        assertEq(v.poolKey().fee, hkey.fee + 1, "a key of its own launches");
    }

    function test_aSquattedKey_costsTheLauncherOnlyGas() public {
        address victim = address(0xBFFF);
        VaultFactory.Params memory squat = _params(hkey, -600, 600, 1e18);
        squat.horizon = 2 days;
        MockERC20(Currency.unwrap(currency0)).transfer(victim, 1e30);
        MockERC20(Currency.unwrap(currency1)).transfer(victim, 1e30);
        vm.startPrank(victim);
        MockERC20(Currency.unwrap(currency0)).approve(address(factory), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(factory), type(uint256).max);
        vm.stopPrank();
        (uint256 before0, uint256 before1) = _bal(victim);
        VaultFactory.Params memory theirs = _params(hkey, -600, 600, 1e18);
        bytes memory code = type(ScoredVault).creationCode;
        vm.prank(victim);
        vm.expectRevert(Pool.PoolAlreadyInitialized.selector);
        factory.create(code, theirs);
        (uint256 after0, uint256 after1) = _bal(victim);
        assertEq(after0, before0, "token0 untouched");
        assertEq(after1, before1, "token1 untouched");
        theirs.fee = hkey.fee + 1;
        ScoredVault v = _createWith(victim, theirs, 0);
        assertEq(v.poolKey().fee, hkey.fee + 1, "one pip more launches");
    }

    function test_theSameCallerAndParamsTwice_revertsBadCode() public {
        address cur = address(0xBFFF);
        VaultFactory.Params memory p = _params(hkey, -600, 600, 1e18);
        p.fee = hkey.fee + 2;
        _createWith(cur, p, 0);
        bytes memory code = type(ScoredVault).creationCode;
        vm.prank(cur);
        vm.expectRevert(VaultFactory.BadCode.selector);
        factory.create(code, p);
    }
}

contract PayFillTest is VaultBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }
}

contract FactoryPinningTest is VaultBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
    }

    function _otherHook() internal returns (PoolKey memory k) {
        RefereeHook h2 = _deployHook(address(arrakis));
        k = PoolKey(currency0, currency1, 3000, SP, IHooks(address(h2)));
    }

    function test_createRevertsOnAnyOtherHook() public {
        VaultFactory.Params memory p = _params(_otherHook(), -600, 600, 10e18);
        bytes memory code = type(ScoredVault).creationCode;
        MockERC20(Currency.unwrap(currency0)).transfer(BOB, 1e24);
        MockERC20(Currency.unwrap(currency1)).transfer(BOB, 1e24);
        vm.startPrank(BOB);
        MockERC20(Currency.unwrap(currency0)).approve(address(factory), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(factory), type(uint256).max);
        vm.expectRevert(VaultFactory.BadHook.selector);
        factory.create(code, p);
        vm.stopPrank();
    }

    function test_theHookIsPinnedOnce_byTheDeployerOnly() public {
        assertEq(factory.hook(), address(hook));
        vm.expectRevert(VaultFactory.BadHook.selector);
        factory.pin(address(1));
        VaultFactory f = new VaultFactory(manager, planner, bytes32(0));
        vm.prank(BOB);
        vm.expectRevert(VaultFactory.BadHook.selector);
        f.pin(address(hook));
        f.pin(address(hook));
        assertEq(f.hook(), address(hook));
    }
}
