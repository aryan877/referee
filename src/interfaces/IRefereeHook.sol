// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IExtsload} from "@uniswap/v4-core/src/interfaces/IExtsload.sol";

interface IRefereeHook is IExtsload {
    function recordMove(uint160 sqrtRef, uint256 valueBefore) external;
    function arm(int24 lowerOffset, int24 upperOffset, bool full, uint256 lapseBlock) external;
    function lapse() external;
    function rearm(uint256 lapseBlock) external;
    function settle(address owner) external;
}
