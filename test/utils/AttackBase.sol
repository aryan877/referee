// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {VaultBase} from "./VaultBase.sol";

abstract contract AttackBase is VaultBase {
    using CurrencyLibrary for Currency;
    using StateLibrary for IPoolManager;

    uint256 constant ONE = 1e18;

    function _spot() internal view returns (uint160 s, int24 t) {
        (s, t,,) = manager.getSlot0(hid);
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

    function _shareValue(uint256 sh) internal view returns (uint256) {
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        (uint160 sp,) = _spot();
        return _value1(e0, e1, sp);
    }
}
