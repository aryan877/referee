// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {ArrakisAdapter} from "../../src/ArrakisAdapter.sol";
import {RefereeHook} from "../../src/RefereeHook.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {RangeMath} from "../../src/libraries/RangeMath.sol";
import {Snap} from "../../src/types/RefereeTypes.sol";
import {MockArrakisModule} from "../mocks/MockArrakisModule.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract AdapterTest is VaultBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    PoolKey nkey;
    PoolId nid;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        (nkey, nid) = initPool(CurrencyLibrary.ADDRESS_ZERO, currency1, IHooks(address(0)), 3000, SP, P0);
        vm.deal(address(this), 1e30);
        modifyLiquidityRouter.modifyLiquidity{value: 1e24}(
            nkey, ModifyLiquidityParams({tickLower: minU, tickUpper: maxU, liquidityDelta: 20e18, salt: 0}), ""
        );
    }

    function _swN(bool zfo, int256 amt) internal {
        swapRouter.swap{value: zfo ? uint256(-amt) : 0}(
            nkey,
            SwapParams({
                zeroForOne: zfo,
                amountSpecified: amt,
                sqrtPriceLimitX96: zfo ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function _module(PoolKey memory k, bool inversed, bool v2, uint256 fee) internal returns (MockArrakisModule m) {
        m = new MockArrakisModule(manager, k, inversed, v2, fee);
        arrakisFactory.add(address(m), false);
        MockERC20(Currency.unwrap(currency1)).transfer(address(m), 1e24);
        if (k.currency0.isAddressZero()) vm.deal(address(m), 1e24);
        else MockERC20(Currency.unwrap(k.currency0)).transfer(address(m), 1e24);
    }

    function _two(MockArrakisModule m, int24 a, int24 b, uint128 la, uint128 lb) internal {
        MockArrakisModule.Range[] memory r = new MockArrakisModule.Range[](2);
        r[0] = MockArrakisModule.Range(-a, a);
        r[1] = MockArrakisModule.Range(-b, b);
        uint128[] memory l = new uint128[](2);
        l[0] = la;
        l[1] = lb;
        m.place(r, l);
    }

    function _real(PoolId id, MockArrakisModule m) internal view returns (uint256 r0, uint256 r1) {
        Snap memory sn = reader.snapshot(id, address(arrakis), address(m), address(m));
        (uint160 sp,,,) = manager.getSlot0(id);
        (r0, r1) = RangeMath.holding(sp, sn.ticks, sn.live, sn.n);
        r0 += sn.i0 + sn.f0 * sn.kept / 1e6;
        r1 += sn.i1 + sn.f1 * sn.kept / 1e6;
    }

    function _poolOrder(MockArrakisModule m) internal view returns (uint256 t0, uint256 t1) {
        (t0, t1) = m.totalUnderlying();
        if (m.isInversed()) (t0, t1) = (t1, t0);
    }

    function test_adapter_positions_salt0_moduleIsPmOwner() public {
        MockArrakisModule m = _module(hkey, false, true, 500_000);
        _two(m, 900, 300, 10e18, 5e18);
        (address o, IRefereeSource.PositionRef[] memory r) = arrakis.positions(address(m));
        assertEq(o, address(m));
        assertEq(r.length, 2);
        assertEq(r[0].tickLower, -900);
        assertEq(r[1].tickUpper, 300);
        assertEq(r[0].salt, bytes32(0));
        assertEq(r[1].salt, bytes32(0));
    }

    function test_adapter_keptPips() public {
        MockArrakisModule m = _module(hkey, false, true, 500_000);
        assertEq(arrakis.keptPips(address(m)), 500_000);
        m.setManagerFee(0);
        assertEq(arrakis.keptPips(address(m)), 1e6);
        m.setManagerFee(2e6);
        assertEq(arrakis.keptPips(address(m)), 0);
        m.setManagerFee(100_000);
        m.setFeeClaim(true, 0, 0);
        assertEq(arrakis.keptPips(address(m)), 0, "fee-claim modules earmark every position fee");
        MockArrakisModule v1 = _module(hkey, false, false, 250_000);
        assertEq(arrakis.keptPips(address(v1)), 750_000, "a V1 module without the V2 views");
    }

    function test_adapter_realArm_equalsTotalUnderlying_erc20() public {
        MockArrakisModule m = _module(hkey, false, true, 500_000);
        _two(m, 900, 300, 10e18, 5e18);
        for (uint256 i; i < 8; i++) {
            _next(60);
            _sw(hkey, i % 2 == 0, -2e17);
        }
        (uint256 r0, uint256 r1) = _real(hid, m);
        (uint256 t0, uint256 t1) = _poolOrder(m);
        assertGt(m.managerBalance0() + m.managerBalance1(), 0, "fees accrued");
        assertEq(r0, t0, "token0 equals totalUnderlying");
        assertEq(r1, t1, "token1 equals totalUnderlying");
        (uint256 i0, uint256 i1) = arrakis.idle(address(m));
        (uint256 l0, uint256 l1) = _held(address(m));
        assertEq(i0, l0, "leftovers are counted whole; the manager's cut comes off the fees");
        assertEq(i1, l1);
        uint256 mb0 = m.managerBalance0();
        assertGt(mb0, 0);
        assertEq(t0 - (r0 - mb0), mb0, "leftovers minus managerBalance0 would fall short by the manager's cut again");
    }

    function test_adapter_inverted_nativeByBalance() public {
        MockArrakisModule m = _module(nkey, true, true, 500_000);
        _two(m, 900, 300, 1e18, 1e18);
        assertEq(m.token1(), 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE, "vault token order is inverted");
        for (uint256 i; i < 6; i++) {
            _next(60);
            _swN(i % 2 == 0, -1e17);
        }
        (uint256 i0, uint256 i1) = arrakis.idle(address(m));
        assertEq(i0, address(m).balance, "native leftovers read by balance, in pool order");
        assertEq(i1, MockERC20(Currency.unwrap(currency1)).balanceOf(address(m)));
        (uint256 r0, uint256 r1) = _real(nid, m);
        (uint256 t0, uint256 t1) = _poolOrder(m);
        assertEq(r0, t0);
        assertEq(r1, t1);
    }

    function test_adapter_feeClaim_subtractsAccumulated_inCurrencyOrder() public {
        MockArrakisModule m = _module(hkey, true, true, 300_000);
        _two(m, 900, 300, 4e18, 2e18);
        _sw(hkey, true, -2e17);
        m.setFeeClaim(true, 7e15, 3e15);
        (uint256 i0, uint256 i1) = arrakis.idle(address(m));
        (uint256 l0, uint256 l1) = _held(address(m));
        assertEq(i0, l0 - 3e15, "token order fee1 is currency0 when inverted");
        assertEq(i1, l1 - 7e15);
        (uint256 r0, uint256 r1) = _real(hid, m);
        (uint256 t0, uint256 t1) = _poolOrder(m);
        assertEq(r0, t0);
        assertEq(r1, t1);
    }

    function test_adapter_enrolThroughHook_syncOpensRace_selfSwapFlagged() public {
        MockArrakisModule m = _module(hkey, false, true, 500_000);
        _two(m, 900, 300, 10e18, 5e18);
        uint256 seat = hook.enrol(hkey, address(m));
        assertEq(lens.seat(hid, seat).kept, 500_000);
        assertEq(lens.seat(hid, seat).nPos, 2);
        _next(HZN + 1);
        _two(m, 840, 240, 10e18, 5e18);
        hook.sync(address(m));
        assertEq(lens.race(hid, seat).flags & F_OPEN, F_OPEN, "a keeper's sync opens the race");
        assertEq(
            lens.race(hid, seat).flags & (F_UNSEASONED | Layout.F_UNPAID),
            F_UNSEASONED | Layout.F_UNPAID,
            "the first race after enrolment counts no gain, and nothing is ever paid on it"
        );
        _next(60);
        m.swapSelf(true, -1e15);
        assertEq(lens.race(hid, seat).flags & F_SELF, F_SELF, "the module's own swap is its own");
    }

    function _held(address m) internal view returns (uint256, uint256) {
        return (MockERC20(Currency.unwrap(currency0)).balanceOf(m), MockERC20(Currency.unwrap(currency1)).balanceOf(m));
    }

    function test_arrakisAdapterAcceptsOnlyFactoryModulesPointingBack() public {
        MockArrakisModule m = new MockArrakisModule(manager, hkey, false, true, 500_000);
        MockERC20(Currency.unwrap(currency0)).transfer(address(m), 1e24);
        MockERC20(Currency.unwrap(currency1)).transfer(address(m), 1e24);
        _two(m, 900, 300, 10e18, 5e18);
        assertFalse(arrakis.accepts(address(m)), "a module the Arrakis factory never deployed");
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.enrol(hkey, address(m));
        assertFalse(arrakis.accepts(address(vault)), "a contract without a meta vault");
        assertFalse(arrakis.accepts(address(0xBEEF)), "no code");
        arrakisFactory.add(address(m), true);
        assertTrue(arrakis.accepts(address(m)), "a public vault's module");
        hook.enrol(hkey, address(m));
        assertEq(lens.seat(hid, 1).owner, address(m));
    }
}
