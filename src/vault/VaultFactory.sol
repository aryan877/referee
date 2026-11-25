// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {Transient} from "../core/libraries/Transient.sol";
import {ScoredVault} from "./ScoredVault.sol";
import {VaultPlanner} from "./VaultPlanner.sol";

contract VaultFactory {
    error BadCode();
    error BadHook();
    error NotLaunching();
    error TransferFailed();
    error FeeTooHigh();

    /// @notice Deployed and launched `vault` for `curator` on `hook`.
    event Created(address indexed vault, address indexed curator, address indexed hook);

    struct Params {
        address hook;
        Currency currency0;
        Currency currency1;
        uint24 fee;
        int24 tickSpacing;
        uint32 horizon;
        uint32 markWindow;
        int24 maxWidth;
        uint160 sqrtPriceX96;
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
    }

    /// @notice The highest pool fee a vault may launch with, 60 bp: the execute guard's 0.6% cap then never sits inside
    ///         the pool's no-arbitrage band.
    uint24 public constant MAX_FEE = 6000;
    uint256 internal constant TS_LAUNCHING = 0xfa01;

    /// @notice The Uniswap v4 PoolManager every vault uses.
    IPoolManager public immutable poolManager;
    /// @notice The planner every vault uses.
    VaultPlanner public immutable planner;
    /// @notice Hash of the only vault creation code `create` deploys.
    bytes32 public immutable codeHash;
    /// @notice The address that may pin the hook, once.
    address public immutable deployer;

    /// @notice The pinned hook.
    address public hook;
    /// @notice Whether this factory deployed a vault.
    mapping(address => bool) public isVault;

    constructor(IPoolManager manager, VaultPlanner planner_, bytes32 vaultCodeHash) {
        poolManager = manager;
        planner = planner_;
        codeHash = vaultCodeHash;
        deployer = msg.sender;
    }

    /// @notice Deployer only, once: the one hook `create` launches on.
    function pin(address hook_) external {
        if (msg.sender != deployer || hook != address(0)) revert BadHook();
        hook = hook_;
    }

    /// @notice Deploys a vault curated by the caller from the pinned creation code and launches its pool in the same
    ///         call; a taken pool key reverts. The caller pays the seed (approved to this factory) and holds the shares.
    function create(bytes calldata code, Params calldata params)
        external
        payable
        returns (ScoredVault vault, uint256 shares)
    {
        if (keccak256(code) != codeHash) revert BadCode();
        if (params.hook != hook) revert BadHook();
        if (params.fee > MAX_FEE) revert FeeTooHigh();
        address deployed = Create2.deploy(
            0, keccak256(abi.encode(msg.sender, params)), abi.encodePacked(code, _args(msg.sender, params))
        );
        isVault[deployed] = true;
        vault = ScoredVault(payable(deployed));
        Transient.store(TS_LAUNCHING, uint256(uint160(deployed)));
        shares = vault.launch{value: msg.value}(
            msg.sender, params.sqrtPriceX96, params.tickLower, params.tickUpper, params.liquidity
        );
        Transient.store(TS_LAUNCHING, 0);
        emit Created(deployed, msg.sender, params.hook);
    }

    /// @notice The launching vault only: moves its creator's seed from the creator, who approved this factory.
    function pull(address token, address from, address to, uint256 amount) external {
        address launching = address(uint160(Transient.load(TS_LAUNCHING)));
        if (msg.sender != launching || launching == address(0)) revert NotLaunching();
        (bool ok, bytes memory ret) = token.call(abi.encodeCall(IERC20Minimal.transferFrom, (from, to, amount)));
        if (!ok || (ret.length != 0 && !abi.decode(ret, (bool))) || token.code.length == 0) revert TransferFailed();
    }

    /// @notice The address `create` deploys for `curator` with these parameters.
    function predict(address curator, bytes calldata code, Params calldata params) external view returns (address) {
        return Create2.computeAddress(
            keccak256(abi.encode(curator, params)), keccak256(abi.encodePacked(code, _args(curator, params)))
        );
    }

    function _args(address curator, Params memory params) internal view returns (bytes memory) {
        return abi.encode(
            ScoredVault.Config({
                poolManager: poolManager,
                hook: params.hook,
                planner: planner,
                curator: curator,
                currency0: params.currency0,
                currency1: params.currency1,
                fee: params.fee,
                tickSpacing: params.tickSpacing,
                horizon: params.horizon,
                markWindow: params.markWindow,
                maxWidth: params.maxWidth
            })
        );
    }
}
