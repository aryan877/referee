// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {CreditMath} from "../../src/libraries/CreditMath.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

/// The real arm takes a crossing swap's fee from each range's fee growth inside, read before and after the swap.
contract FeeGrowthInsideTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    /// The helper against v4's own `getFeeGrowthInside`, both tokens, at the pool's current tick.
    function _matches(int24 lo, int24 hi) internal view {
        (, int24 tick,,) = manager.getSlot0(hid);
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(hid);
        (uint256 l0, uint256 l1) = manager.getTickFeeGrowthOutside(hid, lo);
        (uint256 h0, uint256 h1) = manager.getTickFeeGrowthOutside(hid, hi);
        (uint256 i0, uint256 i1) = manager.getFeeGrowthInside(hid, lo, hi);
        assertEq(CreditMath.growthInside(tick, lo, hi, l0, h0, g0), i0, "token0 growth inside");
        assertEq(CreditMath.growthInside(tick, lo, hi, l1, h1, g1), i1, "token1 growth inside");
    }

    /// An LP that is not watched holds [lo, hi]; a swap to `to`; the growth inside before and after, times its
    /// liquidity, is what a poke of the position pays out, to the wei.
    function _swapAndPoke(int24 lo, int24 hi, uint128 l, uint160 to) internal {
        (uint256 a0, uint256 a1) = manager.getFeeGrowthInside(hid, lo, hi);
        _next(12);
        _swTo(hkey, hid, to);
        _matches(lo, hi);
        (uint256 b0, uint256 b1) = manager.getFeeGrowthInside(hid, lo, hi);
        BalanceDelta d = own[2].modify(lo, hi, 0, 0);
        unchecked {
            assertEq(uint256(int256(d.amount0())), FullMath.mulDiv(b0 - a0, l, 1 << 128), "token0 fee paid out");
            assertEq(uint256(int256(d.amount1())), FullMath.mulDiv(b1 - a1, l, 1 << 128), "token1 fee paid out");
        }
    }

    function _range() internal returns (int24 lo, int24 hi, uint128 l) {
        (lo, hi, l) = (-600, 600, 7e18);
        own[2].modify(lo, hi, int256(uint256(l)), 0);
        _lp(hkey, -1200, -540, 3e18, bytes32(uint256(31)));
        _lp(hkey, 540, 1200, 3e18, bytes32(uint256(32)));
    }

    /// Swaps that cross the range's edges in both directions, from inside, from below and from above.
    function test_growthInside_acrossCrossingsBothWays() public {
        (int24 lo, int24 hi, uint128 l) = _range();
        _matches(lo, hi);
        int24[8] memory to = [int24(900), -900, 0, 1500, -1500, 300, -300, 750];
        for (uint256 i; i < to.length; i++) {
            _swapAndPoke(lo, hi, l, _sq(to[i]) + 7);
        }
    }

    /// Swaps ending exactly on an edge's price: down onto the lower edge crosses it and leaves the tick below; up onto
    /// it leaves the tick on it, inside; up onto the upper edge crosses it; down onto it from above crosses it back.
    function test_growthInside_atTheRangesEdges() public {
        (int24 lo, int24 hi, uint128 l) = _range();
        _swapAndPoke(lo, hi, l, _sq(lo));
        assertEq(_tick(hid), lo - 1, "down onto the lower edge: below the range");
        _swapAndPoke(lo, hi, l, _sq(lo - 120));
        _swapAndPoke(lo, hi, l, _sq(lo));
        assertEq(_tick(hid), lo, "up onto the lower edge: inside");
        _swapAndPoke(lo, hi, l, _sq(hi));
        assertEq(_tick(hid), hi, "up onto the upper edge: above the range");
        _swapAndPoke(lo, hi, l, _sq(hi + 180));
        _swapAndPoke(lo, hi, l, _sq(hi));
        assertEq(_tick(hid), hi - 1, "down onto the upper edge from above: inside");
    }

    /// forge-config: deep.fuzz.runs = 256
    function testFuzz_growthInside_matchesThePoolManager(uint256 seed) public {
        (int24 lo, int24 hi, uint128 l) = _range();
        for (uint256 i; i < 6; i++) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            int24 t = int24(int256(seed % 4801)) - 2400;
            uint160 to = seed >> 200 & 1 == 0 ? _sq(t) : _sq(t) + uint160(seed >> 100) % 1e9;
            _swapAndPoke(lo, hi, l, to);
        }
    }

    /// A racing owner's real arm against what a poke of its own position pays out, swap by swap, through crossings
    /// replayed exactly and through tails over dust.
    function _realArmAgainstPokes(bool dust, uint256 seed) internal {
        _seatAll(false, 1);
        _openRace(0, false);
        if (dust) {
            for (int24 t = -1800; t < 1800; t += 60) {
                _lp(hkey, t, t + 60, 1e9, bytes32(uint256(int256(t) + 1e6)));
            }
        }
        Rg memory r = cur[0][0];
        for (uint256 i; i < 8; i++) {
            seed = uint256(keccak256(abi.encode(seed, i)));
            (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
            _next(60);
            _swTo(hkey, hid, _sq(int24(int256(seed % 3001)) - 1500) + 3);
            (uint256 g0, uint256 g1) = lens.realFees(hid, 0);
            BalanceDelta d = own[0].modify(r.lo, r.hi, 0, 0);
            assertEq(g0 - f0, uint256(int256(d.amount0())), "token0: the real arm books what the position earned");
            assertEq(g1 - f1, uint256(int256(d.amount1())), "token1: the real arm books what the position earned");
        }
        if (dust) assertEq(_flags(0) & F_APPROX, F_APPROX, "some swaps ended in tails");
    }

    function testFuzz_realArm_isThePositionsOwnFee_swapBySwap(uint256 seed) public {
        _realArmAgainstPokes(false, seed);
    }

    function testFuzz_realArm_isThePositionsOwnFee_throughTails(uint256 seed) public {
        _realArmAgainstPokes(true, seed);
    }
}
