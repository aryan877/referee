// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";

interface IWindow {
    function window(address vault)
        external
        view
        returns (bool pending, bool open, uint256 drawnBlock, uint256 lapseBlock);
}

/// @notice The live demo's griefer: called once a block while a commit is pending, it pushes the pool's price to
///         `target` only in the commit's drawn block, so the push opens no block of the window inside the guards.
contract DrawPusher {
    error NotOwner();

    address public immutable owner;
    PoolSwapTest public immutable router;
    IWindow public immutable planner;

    constructor(PoolSwapTest r, IWindow p, address token0, address token1) {
        (owner, router, planner) = (msg.sender, r, p);
        IERC20Minimal(token0).approve(address(r), type(uint256).max);
        IERC20Minimal(token1).approve(address(r), type(uint256).max);
    }

    /// @notice Swaps to `target` if this block is `vault`'s drawn block; otherwise does nothing.
    function push(PoolKey calldata key, address vault, bool zeroForOne, uint160 target) external returns (bool) {
        if (msg.sender != owner) revert NotOwner();
        (, bool open, uint256 drawn,) = planner.window(vault);
        if (!open || drawn != block.number) return false;
        try router.swap(key, SwapParams(zeroForOne, -1e30, target), PoolSwapTest.TestSettings(false, false), "") {
            return true;
        } catch {
            return false;
        }
    }
}
