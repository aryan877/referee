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
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract FlashPin is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    IPoolManager public immutable pm;
    PoolKey internal key;

    constructor(IPoolManager m, PoolKey memory k) {
        pm = m;
        key = k;
    }

    function run(int24 lo, int24 hi, uint128 l, uint160 past, uint160 back) external {
        pm.unlock(abi.encode(lo, hi, l, past, back));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        (int24 lo, int24 hi, uint128 l, uint160 past, uint160 back) =
            abi.decode(raw, (int24, int24, uint128, uint160, uint160));
        ModifyLiquidityParams memory p = ModifyLiquidityParams(lo, hi, int256(uint256(l)), bytes32(0));
        pm.modifyLiquidity(key, p, "");
        pm.swap(key, SwapParams(false, -1e30, past), "");
        p.liquidityDelta = -int256(uint256(l));
        pm.modifyLiquidity(key, p, "");
        pm.swap(key, SwapParams(true, -1e30, back), "");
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

contract RaceEdgesTest is RefereeBase {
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

    function _settle(uint256 i) internal returns (RefereeLens.Card memory c) {
        _at(lens.race(hid, i).end + 1);
        hook.settle(address(own[i]));
        c = lens.card(address(own[i]), lens.cards(address(own[i])) - 1);
    }

    function _tw(uint256 i) internal view returns (uint256) {
        (uint256 a, uint256 b) = lens.twinTrade(hid, i);
        return a + b;
    }

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    function test_flashAddRemovedOutOfRange_cannotPinTheRace() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 60, -1e16);
        FlashPin f = new FlashPin(manager, hkey);
        MockERC20(Currency.unwrap(currency0)).transfer(address(f), 1e30);
        MockERC20(Currency.unwrap(currency1)).transfer(address(f), 1e30);
        (uint160 s,,,) = manager.getSlot0(hid);
        int24 lo = (_tick(hid) / SP) * SP;
        _next(12);
        f.run(lo, lo + SP, 500e18, _sq(lo + SP) + 1, s);
        uint256 t = _tw(0);
        _noise(10, 1 hours, -3e16);
        assertGt(_tw(0), t, "every later swap is still compared");
        RefereeLens.Card memory c = _settle(0);
        assertEq(_leftCredit(0), 0, "nothing left out after the flash");
        assertEq(c.flags & F_THIN, 0);
    }

    function test_persistentAdd_laterSwapsStillCompared() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _noise(2, 60, -1e16);
        _lp(hkey, minU, maxU, 14e18, bytes32(uint256(71)));
        _noise(1, 60, -1e16);
        uint256 t = _tw(0);
        _noise(10, 1 hours, -3e16);
        assertGt(_tw(0), t, "the twin keeps earning its share of the real liquidity");
        RefereeLens.Card memory c = _settle(0);
        assertEq(c.flags & F_THIN, 0);
        assertEq(_leftCredit(0), 0);
    }

    uint256 dAff;

    function _affiliateWorld(bool squat) internal returns (uint256 consV, int256 cons, uint256 affV) {
        _seatAll(false, 1);
        _swTo(hkey, hid, _sq(-400));
        _next(60);
        _openRace(0, false);
        if (squat) _lp(hkey, -600, -180, 10e18, bytes32(uint256(72)));
        for (uint256 i; i < 12; i++) {
            _next(1 hours);
            _sw(hkey, true, -2e17);
            _swTo(hkey, hid, _sq(-400));
        }
        uint160 p = _sq(-400);
        (uint256 c0, uint256 c1) = lens.twinCons(hid, 0);
        consV = _value1(c0, c1, p);
        if (squat) {
            (uint256 a0, uint256 a1) = _posFees(hid, address(modifyLiquidityNoChecks), -600, -180, bytes32(uint256(72)));
            affV = _value1(a0, a1, p);
        }
        (uint256 r0, uint256 r1) = lens.realFees(hid, 0);
        assertEq(r0 + r1, 0, "the vault's range is out of the region: the depositors' fees are untouched");
        RefereeLens.Card memory k = _settle(0);
        cons = k.cons;
        dAff = k.realValue;
    }

    function test_affiliateInTheTwinsRange_payGainUnderAFifthOfItsOwnFees() public {
        uint256 snap = vm.snapshotState();
        (uint256 twA, int256 cA,) = _affiliateWorld(false);
        vm.revertToStateAndDelete(snap);
        (uint256 twB, int256 cB, uint256 e) = _affiliateWorld(true);
        assertLt(twB, twA, "the affiliate dilutes the twin's conservative credit");
        uint256 r = twA - twB;
        assertGt(e, 0);
        assertLt(r, e / 2, "R / E = Lk / Lo, under one half while the cap does not bind");
        uint256 rf = FullMath.mulDiv(r, 1e18, dAff);
        assertApproxEqAbs(uint256(cB - cA), rf, rf / 50 + 10, "the score rises by that fall, as a fraction");
        assertLt(uint256(cB - cA) / 5, FullMath.mulDiv(e, 1e18, dAff) / 10, "pay gain under a tenth of its own fees");
    }

    function _approxWorld() internal returns (uint256 paid) {
        _lpd(hkey, minU, maxU, -20e18, S_FULL);
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _lp(hkey, minU, maxU, 1e15, bytes32(uint256(73)));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-180, 780, 10e18), 1, false);
        own[0].notifyHook();
        _next(12);
        _swTo(hkey, hid, _sq(200));
        _lp(hkey, -120, -60, 1e9, bytes32(uint256(74)));
        _lp(hkey, 0, 60, 1e9, bytes32(uint256(75)));
        _lp(hkey, 120, 180, 1e9, bytes32(uint256(76)));
        _next(12);
        BalanceDelta d = _swTo(hkey, hid, _sq(-360));
        paid = uint256(uint128(-d.amount0())) * 3000 / 1e6;
        _next(12);
        d = _swTo(hkey, hid, _sq(200));
        paid += uint256(uint128(-d.amount1())) * 3000 / 1e6;
    }

    function test_approximateRemainder_cappedByWhatTheSwapPaid() public {
        uint256 paid = _approxWorld();
        assertEq(_flags(0) & F_APPROX, F_APPROX);
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 0);
        assertLe(l0 + l1, paid + 4, "the left-out twin credit cannot exceed the fees the swaps paid");
    }

    function test_aStepAcrossAVirtualTwinBoundary_usesEachSidesLiquidity() public {
        Rg[2] memory a;
        a[0] = Rg(-120, 0, 3e18);
        a[1] = Rg(0, 120, 3e18);
        _place(0, a, 2, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _swTo(hkey, hid, _sq(-50));
        Rg[2] memory b;
        b[0] = Rg(600, 900, 3e18);
        b[1] = Rg(900, 1140, 3e18);
        _move(0, b, 2, false);
        own[0].notifyHook();
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.nTwin, 2);
        _next(12);
        (, uint256 g0) = manager.getFeeGrowthGlobals(hid);
        uint256 liq = manager.getLiquidity(hid);
        (uint160 sA,,,) = manager.getSlot0(hid);
        _swTo(hkey, hid, _sq(50));
        (, uint256 g1) = manager.getFeeGrowthGlobals(hid);
        (uint160 sB,,,) = manager.getSlot0(hid);
        uint256 fee = FullMath.mulDiv(g1 - g0, liq, Q128);
        uint256 x0 = FullMath.mulDiv(fee, _sq(0) - sA, sB - sA);
        uint256 want =
            FullMath.mulDiv(x0, r.twinL[0], liq + r.twinL[0]) + FullMath.mulDiv(fee - x0, r.twinL[1], liq + r.twinL[1]);
        (, uint256 t1) = lens.twinTrade(hid, 0);
        assertApproxEqAbs(t1, want, 4, "each twin range is credited against the liquidity on its own side of 0");
    }

    function test_freezeAndCloseAgreeAfterAChangeSeenInASwap() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _noise(2, 60, -1e16);
        _move(1, _one(-300, 960, 9e18), 1, true);
        _noise(1, 60, -1e16);
        RefereeLens.Race memory r = lens.race(hid, 1);
        _at(r.end + 1);
        uint256 snap = vm.snapshotState();
        _sw(hkey, true, -1e9);
        hook.settle(address(own[1]));
        uint256 frozen = lens.card(address(own[1]), 0).realValue;
        vm.revertToStateAndDelete(snap);
        hook.settle(address(own[1]));
        uint256 closed = lens.card(address(own[1]), 0).realValue;
        assertApproxEqRel(frozen, closed, 1e9, "whoever acts first after H, the verdict is the same");
    }

    function test_oneRangeIdleDeployedSeenInASwap_growsNothing() public {
        _seatAll(false, 2);
        MockERC20(Currency.unwrap(currency0)).transfer(address(own[1]), 10e18);
        MockERC20(Currency.unwrap(currency1)).transfer(address(own[1]), 10e18);
        hook.sync(address(own[1]));
        _openRace(1, false);
        _noise(2, 60, -1e16);
        uint256 tl = lens.race(hid, 1).twinL[0];
        Rg memory g = cur[1][0];
        own[1].modify(g.lo, g.hi, int256(uint256(g.L * 3 / 100)), 0);
        _noise(1, 60, -1e16);
        assertEq(lens.race(hid, 1).twinL[0], tl, "a swap never scales a twin");
        assertEq(
            _flags(1) & Layout.F_HELD, 0, "one range growing is a proportional change: the same path as the vault's"
        );
        _next(12);
        hook.sync(address(own[1]));
        assertEq(lens.race(hid, 1).twinL[0], tl, "idle moved into the range does not grow the twin");
        assertEq(lens.seat(hid, 1).liquidity[0], g.L, "nor the snapshot");
    }

    function test_anOutsideOwnersWin_addsToItsOwnSeries_unpaid() public {
        _place(1, _one(-660, 660, 9e18), 1, true);
        hook.enrol(hkey, address(own[1]));
        _next(HZN + 1);
        _move(1, _one(1200, 2400, 9e18), 1, true);
        hook.sync(address(own[1]));
        _settle(1);
        (int256 cum0,) = lens.series(address(own[1]));
        _move(1, _one(-600, 1200, 9e18), 1, true);
        hook.sync(address(own[1]));
        _noise(24, 1 hours, -5e16);
        RefereeLens.Card memory c = _settle(1);
        assertEq(c.verdict, Layout.WIN);
        assertEq(c.flags & Layout.F_UNPAID, Layout.F_UNPAID, "scored, never paid");
        assertEq(c.flags & Layout.GAIN_BLOCK, 0);
        (int256 cum1,) = lens.series(address(own[1]));
        assertGt(cum1, cum0, "the capped gain is on the owner's own record");
        assertLe(cum1 - cum0, c.cons);
    }

    function test_aNewBlockWithTheSameTimestamp_isObserved() public {
        _noise(1, 12, -1e16);
        uint256 idx = lens.header(hid).ringIdx;
        vm.roll(_bn() + 1);
        _sw(hkey, true, -1e16);
        assertEq(
            lens.header(hid).ringIdx,
            (idx + 1) & (Layout.RING - 1),
            "a block sharing its parent's timestamp is observed"
        );
        (uint256 bn,,,) = lens.ringAt(hid, (idx + 1) & (Layout.RING - 1));
        assertEq(bn, _bn());
    }

    function test_enrolUnderTwoPercentAfterAPush_isRefused() public {
        _noise(1, 12, -1e16);
        _next(12);
        _sw(hkey, true, -1e9);
        _place(1, _one(600, 1800, 1.2e18), 1, false);
        _swTo(hkey, hid, _sq(1500));
        vm.expectRevert();
        hook.enrol(hkey, address(own[1]));
    }

    function test_freezeAndCloseAgreeAfterAnUnsyncedFlow() public {
        _seatAll(false, 2);
        _openRace(1, false);
        _noise(2, 60, -1e16);
        Rg memory g = cur[1][0];
        own[1].modify(g.lo, g.hi, -int256(uint256(g.L * 3 / 10)), 0);
        _noise(1, 60, -1e16);
        _at(lens.race(hid, 1).end + 1);
        uint256 snap = vm.snapshotState();
        _sw(hkey, true, -1e9);
        hook.settle(address(own[1]));
        uint256 frozen = lens.card(address(own[1]), 0).realValue;
        vm.revertToStateAndDelete(snap);
        hook.settle(address(own[1]));
        assertEq(lens.card(address(own[1]), 0).realValue, frozen, "an unsynced exit is read the same way by both");
    }
}
