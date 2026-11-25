// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {RefereeHook} from "../src/core/RefereeHook.sol";
import {RefereeReplay} from "../src/core/RefereeReplay.sol";
import {RefereeReader} from "../src/core/RefereeReader.sol";
import {RefereeLens} from "../src/periphery/RefereeLens.sol";
import {VaultPlanner} from "../src/vault/VaultPlanner.sol";
import {ArrakisAdapter, IArrakisMetaVaultFactory} from "../src/periphery/ArrakisAdapter.sol";
import {ScoredVault} from "../src/vault/ScoredVault.sol";
import {VaultFactory} from "../src/vault/VaultFactory.sol";
import {IVaultFactory} from "../src/interfaces/IVaultFactory.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {DepthLP} from "./DepthLP.sol";
import {PositionManager} from "@uniswap/v4-periphery/src/PositionManager.sol";
import {IPositionDescriptor} from "@uniswap/v4-periphery/src/interfaces/IPositionDescriptor.sol";
import {IWETH9} from "@uniswap/v4-periphery/src/interfaces/external/IWETH9.sol";
import {IAllowanceTransfer} from "permit2/src/interfaces/IAllowanceTransfer.sol";
import {PositionAdapter} from "../src/periphery/PositionAdapter.sol";

contract Deploy is Script {
    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    uint160 internal constant FLAGS =
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_DONATE_FLAG;

    struct Pool {
        uint32 horizon;
        uint32 markWindow;
        uint24 fee;
        int24 spacing;
    }

    struct Deployed {
        IPoolManager poolManager;
        RefereeHook hook;
        RefereeLens lens;
        VaultPlanner planner;
        ArrakisAdapter adapter;
        PositionAdapter positions;
        address positionManager;
        VaultFactory factory;
        ScoredVault[3] vaults;
        Currency currency0;
        Currency currency1;
        DepthLP depth;
    }

    uint256 internal constant DEPTH_X = 2;
    uint256 internal constant UNSUBSCRIBE_GAS = 300_000;

    function _pools() internal pure returns (Pool[3] memory p) {
        p[0] = Pool(10 minutes, 150, 500, 10);
        p[1] = Pool(1 days, 30 minutes, 3000, 60);
        p[2] = Pool(7 days, 30 minutes, 6000, 120);
    }

    function _mine(bytes memory initCode) internal view returns (bytes32 salt, address at) {
        bytes32 h = keccak256(initCode);
        for (uint256 s; s < 400_000; s++) {
            at = address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), CREATE2_DEPLOYER, s, h)))));
            if (uint160(at) & Hooks.ALL_HOOK_MASK == FLAGS && at.code.length == 0) return (bytes32(s), at);
        }
        revert("no salt");
    }

    error NeedsConfig(string what);

    function _local() internal view returns (bool) {
        return block.chainid == 31337;
    }

    function _currencies(address deployer) internal returns (Currency c0, Currency c1, bool demo) {
        address t0 = vm.envOr("TOKEN0", address(0));
        address t1 = vm.envOr("TOKEN1", address(0));
        if (t0 == address(0) && t1 == address(0)) {
            if (!_local()) revert NeedsConfig("TOKEN0 and TOKEN1");
            demo = true;
            MockERC20 a = new MockERC20("Referee Demo A", "RDA", 18);
            MockERC20 b = new MockERC20("Referee Demo B", "RDB", 18);
            a.mint(deployer, 1e27);
            b.mint(deployer, 1e27);
            (t0, t1) = address(a) < address(b) ? (address(a), address(b)) : (address(b), address(a));
        }
        if (t0 == address(0) || t0 >= t1) revert NeedsConfig("TOKEN0 and TOKEN1: two ERC-20s, TOKEN0 sorting first");
        return (Currency.wrap(t0), Currency.wrap(t1), demo);
    }

    function _curatorKey() internal view returns (uint256 k) {
        k = vm.envOr("CURATOR_KEY", uint256(0));
        if (k != 0) return k;
        if (!_local()) revert NeedsConfig("CURATOR_KEY: the key that curates the demo vaults");
        k = 0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
    }

    function _lpKey() internal view returns (uint256 k) {
        k = vm.envOr("LP_KEY", uint256(0));
        if (k != 0) return k;
        if (!_local()) revert NeedsConfig("LP_KEY: the account that seeds independent depth");
        k = 0x47e179ec197488593b187f80a00eb0da91f1b9d0b13f8733639f19c30a34926a;
    }

    function _separate(uint256 key, uint256 lpKey) internal pure {
        if (lpKey == key) revert NeedsConfig("LP_KEY: must differ from the curator key");
    }

    function run() external returns (Deployed memory d) {
        address deployer = tx.origin;
        if (!_local() && !vm.envExists("SQRT_PRICE_X96")) revert NeedsConfig("SQRT_PRICE_X96");
        if (!_local() && !vm.envExists("SEED_LIQUIDITY")) revert NeedsConfig("SEED_LIQUIDITY");
        uint128 seed = uint128(vm.envOr("SEED_LIQUIDITY", uint256(1e18)));
        uint160 sqrtPrice = uint160(vm.envOr("SQRT_PRICE_X96", uint256(TickMath.getSqrtPriceAtTick(0))));
        d.poolManager = IPoolManager(vm.envOr("POOL_MANAGER", address(0)));
        if (address(d.poolManager) == address(0) && !_local()) revert NeedsConfig("POOL_MANAGER");
        d.positionManager = vm.envOr("POSITION_MANAGER", address(0));
        if (d.positionManager == address(0) && !_local() && !vm.envOr("NO_POSITIONS", false)) {
            revert NeedsConfig("POSITION_MANAGER, or NO_POSITIONS=true");
        }
        address arrakisFactory = vm.envOr("ARRAKIS_FACTORY", address(0));
        if (arrakisFactory == address(0) && !_local() && !vm.envOr("NO_ARRAKIS", false)) {
            revert NeedsConfig("ARRAKIS_FACTORY, or NO_ARRAKIS=true");
        }
        uint256 curatorKey = _curatorKey();
        uint256 lpKey = _lpKey();
        _separate(curatorKey, lpKey);

        vm.startBroadcast();
        if (address(d.poolManager) == address(0)) d.poolManager = new PoolManager(deployer);
        bool demo;
        (d.currency0, d.currency1, demo) = _currencies(deployer);
        RefereeReplay replay = new RefereeReplay(address(d.poolManager));
        RefereeReader reader = new RefereeReader(d.poolManager);
        d.adapter = new ArrakisAdapter(IArrakisMetaVaultFactory(arrakisFactory));
        d.planner = new VaultPlanner(d.poolManager);
        d.factory = new VaultFactory(d.poolManager, d.planner, keccak256(type(ScoredVault).creationCode));
        if (d.positionManager == address(0) && _local()) {
            d.positionManager = address(
                new PositionManager(
                    d.poolManager,
                    IAllowanceTransfer(address(0)),
                    UNSUBSCRIBE_GAS,
                    IPositionDescriptor(address(0)),
                    IWETH9(address(0))
                )
            );
        }
        if (d.positionManager != address(0)) d.positions = new PositionAdapter(d.positionManager);
        IVaultFactory f = IVaultFactory(address(d.factory));
        bytes memory args = abi.encode(d.poolManager, replay, reader, address(d.adapter), address(d.positions), f);
        (bytes32 salt, address at) = _mine(abi.encodePacked(type(RefereeHook).creationCode, args));
        d.hook = new RefereeHook{salt: salt}(d.poolManager, replay, reader, address(d.adapter), address(d.positions), f);
        require(address(d.hook) == at, "hook address");
        d.factory.pin(address(d.hook));
        d.lens = new RefereeLens(address(d.hook));
        Pool[3] memory p = _pools();
        for (uint256 i; i < 2 && demo; i++) {
            address who = vm.addr(i == 0 ? curatorKey : lpKey);
            if (MockERC20(Currency.unwrap(d.currency0)).balanceOf(who) < 1e24) {
                MockERC20(Currency.unwrap(d.currency0)).transfer(who, 1e24);
                MockERC20(Currency.unwrap(d.currency1)).transfer(who, 1e24);
            }
        }
        vm.stopBroadcast();
        for (uint256 i; i < 3; i++) {
            d.vaults[i] = _launch(d, p[i], curatorKey, sqrtPrice, seed);
        }
        d.depth = _seedDepth(d, lpKey, seed);

        console2.log("PoolManager", address(d.poolManager));
        console2.log("RefereeHook (flags 0x10E0)", address(d.hook));
        console2.log("RefereeReplay", address(replay));
        console2.log("RefereeReader", address(reader));
        console2.log("RefereeLens", address(d.lens));
        console2.log("VaultPlanner", address(d.planner));
        console2.log("VaultFactory", address(d.factory));
        console2.log("ArrakisAdapter, Arrakis factory", address(d.adapter), arrakisFactory);
        console2.log("PositionAdapter, PositionManager", address(d.positions), d.positionManager);
        console2.log("currency0 / currency1", Currency.unwrap(d.currency0), Currency.unwrap(d.currency1));
        console2.log("DepthLP (independent full-range depth), its owner", address(d.depth), d.depth.owner());
        for (uint256 i; i < 3; i++) {
            console2.log("ScoredVault, curator, horizon (s)", address(d.vaults[i]), d.vaults[i].curator(), p[i].horizon);
            console2.logBytes32(PoolId.unwrap(d.vaults[i].poolId()));
        }
    }

    function _seedDepth(Deployed memory d, uint256 lpKey, uint128 seed) internal returns (DepthLP lp) {
        address owner = vm.addr(lpKey);
        vm.startBroadcast(lpKey);
        lp = new DepthLP(d.poolManager, owner);
        MockERC20(Currency.unwrap(d.currency0)).approve(address(lp), type(uint256).max);
        MockERC20(Currency.unwrap(d.currency1)).approve(address(lp), type(uint256).max);
        for (uint256 i; i < 3; i++) {
            PoolKey memory k = d.vaults[i].poolKey();
            lp.modify(
                k,
                TickMath.minUsableTick(k.tickSpacing),
                TickMath.maxUsableTick(k.tickSpacing),
                int256(DEPTH_X * uint256(seed))
            );
        }
        vm.stopBroadcast();
    }

    function _launch(Deployed memory d, Pool memory p, uint256 key, uint160 sqrtPrice, uint128 seed)
        internal
        returns (ScoredVault v)
    {
        int24 t = TickMath.getTickAtSqrtPrice(sqrtPrice);
        int24 c = (t / p.spacing) * p.spacing;
        VaultFactory.Params memory q = VaultFactory.Params({
            hook: address(d.hook),
            currency0: d.currency0,
            currency1: d.currency1,
            fee: p.fee,
            tickSpacing: p.spacing,
            horizon: p.horizon,
            markWindow: p.markWindow,
            maxWidth: 40 * p.spacing,
            sqrtPriceX96: sqrtPrice,
            tickLower: c - 20 * p.spacing,
            tickUpper: c + 20 * p.spacing,
            liquidity: seed
        });
        bytes memory code = type(ScoredVault).creationCode;
        vm.startBroadcast(key);
        MockERC20(Currency.unwrap(d.currency0)).approve(address(d.factory), type(uint256).max);
        MockERC20(Currency.unwrap(d.currency1)).approve(address(d.factory), type(uint256).max);
        (v,) = d.factory.create(code, q);
        vm.stopBroadcast();
    }
}
