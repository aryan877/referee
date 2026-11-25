// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract TwinTest is RefereeBase {
    using StateLibrary for IPoolManager;

    PoolKey[3] mk;
    PoolId[3] mid;

    function setUp() public {
        _boot();
        int24[3] memory sp = [int24(30), int24(20), int24(12)];
        for (uint256 j; j < 3; j++) {
            (mk[j], mid[j]) = initPool(currency0, currency1, IHooks(address(0)), 3000, sp[j], P0);
            _others(mk[j]);
        }
    }

    function _drive(uint256 n, string memory tag, uint256 mirrors) internal {
        for (uint256 i; i < n; i++) {
            _next(60);
            uint256 r = uint256(keccak256(abi.encode(tag, i)));
            int24 th = _tick(hid);
            bool z = i % 2 == 0;
            if (th < 200) z = false;
            if (th > 460) z = true;
            int256 amt = -int256(1e15 + r % 4e16);
            _sw(hkey, z, amt);
            for (uint256 j; j < 3; j++) {
                if ((mirrors >> j) & 1 != 0) _sw(mk[j], z, amt);
            }
            assertTrue(_tick(hid) > 120 && _tick(hid) < 540, "hooked pool left the region");
            for (uint256 j; j < 3; j++) {
                if ((mirrors >> j) & 1 != 0) assertTrue(_tick(mid[j]) > 120 && _tick(mid[j]) < 540, "mirror left");
            }
        }
    }

    function _mirrorTwin(uint256 m, uint256 i, Rg[2] memory twinSet) internal {
        RefereeLens.Race memory r = lens.race(hid, i);
        _lp(mk[m], twinSet[0].lo, twinSet[0].hi, uint128(r.twinL[0]), S_TWIN);
        if (r.nTwin > 1) _lp(mk[m], twinSet[1].lo, twinSet[1].hi, uint128(r.twinL[1]), S_TWIN);
    }

    function _mirrorFees(uint256 m, Rg[2] memory twinSet, uint256 nT) internal returns (uint256 f0, uint256 f1) {
        (f0, f1) = _collect(mk[m], twinSet[0].lo, twinSet[0].hi, S_TWIN);
        if (nT > 1) {
            (uint256 a, uint256 b) = _collect(mk[m], twinSet[1].lo, twinSet[1].hi, S_TWIN);
            f0 += a;
            f1 += b;
        }
    }

    function _checkValueMatch(uint256 i, Rg[2] memory twinSet) internal view {
        (uint160 s,,,) = manager.getSlot0(hid);
        RefereeLens.Race memory r = lens.race(hid, i);
        (uint256 a0, uint256 a1) = _amounts(s, twinSet[0].lo, twinSet[0].hi, uint128(r.twinL[0]));
        if (r.nTwin > 1) {
            (uint256 b0, uint256 b1) = _amounts(s, twinSet[1].lo, twinSet[1].hi, uint128(r.twinL[1]));
            a0 += b0;
            a1 += b1;
        }
        uint256 twinV = _value1(a0, a1, s);
        uint256 realV = _realValue(i, s);
        console2.log("  value at open: real holding, twin principal", realV, twinV);
        assertApproxEqRel(twinV, realV, 1e6, "twin value-matched to the real holding (1e-12)");
        assertEq(r.valueOpen, realV, "stored value at open");
    }

    function _realValue(uint256 i, uint160 s) internal view returns (uint256) {
        (uint256 r0, uint256 r1) = own[i].idle(address(own[i]));
        for (uint256 k; k < nr[i]; k++) {
            (uint256 q0, uint256 q1) = _amounts(s, cur[i][k].lo, cur[i][k].hi, cur[i][k].L);
            r0 += q0;
            r1 += q1;
        }
        return _value1(r0, r1, s);
    }

    function _checkReal(uint256 i, uint256 nSwaps) internal view {
        (uint256 h0, uint256 h1) = lens.realFees(hid, i);
        (uint256 p0, uint256 p1) = _ownerFees(i);
        console2.log("  real fees hook 0/1", h0, h1);
        console2.log("  real fees pool 0/1", p0, p1);
        assertLe(_absDiff(p0, h0), nSwaps * nr[i] + 1, "within 1 wei per swap per position (token0)");
        assertLe(_absDiff(p1, h1), nSwaps * nr[i] + 1, "within 1 wei per swap per position (token1)");
    }

    function _checkTwin(uint256 m, uint256 i, Rg[2] memory twinSet, uint256 nSwaps) internal {
        uint256 nT = lens.race(hid, i).nTwin;
        (uint256 m0, uint256 m1) = _mirrorFees(m, twinSet, nT);
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, i);
        (uint256 c0, uint256 c1) = lens.twinCons(hid, i);
        console2.log("  mirror LP fees 0/1", m0, m1);
        console2.log("  twin trade     0/1", t0, t1);
        console2.log("  twin cons      0/1", c0, c1);
        assertEq(t0, m0, "twin trade = mirror LP, token0, to the wei");
        assertEq(t1, m1, "twin trade = mirror LP, token1, to the wei");
        assertLe(c0 + c1, (m0 + m1) * 3 / 2, "cons within 1.5x trade");
        assertGe(c0 + c1 + 2 * nSwaps * nT, m0 + m1, "cons at least trade up to per-step floors");
        assertEq(_flags(i) & (F_THIN | F_APPROX | F_BLIND | F_SELF), 0, "no flag on a clean race");
    }

    function test_twin_oneRange_equalsMirrorLP_toTheWei() public {
        Rg[2] memory a = _one(-600, 600, 10e18);
        _place(0, a, 1, false);
        own[0].notifyHook();
        _raceOnce0();
        _move(0, _one(-180, 780, 8e18), 1, false);
        own[0].notifyHook();
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & F_OPEN, F_OPEN, "race opened in notify");
        assertEq(r.flags & F_UNSEASONED, 0, "seasoned twin");
        assertEq(r.nTwin, 1);
        _checkValueMatch(0, a);
        _mirrorTwin(0, 0, a);
        _drive(40, "one", 1);
        _checkTwin(0, 0, a, 40);
        _checkReal(0, 40);
    }

    function test_twin_twoRange_arrakisShape_equalsMirrorLP_toTheWei() public {
        Rg[2] memory a;
        a[0] = Rg(-1800, 1800, 6e18);
        a[1] = Rg(-660, 660, 9e18);
        _place(1, a, 2, false);
        hook.enrol(hkey, address(own[1]));
        _next(HZN + 1);
        Rg[2] memory b;
        b[0] = Rg(-1920, 1920, 6e18);
        b[1] = Rg(-240, 840, 7e18);
        _move(1, b, 2, false);
        hook.sync(address(own[1]));
        RefereeLens.Race memory r = lens.race(hid, 1);
        assertEq(r.flags & F_OPEN, F_OPEN, "race opened in sync");
        assertEq(r.nTwin, 2);
        _checkValueMatch(1, a);
        _mirrorTwin(1, 1, a);
        _drive(40, "two", 2);
        _checkTwin(1, 1, a, 40);
        _checkReal(1, 40);
    }

    function test_threeRaces_eachEqualsOwnMirror_toTheWei() public {
        Rg[2][3] memory a;
        a[0][0] = Rg(-600, 600, 10e18);
        a[1][0] = Rg(-1800, 1800, 6e18);
        a[1][1] = Rg(-660, 660, 9e18);
        a[2][0] = Rg(-2400, 2400, 5e18);
        a[2][1] = Rg(-720, 720, 8e18);
        uint256[3] memory n = [uint256(1), 2, 2];
        for (uint256 j; j < 3; j++) {
            _place(j, a[j], n[j], false);
        }
        own[0].notifyHook();
        hook.enrol(hkey, address(own[1]));
        hook.enrol(hkey, address(own[2]));
        _next(HZN + 1);
        Rg[2][3] memory b;
        b[0][0] = Rg(-180, 780, 8e18);
        b[1][0] = Rg(-1920, 1920, 6e18);
        b[1][1] = Rg(-240, 840, 7e18);
        b[2][0] = Rg(-2460, 2460, 5e18);
        b[2][1] = Rg(-300, 960, 6e18);
        for (uint256 j; j < 3; j++) {
            _move(j, b[j], n[j], false);
            _touch(j);
        }
        assertEq(_racing(), 7, "three racing bits");
        for (uint256 m; m < 3; m++) {
            for (uint256 j; j < 3; j++) {
                if (j == m) continue;
                for (uint256 k; k < n[j]; k++) {
                    _lp(mk[m], b[j][k].lo, b[j][k].hi, b[j][k].L, bytes32(uint256(100 + 10 * j + k)));
                }
            }
            _mirrorTwin(m, m, a[m]);
        }
        _drive(40, "three", 7);
        for (uint256 j; j < 3; j++) {
            console2.log("three races, owner", j);
            _checkTwin(j, j, a[j], 40);
            _checkReal(j, 40);
        }
    }

    function test_twin_crossingPush_thenNoise_withinBound() public {
        Rg[2] memory a = _one(-600, 600, 10e18);
        _place(0, a, 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-180, 780, 8e18), 1, false);
        own[0].notifyHook();
        _mirrorTwin(0, 0, a);
        _next(60);
        BalanceDelta d = swapRouter.swap(
            hkey,
            SwapParams({zeroForOne: true, amountSpecified: -1e30, sqrtPriceLimitX96: TickMath.getSqrtPriceAtTick(-300)}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        uint256 used = uint256(uint128(-d.amount0()));
        _sw(mk[0], true, -int256(used));
        assertTrue(_tick(hid) < -180, "hooked world crossed the owner's edge");
        assertTrue(_tick(mid[0]) > -600, "mirror world crossed nothing");
        assertEq(_flags(0) & F_APPROX, 0, "replayed exactly");
        (uint256 t0,) = lens.twinTrade(hid, 0);
        (uint256 m0, uint256 m1) = _mirrorFees(0, a, 1);
        console2.log("crossing push: mirror LP, twin trade (token0)", m0, t0);
        assertLe(_absDiff(t0, m0), 2, "crossing swap within 2 wei");
        assertEq(m1, 0);
        for (uint256 i; i < 40; i++) {
            _next(60);
            uint256 r = uint256(keccak256(abi.encode("vac", i)));
            int24 th = _tick(hid);
            bool z = i % 2 == 0;
            if (th < -420) z = false;
            if (th > -240) z = true;
            int256 amt = -int256(1e14 + r % 4e15);
            _sw(hkey, z, amt);
            _sw(mk[0], z, amt);
        }
        (uint256 t0b, uint256 t1b) = lens.twinTrade(hid, 0);
        (uint256 n0, uint256 n1) = _mirrorFees(0, a, 1);
        console2.log("40 swaps in the vacated range: mirror 0/1", n0, n1);
        console2.log("                               twin   0/1", t0b - t0, t1b);
        assertEq(t0b - t0, n0, "non-crossing swaps after the push: 0 wei");
        assertEq(t1b, n1);
    }

    function test_realFees_throughCrossings_equalPoolManager() public {
        Rg[2] memory a;
        a[0] = Rg(-1800, 1800, 6e18);
        a[1] = Rg(-660, 660, 9e18);
        _place(1, a, 2, false);
        hook.enrol(hkey, address(own[1]));
        _next(HZN + 1);
        Rg[2] memory b;
        b[0] = Rg(-1920, 1920, 6e18);
        b[1] = Rg(-240, 840, 7e18);
        _move(1, b, 2, false);
        hook.sync(address(own[1]));
        int24[6] memory path = [int24(-400), int24(900), int24(-1300), int24(1250), int24(-250), int24(300)];
        for (uint256 i; i < path.length; i++) {
            _next(60);
            _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(path[i]));
        }
        assertEq(_flags(1) & F_APPROX, 0, "every crossing replayed exactly");
        (uint256 h0, uint256 h1) = lens.realFees(hid, 1);
        (uint256 p0, uint256 p1) = _ownerFees(1);
        console2.log("crossing path, real fees hook 0/1", h0, h1);
        console2.log("crossing path, PoolManager    0/1", p0, p1);
        assertLe(_absDiff(p0, h0), 8 * path.length, "within 1 wei per step");
        assertLe(_absDiff(p1, h1), 8 * path.length, "within 1 wei per step");
    }

    function test_twin_repeatedCrossings_withinTwoWeiPerSwap() public {
        Rg[2] memory a = _one(-900, 900, 10e18);
        _place(0, a, 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-180, 360, 8e18), 1, false);
        own[0].notifyHook();
        _mirrorTwin(0, 0, a);
        uint256 n;
        for (uint256 i; i < 8; i++) {
            _next(60);
            int24 target = i % 2 == 0 ? int24(-420) : int24(600);
            BalanceDelta d = _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(target));
            bool z = target < 0;
            uint256 used = z ? uint256(uint128(-d.amount0())) : uint256(uint128(-d.amount1()));
            _sw(mk[0], z, -int256(used));
            assertTrue(_tick(mid[0]) > -900 && _tick(mid[0]) < 900, "mirror stays inside the twin");
            n++;
        }
        assertEq(_flags(0) & F_APPROX, 0);
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        (uint256 m0, uint256 m1) = _mirrorFees(0, a, 1);
        console2.log("repeated crossings: mirror 0/1", m0, m1);
        console2.log("                    twin   0/1", t0, t1);
        assertLe(_absDiff(t0, m0), 2 * n, "within 2 wei per crossing swap (token0)");
        assertLe(_absDiff(t1, m1), 2 * n, "within 2 wei per crossing swap (token1)");
    }
}
