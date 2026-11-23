// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";

/// @notice NEGATIVE FIXTURE, never used by Referee: the naive "shadow mode" credit, fee growth inside a range times a
///         virtual liquidity nobody holds. Kept only to show what Referee's twin is not.
contract NaiveShadow {
    using StateLibrary for IPoolManager;

    IPoolManager public immutable poolManager;
    PoolId public immutable id;
    int24 public immutable tickLower;
    int24 public immutable tickUpper;
    uint128 public immutable liquidity;
    uint256 internal immutable g0;
    uint256 internal immutable g1;

    constructor(IPoolManager pm, PoolId pool, int24 lo, int24 hi, uint128 l) {
        (poolManager, id, tickLower, tickUpper, liquidity) = (pm, pool, lo, hi, l);
        (g0, g1) = pm.getFeeGrowthInside(pool, lo, hi);
    }

    /// @notice The shadow's credit so far: fee growth inside the range since start times the virtual liquidity.
    function credit() external view returns (uint256 c0, uint256 c1) {
        (uint256 a, uint256 b) = poolManager.getFeeGrowthInside(id, tickLower, tickUpper);
        unchecked {
            c0 = FullMath.mulDiv(a - g0, liquidity, 1 << 128);
            c1 = FullMath.mulDiv(b - g1, liquidity, 1 << 128);
        }
    }
}
