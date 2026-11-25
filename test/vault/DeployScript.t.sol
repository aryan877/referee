// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../../script/Deploy.s.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";

contract DeployNeedsConfigTest is Test {
    function test_deployOutsideAnvil_requiresRealConfiguration() public {
        vm.chainId(1301);
        Deploy d = new Deploy();
        vm.expectPartialRevert(Deploy.NeedsConfig.selector);
        d.run();
    }
}

contract DeployNeedsPriceTest is Test {
    function test_deployOutsideAnvil_requiresAPriceAndASeed() public {
        vm.chainId(1301);
        Deploy d = new Deploy();
        vm.expectRevert(abi.encodeWithSelector(Deploy.NeedsConfig.selector, "SQRT_PRICE_X96"));
        d.run();
    }
}

contract DeployDemoPoolsTest is Test {
    using StateLibrary for IPoolManager;

    function test_everyDemoPool_hasIndependentDepthOfTwiceTheVaults() public {
        Deploy.Deployed memory d = new Deploy().run();
        assertTrue(d.depth.owner() != d.vaults[0].curator());
        for (uint256 i; i < 3; i++) {
            ScoredVault v = d.vaults[i];
            assertTrue(d.depth.owner() != v.curator(), "a separate account");
            uint256 own = v.position(0).liquidity;
            uint256 active = d.poolManager.getLiquidity(v.poolId());
            assertGe(active - own, 2 * own, "independent active liquidity at least twice the vault's");
        }
    }

    function test_theDemoHook_routesNftBooksThroughTheDeployedPositionAdapter() public {
        Deploy.Deployed memory d = new Deploy().run();
        assertTrue(address(d.positions) != address(0));
        assertEq(d.hook.positionAdapter(), address(d.positions));
        assertEq(d.hook.positionManager(), d.positionManager);
        assertEq(d.positions.positionManager(), d.positionManager);
        assertEq(d.hook.adapter(), address(d.adapter));
    }

    function test_deployOutsideAnvil_requiresAnLpKey() public {
        vm.chainId(1301);
        LpKeyProbe p = new LpKeyProbe();
        vm.expectRevert(
            abi.encodeWithSelector(Deploy.NeedsConfig.selector, "LP_KEY: the account that seeds independent depth")
        );
        p.probe();
    }
}

contract LpKeyProbe is Deploy {
    function probe() external view returns (uint256) {
        return _lpKey();
    }
}

contract SeparateProbe is Deploy {
    function probe(uint256 key, uint256 lpKey) external pure {
        _separate(key, lpKey);
    }
}

contract DeployKeysDifferTest is Test {
    function test_theLpKeyMustDifferFromTheCuratorKey() public {
        SeparateProbe p = new SeparateProbe();
        p.probe(1, 4);
        vm.expectRevert(abi.encodeWithSelector(Deploy.NeedsConfig.selector, "LP_KEY: must differ from the curator key"));
        p.probe(1, 1);
    }
}
