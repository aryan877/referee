// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract FlashJit is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    IPoolManager public immutable pm;
    PoolKey internal key;

    constructor(IPoolManager m, PoolKey memory k) {
        pm = m;
        key = k;
    }

    function run(int24 lo, int24 hi, uint128 l, bool zfo) external {
        pm.unlock(abi.encode(lo, hi, l, zfo));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        (int24 lo, int24 hi, uint128 l, bool zfo) = abi.decode(raw, (int24, int24, uint128, bool));
        ModifyLiquidityParams memory p = ModifyLiquidityParams(lo, hi, int256(uint256(l)), bytes32(0));
        pm.modifyLiquidity(key, p, "");
        pm.swap(key, SwapParams(zfo, -1e9, zfo ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1), "");
        p.liquidityDelta = -int256(uint256(l));
        pm.modifyLiquidity(key, p, "");
        _square(key.currency0);
        _square(key.currency1);
        return "";
    }

    function _square(Currency c) internal {
        int256 d = pm.currencyDelta(address(this), c);
        if (d < 0) {
            pm.sync(c);
            MockERC20(Currency.unwrap(c)).transfer(address(pm), uint256(-d));
            pm.settle();
        } else if (d > 0) {
            pm.take(c, address(this), uint256(d));
        }
    }
}

contract SelfSwapsAndLeftOutFeesTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function _noise(uint256 n, uint256 dt, int256 amt) internal {
        for (uint256 i; i < n; i++) {
            _next(dt);
            _sw(hkey, i % 2 == 0, amt);
        }
    }

    function _settle0() internal returns (RefereeLens.Card memory c) {
        _at(lens.race(hid, 0).end + 1);
        hook.settle(address(own[0]));
        c = lens.card(address(own[0]), lens.cards(address(own[0])) - 1);
    }

    function test_selfSwap_leftOutOfBothArms() public {
        _seatAll(true, 2);
        _openRace(1, true);
        _noise(1, 12, -1e16);
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 1);
        (uint256 f0, uint256 f1) = lens.realFees(hid, 1);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 1);
        _next(12);
        own[1].swapSelf(false, -1e16);
        (uint256 t0b, uint256 t1b) = lens.twinTrade(hid, 1);
        (uint256 f0b, uint256 f1b) = lens.realFees(hid, 1);
        (uint256 x0b, uint256 x1b) = lens.excludedFees(hid, 1);
        assertEq(t0b + t1b, t0 + t1, "no twin credit on the owner's own swap");
        assertGt(f1b, f1);
        assertEq(x1b - x1, f1b - f1, "and its real fees are excluded at the close");
        assertEq(x0b + f0b, x0 + f0);
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 1);
        assertGt(l0 + l1, 0, "the twin's share of it is left out, counted toward the 5% rule");
    }

    function test_flashJit_dilutesOnlyItsOwnSwap() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 60, -1e16);
        FlashJit f = new FlashJit(manager, hkey);
        MockERC20(Currency.unwrap(currency0)).transfer(address(f), 1e30);
        MockERC20(Currency.unwrap(currency1)).transfer(address(f), 1e30);
        _next(12);
        f.run(0, 600, 500e18, true);
        assertEq(_racing(), 1, "the seat still races");
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        _noise(10, 1 hours, -3e16);
        (uint256 t0b, uint256 t1b) = lens.twinTrade(hid, 0);
        assertGt(t0b + t1b, t0 + t1, "every later swap is compared");
        RefereeLens.Card memory c = _settle0();
        assertEq(c.flags & F_THIN, 0);
        assertEq(_leftCredit(0), 0, "nothing is left out");
    }

    function test_valueInjectedMidRace_isNotInTheRace() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _noise(2, 60, -1e16);
        uint256 tl = lens.race(hid, 1).twinL[0];
        uint256 idle = _sl(Layout.seat(_baseSlot(), 1) + Layout.S_IDLE);
        MockERC20(Currency.unwrap(currency1)).transfer(address(own[1]), 5e18);
        hook.sync(address(own[1]));
        assertEq(lens.race(hid, 1).twinL[0], tl, "the twin stays");
        assertEq(
            _sl(Layout.seat(_baseSlot(), 1) + Layout.S_IDLE),
            idle,
            "and the snapshot: a donation cannot count as a gain"
        );
    }

    function test_idleDeployedIntoTheSameRange_isAMoveNotAFlow() public {
        _seatAll(false, 2);
        MockERC20(Currency.unwrap(currency0)).transfer(address(own[1]), 10e18);
        MockERC20(Currency.unwrap(currency1)).transfer(address(own[1]), 10e18);
        hook.sync(address(own[1]));
        _openRace(1, false);
        _noise(2, 60, -1e16);
        uint256 tl = lens.race(hid, 1).twinL[0];
        Rg memory r = cur[1][0];
        own[1].modify(r.lo, r.hi, int256(uint256(r.L / 10)), 0);
        _next(1);
        hook.sync(address(own[1]));
        assertEq(_flags(1) & F_BLIND, 0, "value-neutral");
        assertApproxEqRel(
            lens.race(hid, 1).twinL[0], tl, 1e9, "idle moved into the range is not new capital: the twin keeps its size"
        );
    }

    function test_aZeroValueHoldingOpensUnseasoned() public {
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _raceOnce0();
        _remove(0, false);
        (uint256 b0, uint256 b1) = _held0();
        own[0].setManagerBalances(b0, b1);
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](1);
        refs[0] = IRefereeSource.PositionRef(-180, 780, 0);
        own[0].setRanges(refs);
        own[0].notifyHook();
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.valueOpen, 0);
        assertEq(r.flags & F_UNSEASONED, F_UNSEASONED, "a race on nothing can never count a gain");
    }

    function _held0() internal view returns (uint256, uint256) {
        return (
            MockERC20(Currency.unwrap(currency0)).balanceOf(address(own[0])),
            MockERC20(Currency.unwrap(currency1)).balanceOf(address(own[0]))
        );
    }

    function test_excludedFeesAreOutOfTheRealArm() public {
        _seatAll(false, 1);
        _openRace(0, false);
        (uint256 i0, uint256 i1) = _held0();
        for (uint256 i; i < 12; i++) {
            _next(1 hours);
            own[0].swapSelf(i % 2 == 0, -3e16);
        }
        RefereeLens.Card memory c = _settle0();
        uint160 p = TickMath.getSqrtPriceAtTick(c.markTick);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        (uint256 f0, uint256 f1) = _ownerFees(0);
        Rg memory r = cur[0][0];
        (uint256 a0, uint256 a1) = _amounts(p, r.lo, r.hi, r.L);
        uint256 held = _value1(a0 + f0 + i0, a1 + f1 + i1, p);
        uint256 out = _value1(x0, x1, p);
        assertGt(out, 1e12, "a material share of the real fees was earned on the owner's own swaps");
        assertApproxEqAbs(c.realValue, held - out, 1e6, "the real arm is the holding less the excluded fees");
    }
}
