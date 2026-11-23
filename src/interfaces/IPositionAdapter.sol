// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IRefereeAdapter} from "./IRefereeAdapter.sol";

interface IPositionAdapter is IRefereeAdapter {
    /// @notice The PositionManager that holds the positions this adapter reads.
    function positionManager() external view returns (address);
}

interface IOperatorApproval {
    /// @notice Whether `operator` may act for `owner` on all its tokens.
    function isApprovedForAll(address owner, address operator) external view returns (bool);
}
