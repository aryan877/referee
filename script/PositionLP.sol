// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";

interface IPositionManagerActions {
    function modifyLiquidities(bytes calldata unlockData, uint256 deadline) external payable;
    function subscribe(uint256 tokenId, address newSubscriber, bytes calldata data) external payable;
    function nextTokenId() external view returns (uint256);
}

interface IRefereeEnrol {
    function enrolPositions(PoolKey calldata key, address owner) external returns (uint256);
}

/// @notice An operator an NFT owner approves on the PositionManager: mints, moves and burns the owner's positions, keeps
///         each one subscribed to the referee's position adapter, and enrols the owner. The NFTs stay the owner's.
contract PositionLP {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    error NotOwner();
    error TransferFailed();

    uint256 internal constant MINT_POSITION = 0x02;
    uint256 internal constant BURN_POSITION = 0x03;
    uint256 internal constant SETTLE = 0x0b;
    uint256 internal constant TAKE_PAIR = 0x11;
    uint256 internal constant SWEEP = 0x14;

    IPoolManager public immutable poolManager;
    IPositionManagerActions public immutable positionManager;
    address public immutable adapter;
    address public immutable owner;

    constructor(IPoolManager pm, IPositionManagerActions posm, address a, address o) {
        (poolManager, positionManager, adapter, owner) = (pm, posm, a, o);
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    /// @notice Mints [lo, hi) with `liquidity` to the owner, paid from the owner's tokens, and subscribes it.
    function mint(PoolKey calldata key, int24 lo, int24 hi, uint128 liquidity)
        external
        onlyOwner
        returns (uint256 tokenId)
    {
        tokenId = _mint(key, lo, hi, liquidity);
    }

    /// @notice Burns `oldId` to the owner, then mints and subscribes [lo, hi) with `liquidity`: one move in one transaction.
    function move(PoolKey calldata key, uint256 oldId, int24 lo, int24 hi, uint128 liquidity)
        external
        onlyOwner
        returns (uint256 tokenId)
    {
        _burn(key, oldId);
        tokenId = _mint(key, lo, hi, liquidity);
    }

    /// @notice Burns a position of the owner's and sends its tokens to the owner.
    function burn(PoolKey calldata key, uint256 tokenId) external onlyOwner {
        _burn(key, tokenId);
    }

    /// @notice Enrols the owner's subscribed positions with the referee, as the owner's operator.
    function enrol(IRefereeEnrol hook, PoolKey calldata key) external onlyOwner returns (uint256) {
        return hook.enrolPositions(key, owner);
    }

    function _mint(PoolKey calldata key, int24 lo, int24 hi, uint128 liquidity) internal returns (uint256 tokenId) {
        (uint160 sp,,,) = poolManager.getSlot0(key.toId());
        uint160 a = TickMath.getSqrtPriceAtTick(lo);
        uint160 b = TickMath.getSqrtPriceAtTick(hi);
        uint256 need0;
        uint256 need1;
        if (sp <= a) {
            need0 = SqrtPriceMath.getAmount0Delta(a, b, liquidity, true);
        } else if (sp < b) {
            need0 = SqrtPriceMath.getAmount0Delta(sp, b, liquidity, true);
            need1 = SqrtPriceMath.getAmount1Delta(a, sp, liquidity, true);
        } else {
            need1 = SqrtPriceMath.getAmount1Delta(a, b, liquidity, true);
        }
        _pull(key.currency0, need0 + 1);
        _pull(key.currency1, need1 + 1);
        tokenId = positionManager.nextTokenId();
        bytes[] memory p = new bytes[](5);
        p[0] = abi.encode(key, lo, hi, uint256(liquidity), type(uint128).max, type(uint128).max, owner, bytes(""));
        p[1] = abi.encode(key.currency0, uint256(0), false);
        p[2] = abi.encode(key.currency1, uint256(0), false);
        p[3] = abi.encode(key.currency0, owner);
        p[4] = abi.encode(key.currency1, owner);
        bytes memory actions =
            abi.encodePacked(uint8(MINT_POSITION), uint8(SETTLE), uint8(SETTLE), uint8(SWEEP), uint8(SWEEP));
        positionManager.modifyLiquidities(abi.encode(actions, p), block.timestamp);
        positionManager.subscribe(tokenId, adapter, "");
    }

    function _burn(PoolKey calldata key, uint256 tokenId) internal {
        bytes[] memory p = new bytes[](2);
        p[0] = abi.encode(tokenId, uint128(0), uint128(0), bytes(""));
        p[1] = abi.encode(key.currency0, key.currency1, owner);
        positionManager.modifyLiquidities(
            abi.encode(abi.encodePacked(uint8(BURN_POSITION), uint8(TAKE_PAIR)), p), block.timestamp
        );
    }

    function _pull(Currency c, uint256 amount) internal {
        if (!IERC20Minimal(Currency.unwrap(c)).transferFrom(owner, address(positionManager), amount)) {
            revert TransferFailed();
        }
    }
}
