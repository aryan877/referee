// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IRefereeSource {
    struct PositionRef {
        int24 tickLower;
        int24 tickUpper;
        bytes32 salt;
    }

    /// @notice The PoolManager owner of the watched positions and at most two position references.
    function positions(address owner) external view returns (address pmOwner, PositionRef[] memory refs);

    /// @notice Tokens the owner holds outside its positions, net of anything owed to its manager.
    function idle(address owner) external view returns (uint256 amount0, uint256 amount1);

    /// @notice Share of fees the owner keeps, in pips (1e6 minus the manager's fee share).
    function keptPips(address owner) external view returns (uint24);
}
