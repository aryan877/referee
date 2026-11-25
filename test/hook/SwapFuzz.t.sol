// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickBitmap} from "@uniswap/v4-core/src/libraries/TickBitmap.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {RefereeReader} from "../../src/core/RefereeReader.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract SwapFuzzTest is RefereeBase {
    using StateLibrary for IPoolManager;

    uint256 constant STEPS = 20;

    function setUp() public {
        _boot();
        _seatAll(true, 3);
        for (uint256 j; j < 3; j++) {
            _openRace(j, true);
        }
        for (int24 t = 1320; t <= 1620; t += 60) {
            _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(t))));
            _lp(bkey, t, t + 60, 1e15, bytes32(uint256(int256(t))));
        }
    }

    function _pair(bool z, int256 amt, uint160 limit) internal {
        PoolSwapTest.TestSettings memory ts = PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false});
        BalanceDelta a = swapRouter.swap(hkey, SwapParams(z, amt, limit), ts, "");
        BalanceDelta b = swapRouter.swap(bkey, SwapParams(z, amt, limit), ts, "");
        assertEq(BalanceDelta.unwrap(a), BalanceDelta.unwrap(b), "swap differs from the hookless pool");
    }

    function _act(uint256 r) internal {
        uint256 kind = r % 8;
        r >>= 8;
        if (kind <= 3) {
            bool z = r & 1 == 0;
            int256 amt = -int256(1e13 + (r >> 1) % 3e18);
            if (r & 2 == 0) amt = -amt / 4;
            _pair(z, amt, z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1);
        } else if (kind == 4) {
            int24 t = int24(int256((r >> 8) % 6000)) - 3000;
            uint160 limit = TickMath.getSqrtPriceAtTick(t);
            (uint160 c,,,) = manager.getSlot0(hid);
            if (limit != c) _pair(limit < c, -1e30, limit);
        } else if (kind == 5) {
            bytes32 salt = bytes32(uint256(500 + r % 4));
            int24 lo = int24(int256((r >> 4) % 40)) * 60 - 1200;
            _lp(hkey, lo, lo + 600, 1e18, salt);
            _lp(bkey, lo, lo + 600, 1e18, salt);
        } else if (kind == 6) {
            uint256 j = r % 3;
            if (r & 4 == 0) {
                for (uint256 k; k < nr[j]; k++) {
                    Rg memory g = cur[j][k];
                    own[j].modify(g.lo, g.hi, int256(uint256(g.L / 4)), 0);
                    _lp(bkey, g.lo, g.hi, g.L / 4, _bsalt(j, g));
                    cur[j][k].L = g.L + g.L / 4;
                }
            } else {
                Rg[2] memory m;
                m[0] = Rg(-2400, 2400, 3e18);
                m[1] = Rg(-120, 1080, 4e18);
                _move(j, m, 2, true);
            }
        } else {
            _next((r % 6 + 1) * 1 hours);
        }
    }

    function testFuzz_swapsNeverRevert_equalHookless(uint256 seed) public {
        for (uint256 i; i < STEPS; i++) {
            _act(uint256(keccak256(abi.encode(seed, i))));
        }
        (uint160 a,,,) = manager.getSlot0(hid);
        (uint160 b,,,) = manager.getSlot0(bid);
        assertEq(a, b, "pools identical");
        assertEq(manager.getLiquidity(hid), manager.getLiquidity(bid));
    }

    function testFuzz_ownerSelfSwapsAndSyncs_neverRevert(uint256 seed) public {
        for (uint256 i; i < STEPS; i++) {
            uint256 r = uint256(keccak256(abi.encode("self", seed, i)));
            if (r % 5 == 0) {
                uint256 j = (r >> 8) % 3;
                bool z = (r >> 16) & 1 == 0;
                int256 amt = -int256(1e14 + (r >> 24) % 1e17);
                BalanceDelta a = own[j].swapSelf(z, amt);
                BalanceDelta b = swap(bkey, z, amt, "");
                assertEq(BalanceDelta.unwrap(a), BalanceDelta.unwrap(b));
            } else if (r % 5 == 1) {
                _touchWithinTheTickBound((r >> 8) % 3);
            } else {
                _act(r);
            }
        }
    }

    /// A sync measures a holding at its block's opening tick, rebuilding the active liquidity there across at most
    /// eight initialized ticks, and is refused past that. Within the bound it must land; past it, it lands or is
    /// refused.
    function _touchWithinTheTickBound(uint256 j) internal {
        if (!_pastTheTickBound()) return _touch(j);
        try this.touchFromTest(j) {}
        catch (bytes memory reason) {
            assertEq(bytes4(reason), RefereeReader.Refused.selector, "refused only past the tick bound");
        }
    }

    function touchFromTest(uint256 j) external {
        require(msg.sender == address(this));
        _touch(j);
    }

    function _pastTheTickBound() internal view returns (bool) {
        RefereeLens.Header memory h = lens.header(hid);
        (, int24 tick,,) = manager.getSlot0(hid);
        int24 open = int24(h.obsTick);
        if (h.observedBlock != uint32(block.number) || open == tick) return false;
        (int24 lo, int24 hi) = open < tick ? (open, tick) : (tick, open);
        int256 first = int256(TickBitmap.compress(lo, SP)) + 1;
        int256 last = TickBitmap.compress(hi, SP);
        if ((last >> 8) - (first >> 8) >= 4) return true;
        uint256 initialized;
        for (int256 wordPos = first >> 8; wordPos <= last >> 8; wordPos++) {
            uint256 word = manager.getTickBitmap(hid, int16(wordPos));
            for (uint256 bit; word != 0 && bit < 256; bit++) {
                int256 compressed = wordPos * 256 + int256(bit);
                if ((word >> bit) & 1 != 0 && compressed >= first && compressed <= last) initialized++;
            }
        }
        return initialized > 8;
    }

    function test_twoSwapsInOneBlock_andAcrossHorizon() public {
        _next(HZN - 30);
        _pair(true, -1e17, TickMath.MIN_SQRT_PRICE + 1);
        _pair(false, -1e17, TickMath.MAX_SQRT_PRICE - 1);
        _next(60);
        _pair(true, -1e17, TickMath.MIN_SQRT_PRICE + 1);
        _pair(false, -2e17, TickMath.MAX_SQRT_PRICE - 1);
        assertEq(_racing(), 0, "all races froze");
        for (uint256 j; j < 3; j++) {
            hook.settle(address(own[j]));
        }
    }

    function test_extremeTickSwaps_neverRevert() public {
        _next(12);
        _pair(true, -1e30, TickMath.MIN_SQRT_PRICE + 1);
        _next(12);
        _pair(false, -1e30, TickMath.MAX_SQRT_PRICE - 1);
        _next(12);
        _pair(true, -1e30, TickMath.getSqrtPriceAtTick(START_TICK));
    }
}
