// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract ForcedEthTest is VaultBase {
    using PoolIdLibrary for PoolKey;

    function setUp() public {
        _bootEnv();
        vm.deal(address(this), 1e30);
        hkey = PoolKey(CurrencyLibrary.ADDRESS_ZERO, currency1, 3000, SP, IHooks(address(hook)));
        hid = hkey.toId();
        vault = _createWith(CURATOR, _params(hkey, -600, 600, 10e18), 1e21);
        modifyLiquidityRouter.modifyLiquidity{value: 1e24}(
            hkey, ModifyLiquidityParams({tickLower: minU, tickUpper: maxU, liquidityDelta: 40e18, salt: 0}), ""
        );
        _fund(ALICE);
        vm.deal(ALICE, 1e24);
    }

    function test_forcedEth_isNotSpendableByADepositor() public {
        vm.deal(address(vault), address(vault).balance + 1e21);
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.TransferFailed.selector);
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
        vm.prank(ALICE);
        vault.deposit{value: 1e21}(1e18, type(uint256).max, type(uint256).max);
        assertGe(address(vault).balance, 1e21, "the forced ETH is still there: nobody's deposit was paid with it");
    }
}
