// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IExtsload} from "@uniswap/v4-core/src/interfaces/IExtsload.sol";

interface IRefereeHook is IExtsload {
    /// @notice The vault's call after a drawn move: opens a race valued at `sqrtRef`.
    function recordMove(uint160 sqrtRef, uint256 valueBefore) external;
    /// @notice The vault's commit: arms the lapse race from `lapseBlock` on.
    function arm(int24 lowerOffset, int24 upperOffset, bool full, uint256 lapseBlock) external;
    /// @notice The vault's call from its lapse block: opens the armed lapse race now.
    function lapse() external;
    /// @notice The vault's re-draw: moves the armed lapse block later.
    function rearm(uint256 lapseBlock) external;
    /// @notice Closes an owner's race after its horizon.
    function settle(address owner) external;
}
