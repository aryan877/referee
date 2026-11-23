// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

contract MockFeeToken is MockERC20 {
    uint256 public feePips;

    constructor() MockERC20("Fee", "FEE", 18) {}

    function setFee(uint256 pips) external {
        feePips = pips;
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        uint256 cut = amount * feePips / 1e6;
        if (cut != 0) {
            balanceOf[from] -= cut;
            totalSupply -= cut;
        }
        return super.transferFrom(from, to, amount - cut);
    }
}
