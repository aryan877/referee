// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {ScoredVault} from "./ScoredVault.sol";
import {VaultPlanner} from "./VaultPlanner.sol";

contract VaultFactory {
    error BadCode();
    error BadHook();
    error NotLaunching();
    error TransferFailed();
    error FeeTooHigh();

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
    uint256 internal constant T_LAUNCH = 0xfa01;

    IPoolManager public immutable poolManager;
    VaultPlanner public immutable planner;
    bytes32 public immutable codeHash;
    address public immutable deployer;

    address public hook;
    mapping(address => bool) public isVault;

    constructor(IPoolManager pm, VaultPlanner p, bytes32 vaultCodeHash) {
        poolManager = pm;
        planner = p;
        codeHash = vaultCodeHash;
        deployer = msg.sender;
    }

    /// @notice Deployer only, once: the one hook `create` launches on.
    function pin(address h) external {
        if (msg.sender != deployer || hook != address(0)) revert BadHook();
        hook = h;
    }

    /// @notice Deploys a vault curated by the caller from the pinned creation code and launches its pool in the same
    ///         call; a taken pool key reverts. The caller pays the seed (approved to this factory) and holds the shares.
    function create(bytes calldata code, Params calldata p) external payable returns (ScoredVault v, uint256 shares) {
        if (keccak256(code) != codeHash) revert BadCode();
        if (p.hook != hook) revert BadHook();
        if (p.fee > MAX_FEE) revert FeeTooHigh();
        bytes memory init = abi.encodePacked(code, _args(msg.sender, p));
        bytes32 salt = keccak256(abi.encode(msg.sender, p));
        address a;
        assembly ("memory-safe") {
            a := create2(0, add(init, 0x20), mload(init), salt)
        }
        if (a == address(0)) revert BadCode();
        isVault[a] = true;
        v = ScoredVault(payable(a));
        assembly ("memory-safe") {
            tstore(T_LAUNCH, a)
        }
        shares = v.launch{value: msg.value}(msg.sender, p.sqrtPriceX96, p.tickLower, p.tickUpper, p.liquidity);
        assembly ("memory-safe") {
            tstore(T_LAUNCH, 0)
        }
        emit Created(a, msg.sender, p.hook);
    }

    /// @notice The launching vault only: moves its creator's seed from the creator, who approved this factory.
    function pull(address token, address from, address to, uint256 amount) external {
        address l;
        assembly ("memory-safe") {
            l := tload(T_LAUNCH)
        }
        if (msg.sender != l || l == address(0)) revert NotLaunching();
        (bool ok, bytes memory r) = token.call(abi.encodeCall(IERC20Minimal.transferFrom, (from, to, amount)));
        if (!ok || (r.length != 0 && !abi.decode(r, (bool))) || token.code.length == 0) revert TransferFailed();
    }

    /// @notice The address `create` deploys for `curator` with these parameters.
    function predict(address curator, bytes calldata code, Params calldata p) external view returns (address) {
        bytes32 h = keccak256(abi.encodePacked(code, _args(curator, p)));
        bytes32 salt = keccak256(abi.encode(curator, p));
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), address(this), salt, h)))));
    }

    function _args(address curator, Params memory p) internal view returns (bytes memory) {
        return abi.encode(
            ScoredVault.Config({
                poolManager: poolManager,
                hook: p.hook,
                planner: planner,
                curator: curator,
                currency0: p.currency0,
                currency1: p.currency1,
                fee: p.fee,
                tickSpacing: p.tickSpacing,
                horizon: p.horizon,
                markWindow: p.markWindow,
                maxWidth: p.maxWidth
            })
        );
    }
}
