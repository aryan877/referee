// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @dev Transient storage by slot number. Solidity 0.8.26, pinned by v4-core, has no `transient` variables.
library Transient {
    function load(uint256 slot) internal view returns (uint256 v) {
        assembly ("memory-safe") {
            v := tload(slot)
        }
    }

    function store(uint256 slot, uint256 v) internal {
        assembly ("memory-safe") {
            tstore(slot, v)
        }
    }
}
