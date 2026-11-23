// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

interface IVaultFactory {
    /// @notice Whether the factory deployed `vault` (curator set to its creator, launched in the same call).
    function isVault(address vault) external view returns (bool);

    /// @notice The launching vault only: moves its creator's seed `amount` of `token` to `to`.
    function pull(address token, address from, address to, uint256 amount) external;
}
