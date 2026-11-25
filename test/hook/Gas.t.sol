// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {MockOwner} from "../mocks/MockOwner.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";

contract GasTest is RefereeBase {
    using StateLibrary for IPoolManager;

    uint256 worst;

    function setUp() public {
        _boot();
    }

    function _g(PoolKey memory k, bool z, int256 a) internal returns (uint256) {
        swap(k, z, a, "");
        return vm.lastCallGas().gasTotalUsed;
    }

    function _gTo(PoolKey memory k, PoolId id, int24 t) internal returns (uint256) {
        (uint160 c,,,) = manager.getSlot0(id);
        uint160 target = TickMath.getSqrtPriceAtTick(t);
        swapRouter.swap(
            k,
            SwapParams({zeroForOne: target < c, amountSpecified: -1e30, sqrtPriceLimitX96: target}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        return vm.lastCallGas().gasTotalUsed;
    }

    function _note(uint256 over) internal {
        if (over > worst) worst = over;
        assertLe(over, lens.maxSwapOverhead(), "overhead above the published bound");
    }

    function _rows(string memory label) internal {
        uint256 n = vm.envOr("GAS_BLOCKS", uint256(6));
        uint256 hf;
        uint256 hl;
        uint256 bf;
        uint256 bl;
        for (uint256 i; i < n; i++) {
            _next(12);
            bool z = i % 2 == 0;
            hf += _g(hkey, z, -1e16);
            bf += _g(bkey, z, -1e16);
            hl += _g(hkey, !z, -1e16);
            bl += _g(bkey, !z, -1e16);
        }
        (hf, hl, bf, bl) = (hf / n, hl / n, bf / n, bl / n);
        assertEq(_tick(hid), _tick(bid), "pools identical");
        console2.log(label);
        console2.log("   hookless first / later", bf, bl);
        console2.log("   OVERHEAD first / later", hf - bf, hl - bl);
        _note(hf - bf);
        _note(hl - bl);
    }

    function _initBelow(uint256 k) internal view returns (int24 t) {
        int24 c = _tick(hid);
        t = c - ((c % SP) + SP) % SP;
        uint256 found;
        for (uint256 i; i < 200; i++) {
            (uint128 g,) = manager.getTickLiquidity(hid, t);
            if (g > 0 && t <= c) {
                found++;
                if (found == k) return t;
            }
            t -= SP;
        }
        revert("no tick");
    }

    function _crossPair(uint256 k, int24 start) internal {
        int24 tk = _initBelow(k);
        _next(12);
        uint256 h = _gTo(hkey, hid, tk - 30);
        uint256 b = _gTo(bkey, bid, tk - 30);
        console2.log("   cross down, n, OVERHEAD", k, h - b);
        _note(h - b);
        _next(12);
        h = _gTo(hkey, hid, start);
        b = _gTo(bkey, bid, start);
        console2.log("   cross up,   n, OVERHEAD", k, h - b);
        _note(h - b);
        assertEq(_tick(hid), _tick(bid), "pools identical");
    }

    function _crossRows(string memory label) internal {
        int24 start = _tick(hid);
        console2.log(label);
        _crossPair(1, start);
        _crossPair(3, start);
        _crossPair(4, start);
        for (uint256 j; j < 3; j++) {
            assertEq(_flags(j) & F_APPROX, 0, "replay exact through 4 crossings");
        }
    }

    function test_gas_noOwnerPositions() public {
        _next(HZN + 1);
        _rows("hook, seat 0 without positions, no race");
        console2.log("crossing, no race");
        _crossPair(1, _tick(hid));
        console2.log("worst overhead in this test", worst);
    }

    function _suite(bool two) internal {
        string memory tag = two ? "[2 ranges]" : "[1 range]";
        _seatAll(two, 3);
        _rows(string.concat(tag, " 3 owners enrolled, 0 races"));
        _crossRows(string.concat(tag, " crossing, 0 races"));
        _next(12);
        _openRace(0, two);
        _rows(string.concat(tag, " 1 race"));
        _crossRows(string.concat(tag, " crossing, 1 race"));
        _next(12);
        _openRace(1, two);
        _rows(string.concat(tag, " 2 races"));
        _crossRows(string.concat(tag, " crossing, 2 races"));
        _next(12);
        _openRace(2, two);
        assertEq(_racing(), 7);
        _rows(string.concat(tag, " 3 races"));
        _crossRows(string.concat(tag, " crossing, 3 races"));
        console2.log("worst overhead in this test", worst);
    }

    function test_gas_oneRange() public {
        _suite(false);
    }

    function test_gas_twoRange() public {
        _suite(true);
    }

    function test_gas_oneOffs() public {
        _seatAll(false, 3);
        for (uint256 j; j < 3; j++) {
            _openRace(j, false);
        }
        uint256 end = lens.race(hid, 0).end;
        _at(end - 4 hours + 1);
        uint256 h = _g(hkey, true, -1e16);
        uint256 b = _g(bkey, true, -1e16);
        console2.log("4-hour latch, 3 races, OVERHEAD", h - b);
        _note(h - b);
        _at(end - 30 minutes + 1);
        h = _g(hkey, false, -1e16);
        b = _g(bkey, false, -1e16);
        console2.log("mark-start latch, 3 races, OVERHEAD", h - b);
        _note(h - b);
        own[0].modify(-180, 780, 3e18, 0);
        _lp(bkey, -180, 780, 3e18, _bsalt(0, cur[0][0]));
        _next(12);
        h = _g(hkey, true, -1e16);
        b = _g(bkey, true, -1e16);
        console2.log("flow rescale seen in a swap, OVERHEAD", h - b);
        _note(h - b);
        _at(end + 1);
        h = _g(hkey, false, -1e16);
        b = _g(bkey, false, -1e16);
        console2.log("freeze at H, 3 races, OVERHEAD", h - b);
        _note(h - b);
        _next(12);
        h = _g(hkey, true, -1e16);
        b = _g(bkey, true, -1e16);
        console2.log("after all froze, OVERHEAD", h - b);
        _note(h - b);
    }

    function _dust() internal {
        for (int24 t = -960; t <= 120; t += 60) {
            _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(1000 + t))));
            _lp(bkey, t, t + 60, 1e15, bytes32(uint256(int256(1000 + t))));
        }
    }

    function _changeAll(uint256 from) internal {
        for (uint256 j = from; j < 3; j++) {
            for (uint256 k; k < 2; k++) {
                Rg memory g = cur[j][k];
                own[j].modify(g.lo, g.hi, int256(uint256(g.L * 3 / 10)), 0);
                _lp(bkey, g.lo, g.hi, g.L * 3 / 10, _bsalt(j, g));
            }
        }
    }

    function _capped(int24 t) internal returns (uint256 over) {
        uint256 b = _gTo(bkey, bid, t);
        uint160 target = TickMath.getSqrtPriceAtTick(t);
        swapRouter.swap{gas: b + lens.maxSwapOverhead()}(
            hkey,
            SwapParams({zeroForOne: true, amountSpecified: -1e30, sqrtPriceLimitX96: target}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        over = vm.lastCallGas().gasTotalUsed - b;
        assertEq(_tick(hid), _tick(bid), "the capped swap went through and matched");
    }

    function test_gas_worstCombined() public {
        _seatAll(true, 3);
        for (uint256 j; j < 3; j++) {
            _openRace(j, true);
        }
        _at(lens.race(hid, 0).end - 4 hours + 1);
        _changeAll(0);
        int24 tk = _initBelow(4);
        uint256 h = _gTo(hkey, hid, tk - 30);
        uint256 b = _gTo(bkey, bid, tk - 30);
        console2.log("worst exact: 3 two-range races, latches, three scaled seats, 4 crossings", h - b);
        assertEq(_tick(hid), _tick(bid));
        assertEq(_flags(0) & (F_APPROX | F_BLIND), 0);
        assertEq(_flags(1) & Layout.F_HELD, 0);
        _note(h - b);
    }

    function test_gas_worstCombined_pastReplayCap() public {
        _dust();
        _seatAll(true, 3);
        for (uint256 j; j < 3; j++) {
            _openRace(j, true);
        }
        _at(lens.race(hid, 0).end - 4 hours + 1);
        _changeAll(0);
        uint256 o = _capped(-1000);
        console2.log("past the replay cap: same one-offs, APPROX on 3 seats, OVERHEAD", o);
        assertEq(_flags(0) & F_APPROX, F_APPROX);
        _note(o);
    }

    function _besideALapse(uint256 end) internal {
        _dust();
        _seatAll(true, 3);
        _openRace(1, true);
        _openRace(2, true);
        own[0].armHook(-600, 600, false, _bn() + 1);
        _at(end == 0 ? lens.race(hid, 1).end - 1 : lens.race(hid, 1).end + 1);
    }

    function test_gas_worstCombined_lapseOpensInTheSwap_twoFreezes() public {
        _besideALapse(1);
        _changeAll(0);
        uint256 o = _capped(-1000);
        console2.log("lapse opened in the swap, two freezes, a scaled seat, APPROX, OVERHEAD", o);
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & (F_OPEN | F_LAPSE), F_OPEN | F_LAPSE, "the swap opened the lapse race");
        _note(o);
    }

    function test_gas_worstCombined_everythingAtOnce() public {
        _besideALapse(0);
        _changeAll(0);
        uint256 o = _capped(-1000);
        console2.log("everything: the lapse, the checkpoint, 4 latches, three scaled seats, APPROX", o);
        assertEq(_flags(0) & (F_OPEN | F_LAPSE), F_OPEN | F_LAPSE);
        _note(o);
    }

    function _shapeChange(uint256 from) internal {
        for (uint256 j = from; j < 3; j++) {
            Rg memory g = cur[j][0];
            own[j].modify(g.lo, g.hi, int256(uint256(g.L / 2)), 0);
            _lp(bkey, g.lo, g.hi, g.L / 2, _bsalt(j, g));
        }
    }

    function test_twoHeldShapeChanges_withEverythingElse_runsAtTheBound() public {
        _besideALapse(0);
        _shapeChange(1);
        uint256 o = _capped(-1000);
        console2.log("lapse, the checkpoint, 4 latches, 2 held shape changes, APPROX, OVERHEAD", o);
        assertEq(_flags(0) & (F_OPEN | F_LAPSE), F_OPEN | F_LAPSE);
        assertEq(_flags(1) & Layout.F_HELD, Layout.F_HELD);
        _note(o);
    }

    function test_twoHeldShapeChanges_exactReplay_runsAtTheBound() public {
        _wideRaces();
        _at(lens.race(hid, 0).end - 4 hours + 1);
        _changeAll(0);
        _shapeChange(1);
        uint256 o = _capped(-76_000);
        console2.log("worst exact: a scaled seat, two held seats, latches, 8 steps x 3 seats", o);
        assertEq(_flags(1) & Layout.F_HELD, Layout.F_HELD);
        _note(o);
    }

    function _wide(uint256 j) internal view returns (Rg[2] memory r) {
        uint128 l = uint128(5e18 + 1e18 * j);
        r[0] = Rg(-90_000, 90_000, l);
        r[1] = Rg(-60_000, 60_000, 2 * l);
    }

    function _wideRaces() internal {
        for (uint256 j; j < 3; j++) {
            _place(j, _wide(j), 2, true);
        }
        own[0].notifyHook();
        hook.enrol(hkey, address(own[1]));
        hook.enrol(hkey, address(own[2]));
        _next(HZN + 1);
        for (uint256 j; j < 3; j++) {
            Rg[2] memory r = _wide(j);
            r[1] = Rg(-30_000, 30_000, r[1].L);
            _move(j, r, 2, true);
            _touch(j);
        }
    }

    function test_eightStepsThreeSeatsTwoTwinRanges_fitTheBound() public {
        _wideRaces();
        _next(12);
        uint256 snap = vm.snapshotState();
        uint256 h = _gTo(hkey, hid, -76_000);
        uint256 b = _gTo(bkey, bid, -76_000);
        console2.log("exact replay, 8 steps x 3 seats x 2 twin ranges, OVERHEAD", h - b);
        assertEq(_tick(hid), _tick(bid));
        for (uint256 j; j < 3; j++) {
            assertEq(_flags(j) & F_APPROX, 0, "the replay stayed exact over two initialized ticks and six word edges");
        }
        _note(h - b);
        vm.revertToStateAndDelete(snap);
        _gTo(hkey, hid, -77_000);
        assertEq(_flags(0) & F_APPROX, F_APPROX, "one word edge further is past the eighth step");
    }

    function test_theWorstExactReplay_withTheOneOffs_runsAtTheBound() public {
        for (uint256 j; j < 3; j++) {
            _place(j, _wide(j), 2, true);
        }
        own[0].notifyHook();
        hook.enrol(hkey, address(own[1]));
        hook.enrol(hkey, address(own[2]));
        _next(HZN + 1);
        for (uint256 j = 1; j < 3; j++) {
            Rg[2] memory w = _wide(j);
            w[1] = Rg(-30_000, 30_000, w[1].L);
            _move(j, w, 2, true);
            _touch(j);
        }
        own[0].armHook(-600, 600, false, _bn() + 1);
        _at(lens.race(hid, 1).end - 1);
        for (uint256 j; j < 3; j++) {
            Rg[2] memory r = cur[j];
            own[j].modify(r[0].lo, r[0].hi, int256(uint256(r[0].L * 3 / 10)), 0);
            own[j].modify(r[1].lo, r[1].hi, int256(uint256(r[1].L * 3 / 10)), 0);
            _lp(bkey, r[0].lo, r[0].hi, r[0].L * 3 / 10, _bsalt(j, r[0]));
            _lp(bkey, r[1].lo, r[1].hi, r[1].L * 3 / 10, _bsalt(j, r[1]));
        }
        uint256 o = _capped(-76_000);
        console2.log("worst exact: the lapse, the checkpoint, 4 latches, 8 steps x 3 seats", o);
        assertEq(_flags(0) & (F_OPEN | F_LAPSE), F_OPEN | F_LAPSE);
        _note(o);
    }

    function test_theWorstExactReplay_withAFlowAndTheLatches_runsAtTheBound() public {
        _wideRaces();
        _at(lens.race(hid, 0).end - 4 hours + 1);
        _changeAll(0);
        uint256 o = _capped(-76_000);
        console2.log("worst exact: three scaled seats, latches, 8 steps x 3 seats", o);
        assertEq(_flags(0) & (F_APPROX | F_BLIND), 0);
        assertEq(_flags(1) & Layout.F_HELD, 0);
        _note(o);
    }

    function test_aRumpSeenInASwap_withEverythingElse_runsAtTheBound() public {
        _dust();
        _seatAll(true, 3);
        for (uint256 j; j < 3; j++) {
            _openRace(j, true);
        }
        _at(lens.race(hid, 0).end - 4 hours + 1);
        _changeAll(1);
        for (uint256 k; k < 2; k++) {
            Rg memory g = cur[0][k];
            own[0].modify(g.lo, g.hi, -int256(uint256(g.L)) + 1e6, 0);
            _lpd(bkey, g.lo, g.hi, -int256(uint256(g.L)) + 1e6, _bsalt(0, g));
        }
        uint256 o = _capped(-1000);
        console2.log("a rump seen in a swap, two latches, two more scaled seats, APPROX, OVERHEAD", o);
        assertEq(_flags(0) & F_BLIND, 0);
        _note(o);
    }

    function test_gasCap_everySwapFitsPublishedBound() public {
        _seatAll(true, 3);
        for (uint256 j; j < 3; j++) {
            _openRace(j, true);
        }
        for (uint256 i; i < 6; i++) {
            _next(12);
            bool z = i % 2 == 0;
            uint256 base = _g(bkey, z, -1e16);
            uint256 cap = base + lens.maxSwapOverhead();
            PoolSwapTest.TestSettings memory ts = PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false});
            swapRouter.swap{gas: cap}(
                hkey, SwapParams(z, -1e16, z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1), ts, ""
            );
        }
    }

    /// A tail through `n` initialized ticks below the opening price, all inside the three races' ranges: adjacent dust
    /// whose liquidity nets to zero at each tick (`cut` false), or positions reaching down to -3000 whose liquidity
    /// doubles from 2^-14 of the pool's at each tick (`cut` true), so every tick cuts a piece for every seat until the
    /// cuts run out.
    function _longTail(uint256 n, bool cut) internal returns (uint256) {
        _seatAll(true, 3);
        for (uint256 j; j < 3; j++) {
            _openRace(j, true);
        }
        uint128 add = uint128(manager.getLiquidity(hid) >> 14);
        for (uint256 i; i < n; i++) {
            int24 t = -int24(int256(60 * (i + 1)));
            if (cut) {
                _lp(hkey, -3000, t, add, bytes32(uint256(7000 + i)));
                _lp(bkey, -3000, t, add, bytes32(uint256(7000 + i)));
                add *= 2;
            } else {
                _lp(hkey, t, t + 60, 1e15, bytes32(uint256(7000 + i)));
                _lp(bkey, t, t + 60, 1e15, bytes32(uint256(7000 + i)));
            }
        }
        _next(12);
        int24 to = -int24(int256(60 * (n + 1))) - 30;
        uint256 h = _gTo(hkey, hid, to);
        uint256 b = _gTo(bkey, bid, to);
        assertEq(_tick(hid), _tick(bid), "pools identical");
        assertEq(_flags(0) & F_APPROX, F_APPROX, "the swap ends in a tail");
        return h - b;
    }

    function test_gas_aLongTail_growsWithTheTicksItCrosses() public {
        uint256[3] memory ns = [uint256(10), 20, 30];
        uint256[3][2] memory o;
        for (uint256 c; c < 2; c++) {
            for (uint256 k; k < 3; k++) {
                uint256 s = vm.snapshotState();
                o[c][k] = _longTail(ns[k], c == 1);
                vm.revertToStateAndDelete(s);
                console2.log(
                    c == 1 ? "a tail cutting at every tick, ticks, OVERHEAD" : "a dust tail, ticks, OVERHEAD",
                    ns[k],
                    o[c][k]
                );
                assertLe(
                    o[c][k], lens.maxSwapOverhead() + ns[k] * lens.tailTickOverhead(), "within the published bound"
                );
            }
            console2.log("   per tick from 10 to 30 ticks", (o[c][2] - o[c][0]) / 20);
        }
    }

    function test_gas_calls() public {
        MockOwner v = _newOwner();
        v.setConfig(address(0xC0DE), HZN, MW);
        v.setKey(PoolKey(currency0, currency1, 500, SP, IHooks(address(hook))));
        v.launch(P0);
        console2.log("launch: initialize with afterInitialize pre-writes", vm.lastCallGas().gasTotalUsed);
        _place(0, _initial(true)[0], 2, false);
        own[0].notifyHook();
        uint256 g = vm.lastCallGas().gasTotalUsed;
        console2.log("notify, first snapshot (two positions)", g);
        _place(1, _initial(true)[1], 2, false);
        hook.enrol(hkey, address(own[1]));
        console2.log("enrol (adapter, two ranges)", vm.lastCallGas().gasTotalUsed);
        _next(HZN + 1);
        _move(0, _moved(true)[0], 2, false);
        own[0].notifyHook();
        console2.log("notify opening a race (two ranges)", vm.lastCallGas().gasTotalUsed);
        _move(1, _moved(true)[1], 2, false);
        hook.sync(address(own[1]));
        console2.log("sync opening a race (adapter, two ranges)", vm.lastCallGas().gasTotalUsed);
        hook.sync(address(own[1]));
        console2.log("sync, no change, mid-race", vm.lastCallGas().gasTotalUsed);
        _next(HZN);
        hook.settle(address(own[0]));
        console2.log("settle (vault, owner and curator series)", vm.lastCallGas().gasTotalUsed);
        hook.settle(address(own[1]));
        console2.log("settle (adapter owner)", vm.lastCallGas().gasTotalUsed);
    }
}
