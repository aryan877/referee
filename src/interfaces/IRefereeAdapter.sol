// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IRefereeSource} from "./IRefereeSource.sol";

interface IRefereeAdapter is IRefereeSource {
    /// @notice Whether `owner` is an owner this adapter can read honestly (its code is the protocol's, not the owner's).
    function accepts(address owner) external view returns (bool);
}
