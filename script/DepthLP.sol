// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

contract DepthLP is IUnlockCallback {
    error NotOwner();
    error NotManager();
    error TransferFailed();

    IPoolManager public immutable poolManager;
    address public immutable owner;

    constructor(IPoolManager pm, address o) {
        poolManager = pm;
        owner = o;
    }

    /// @notice Owner only: adds (or with a negative delta removes) liquidity on [lo, hi), settled from or paid to the
    ///         owner, who approves this contract for both ERC-20s.
    function modify(PoolKey calldata key, int24 lo, int24 hi, int256 delta) external {
        if (msg.sender != owner) revert NotOwner();
        poolManager.unlock(abi.encode(key, lo, hi, delta));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotManager();
        (PoolKey memory key, int24 lo, int24 hi, int256 delta) = abi.decode(raw, (PoolKey, int24, int24, int256));
        (BalanceDelta d,) = poolManager.modifyLiquidity(key, ModifyLiquidityParams(lo, hi, delta, 0), "");
        _square(key.currency0, d.amount0());
        _square(key.currency1, d.amount1());
        return "";
    }

    function _square(Currency c, int128 a) internal {
        if (a > 0) {
            poolManager.take(c, owner, uint256(uint128(a)));
        } else if (a < 0) {
            poolManager.sync(c);
            if (!IERC20Minimal(Currency.unwrap(c)).transferFrom(owner, address(poolManager), uint256(uint128(-a)))) {
                revert TransferFailed();
            }
            poolManager.settle();
        }
    }
}
