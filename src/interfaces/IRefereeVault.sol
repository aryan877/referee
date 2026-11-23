// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IRefereeVault {
    /// @notice The curator, the race horizon in seconds and the mark window in seconds.
    function refereeConfig() external view returns (address curator, uint32 horizon, uint32 markWindow);
}
