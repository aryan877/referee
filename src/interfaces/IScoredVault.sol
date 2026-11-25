// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

/// @notice The views of a `ScoredVault` that its planner reads.
interface IScoredVault {
    struct Position {
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
    }

    struct Commit {
        uint40 at;
        uint32 nonce;
        int24 lowerOffset;
        int24 upperOffset;
        uint8 state;
        bool full;
    }

    /// @notice The pool the vault launched and holds its positions in.
    function poolId() external view returns (PoolId);

    /// @notice The key of that pool.
    function poolKey() external view returns (PoolKey memory);

    /// @notice The referee hook the vault reports to.
    function hook() external view returns (address);

    /// @notice The latest commit and its state (0 none, 1 pending).
    function commitment() external view returns (Commit memory);

    /// @notice The vault's ERC-6909 claim on currency0.
    function idle0() external view returns (uint128);

    /// @notice The vault's ERC-6909 claim on currency1.
    function idle1() external view returns (uint128);

    /// @notice One of the vault's two positions: 0 the base range, 1 the side range.
    function position(uint256 k) external view returns (Position memory);

    /// @notice Farthest, in ticks, a move may start from the span of the last holding before it only bids.
    function maxStep() external view returns (int24);

    /// @notice Lower tick of the span of the last holding.
    function spanLo() external view returns (int24);

    /// @notice Upper tick of the span of the last holding.
    function spanHi() external view returns (int24);
}
