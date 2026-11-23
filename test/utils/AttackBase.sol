// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {VaultBase} from "./VaultBase.sol";

abstract contract AttackBase is VaultBase {
    using CurrencyLibrary for Currency;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 constant ONE = 1e18;

    mapping(uint256 => bytes32) plan;
    uint256 cardsSet;

    function _due(bytes32 parent, bytes32 id) internal pure returns (bool) {
        return uint256(keccak256(abi.encodePacked(parent, id))) < type(uint256).max / 24;
    }

    function _seedDueAt(uint256 c, bytes32 id, uint256 nStar) internal {
        for (uint256 n = c; n <= c + 231; n++) {
            bytes32 h = keccak256(abi.encode("none", n));
            for (uint256 j; _due(h, id); j++) {
                h = keccak256(abi.encode(h, j));
            }
            plan[n] = h;
        }
        bytes32 d = keccak256(abi.encode("due", nStar));
        for (uint256 j; !_due(d, id); j++) {
            d = keccak256(abi.encode(d, j));
        }
        plan[nStar - 1] = d;
    }

    function _commitAt(int24 lo, int24 hi, uint256 dn) internal returns (uint256 c) {
        c = _bn();
        _commit(lo, hi);
        _seedDueAt(c, vault.commitId(), c + dn);
    }

    function _rollTo(uint256 n) internal {
        uint256 b = _bn();
        while (b < n) {
            bytes32 h = plan[b];
            if (h != 0) vm.setBlockhash(b, h);
            b++;
            vm.roll(b);
            vm.warp(_now() + 1);
        }
    }

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    function _spot() internal view returns (uint160 s, int24 t) {
        (s, t,,) = manager.getSlot0(hid);
    }

    function _worth(int256 a0, int256 a1, uint160 p) internal pure returns (int256) {
        int256 v0 =
            int256(FullMath.mulDiv(FullMath.mulDiv(a0 < 0 ? uint256(-a0) : uint256(a0), p, 1 << 96), p, 1 << 96));
        return (a0 < 0 ? -v0 : v0) + a1;
    }

    function _world(uint24 fee, int24 sp, int24 half, uint256 others) internal {
        _bootEnv();
        minU = TickMath.minUsableTick(sp);
        maxU = TickMath.maxUsableTick(sp);
        hkey = PoolKey(currency0, currency1, fee, sp, IHooks(address(hook)));
        hid = hkey.toId();
        vault = _create(CURATOR, hkey, -half, half, 10e18);
        _fund(CURATOR);
        _fund(ALICE);
        _fund(BOB);
        if (others != 0) _lp(hkey, minU, maxU, uint128(others), S_FULL);
        _next(HZN + 1);
    }

    function _pnl(uint256 t0, uint256 t1, uint160 p) internal view returns (int256) {
        return _worth(
            int256(currency0.balanceOf(address(this))) - int256(t0),
            int256(currency1.balanceOf(address(this))) - int256(t1),
            p
        );
    }

    function _wallet() internal view returns (uint256, uint256) {
        return (currency0.balanceOf(address(this)), currency1.balanceOf(address(this)));
    }

    function _pct(string memory n, int256 x, uint256 v) internal {
        emit log_named_decimal_int(n, x * 100e6 / int256(v), 6);
    }

    function _rotate(int24 t) internal {
        _next(16 minutes);
        _swTo(hkey, hid, _sq(t) + 1);
        _next(16 minutes);
        _swTo(hkey, hid, _sq(t) + 2);
        _next(1);
    }

    function _move(int24 lo, int24 hi, uint256 dn) internal returns (ScoredVault.ExecOut memory o) {
        uint256 c = _commitAt(lo, hi, dn);
        _rollTo(c + dn);
        o = _exec(EXEC);
    }

    function _raceTheLaunch() internal override {
        (int24 lo, int24 hi) = _sameRange();
        _move(lo, hi, 10);
        _at(_vaultRace().end + 1);
        vault.accrue();
        _next(HZN + 1);
    }

    function _setCum(int256 cum) internal {
        vm.store(
            address(hook), bytes32(Layout.series(address(vault))), bytes32(Layout.ALLOC | uint256(uint120(int120(cum))))
        );
    }

    function _cardNow() internal {
        uint256 cb = Layout.card(address(vault));
        uint256 end = _now();
        vm.store(address(hook), bytes32(cb), bytes32(Layout.ALLOC | (cardsSet + 1)));
        vm.store(
            address(hook), bytes32(cb + 1 + 3 * cardsSet), bytes32((end - HZN) | (end << 40) | (uint256(HZN) << 80))
        );
        cardsSet++;
    }

    function _raceEnds(int256 cum) internal {
        _next(1 hours);
        _cardNow();
        _setCum(cum);
    }

    function _escrow() internal view returns (uint256) {
        return vault.balanceOf(address(vault));
    }

    function _shareValue(uint256 sh) internal view returns (uint256) {
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        (uint160 sp,) = _spot();
        return _value1(e0, e1, sp);
    }
}
