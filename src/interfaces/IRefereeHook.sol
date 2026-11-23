// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IRefereeHook {
    function recordMove(uint160 sqrtRef, uint256 valueBefore) external;
    function arm(int24 lowerOffset, int24 upperOffset, bool full, uint256 lapseBlock) external;
    function lapse() external;
    function rearm(uint256 lapseBlock) external;
    function settle(address owner) external;
    function sloads(bytes32[] calldata slots) external view returns (bytes32[] memory);
}
