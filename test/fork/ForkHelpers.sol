// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";

library Settle {
    function pay(IPoolManager pm, Currency c, uint256 amt) internal {
        if (amt == 0) return;
        if (Currency.unwrap(c) == address(0)) {
            pm.settle{value: amt}();
        } else {
            pm.sync(c);
            IERC20Minimal(Currency.unwrap(c)).transfer(address(pm), amt);
            pm.settle();
        }
    }

    function clear(IPoolManager pm, PoolKey memory k, BalanceDelta d, address to) internal {
        int128 a0 = d.amount0();
        int128 a1 = d.amount1();
        if (a0 < 0) pay(pm, k.currency0, uint256(uint128(-a0)));
        if (a1 < 0) pay(pm, k.currency1, uint256(uint128(-a1)));
        if (a0 > 0) pm.take(k.currency0, to, uint256(uint128(a0)));
        if (a1 > 0) pm.take(k.currency1, to, uint256(uint128(a1)));
    }
}

contract Tape is IUnlockCallback {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    error Mismatch(int128 a0, int128 a1, uint160 s, int24 t, uint128 l);

    struct Job {
        PoolKey key;
        SwapParams p;
        bool check;
        int128 e0;
        int128 e1;
        uint160 eS;
        int24 eT;
        uint128 eL;
    }

    IPoolManager public immutable pm;

    constructor(IPoolManager m) {
        pm = m;
    }

    receive() external payable {}

    function run(Job calldata j) external returns (BalanceDelta d) {
        d = abi.decode(pm.unlock(abi.encode(j)), (BalanceDelta));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(pm));
        Job memory j = abi.decode(data, (Job));
        BalanceDelta d = pm.swap(j.key, j.p, "");
        if (j.check) {
            (uint160 s, int24 t,,) = pm.getSlot0(j.key.toId());
            uint128 l = pm.getLiquidity(j.key.toId());
            if (d.amount0() != j.e0 || d.amount1() != j.e1 || s != j.eS || t != j.eT || l != j.eL) {
                revert Mismatch(d.amount0(), d.amount1(), s, t, l);
            }
        }
        Settle.clear(pm, j.key, d, address(this));
        return abi.encode(d);
    }
}

contract LpRouter is IUnlockCallback {
    IPoolManager public immutable pm;

    constructor(IPoolManager m) {
        pm = m;
    }

    receive() external payable {}

    function modify(PoolKey calldata k, int24 lo, int24 hi, int256 dl, bytes32 salt)
        external
        returns (BalanceDelta callerDelta)
    {
        callerDelta = abi.decode(pm.unlock(abi.encode(k, lo, hi, dl, salt)), (BalanceDelta));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(pm));
        (PoolKey memory k, int24 lo, int24 hi, int256 dl, bytes32 salt) =
            abi.decode(data, (PoolKey, int24, int24, int256, bytes32));
        (BalanceDelta d,) = pm.modifyLiquidity(k, ModifyLiquidityParams(lo, hi, dl, salt), "");
        Settle.clear(pm, k, d, address(this));
        return abi.encode(d);
    }
}
