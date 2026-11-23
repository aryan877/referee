// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

contract MockVaultFactory {
    mapping(address => bool) public isVault;

    function add(address v) external {
        isVault[v] = true;
    }
}

contract MockArrakisFactory {
    mapping(address => bool) public isPrivateVault;
    mapping(address => bool) public isPublicVault;

    function add(address v, bool pub) external {
        if (pub) isPublicVault[v] = true;
        else isPrivateVault[v] = true;
    }
}
