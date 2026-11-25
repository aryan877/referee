// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ISubscriber} from "@uniswap/v4-periphery/src/interfaces/ISubscriber.sol";
import {PositionInfo} from "@uniswap/v4-periphery/src/libraries/PositionInfoLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IPositionAdapter} from "../interfaces/IPositionAdapter.sol";

interface IPositionManagerViews {
    /// @notice The owner of an NFT.
    function ownerOf(uint256 tokenId) external view returns (address);
    /// @notice The subscriber an NFT notifies.
    function subscriber(uint256 tokenId) external view returns (address);
    /// @notice An NFT's pool and range.
    function positionInfo(uint256 tokenId) external view returns (PositionInfo);
}

/// @notice Lets the referee watch an owner's Uniswap v4 PositionManager positions: at most two NFTs in one pool, each
///         subscribed to this contract by its owner or an address the owner approved. Read-only for the hook; the
///         subscriber calls only keep the owner's book.
contract PositionAdapter is IPositionAdapter, ISubscriber {
    error NotPositionManager();
    error BookFull();
    error OtherPool();
    error IdTooLarge();

    uint256 internal constant MASK48 = type(uint48).max;
    uint256 internal constant CHANGED_BLOCK_SHIFT = 96;

    /// @notice The PositionManager whose NFTs this adapter books.
    address public immutable positionManager;

    /// @notice An owner's book: token ids in bits 0-47 and 48-95, the block it last changed in bits 96-159.
    mapping(address owner => uint256) public books;
    /// @notice The owner whose book holds a subscribed token.
    mapping(uint256 tokenId => address) public holderOf;

    constructor(address pm) {
        positionManager = pm;
    }

    modifier onlyPositionManager() {
        if (msg.sender != positionManager) revert NotPositionManager();
        _;
    }

    /// @notice Adds a token its owner (or an address approved for it) subscribed: at most two per owner, one pool.
    function notifySubscribe(uint256 tokenId, bytes memory) external onlyPositionManager {
        if (tokenId > MASK48) revert IdTooLarge();
        address owner = IPositionManagerViews(positionManager).ownerOf(tokenId);
        (uint256 first, uint256 second) = _live(owner, books[owner]);
        if (first != tokenId && second != tokenId) {
            if (first != 0 && second != 0) revert BookFull();
            uint256 other = first != 0 ? first : second;
            if (other != 0 && _pool(other) != _pool(tokenId)) revert OtherPool();
            if (first == 0) first = tokenId;
            else second = tokenId;
        }
        books[owner] = _pack(first, second);
        holderOf[tokenId] = owner;
    }

    /// @notice Drops a token on unsubscribe, which a transfer also triggers.
    function notifyUnsubscribe(uint256 tokenId) external onlyPositionManager {
        _drop(tokenId);
    }

    /// @notice Drops a burned token.
    function notifyBurn(uint256 tokenId, address, PositionInfo, uint256, BalanceDelta) external onlyPositionManager {
        _drop(tokenId);
    }

    /// @notice Marks the holder's book as changed in this block.
    function notifyModifyLiquidity(uint256 tokenId, int256, BalanceDelta) external onlyPositionManager {
        address owner = holderOf[tokenId];
        if (owner != address(0)) {
            books[owner] =
                (books[owner] & ((uint256(1) << CHANGED_BLOCK_SHIFT) - 1)) | (block.number << CHANGED_BLOCK_SHIFT);
        }
    }

    /// @notice An owner with a book none of whose tokens changed in this block.
    function accepts(address owner) external view returns (bool) {
        uint256 k = books[owner];
        return uint96(k) != 0 && uint64(k >> CHANGED_BLOCK_SHIFT) < block.number;
    }

    /// @notice The owner's subscribed tokens it still owns: PoolManager owner the PositionManager, salt the token id.
    function positions(address owner) external view returns (address, PositionRef[] memory r) {
        (uint256 first, uint256 second) = _live(owner, books[owner]);
        r = new PositionRef[]((first != 0 ? 1 : 0) + (second != 0 ? 1 : 0));
        uint256 at;
        if (first != 0) r[at++] = _ref(first);
        if (second != 0) r[at] = _ref(second);
        return (positionManager, r);
    }

    /// @notice An NFT owner's tokens outside its positions are not watched.
    function idle(address) external pure returns (uint256, uint256) {
        return (0, 0);
    }

    /// @notice An NFT owner keeps every fee its positions earn.
    function keptPips(address) external pure returns (uint24) {
        return 1e6;
    }

    /// @notice The token ids in an owner's book that it still owns and that are still subscribed here.
    function book(address owner) external view returns (uint256 first, uint256 second) {
        return _live(owner, books[owner]);
    }

    function _ref(uint256 id) internal view returns (PositionRef memory) {
        PositionInfo info = IPositionManagerViews(positionManager).positionInfo(id);
        return PositionRef(info.tickLower(), info.tickUpper(), bytes32(id));
    }

    function _pool(uint256 id) internal view returns (bytes25) {
        return IPositionManagerViews(positionManager).positionInfo(id).poolId();
    }

    function _live(address owner, uint256 book_) internal view returns (uint256 first, uint256 second) {
        first = _keep(owner, uint48(book_));
        second = _keep(owner, uint48(book_ >> 48));
        if (first == 0) (first, second) = (second, 0);
    }

    function _keep(address owner, uint256 id) internal view returns (uint256) {
        if (id == 0) return 0;
        IPositionManagerViews manager = IPositionManagerViews(positionManager);
        if (manager.subscriber(id) != address(this)) return 0;
        try manager.ownerOf(id) returns (address holder) {
            return holder == owner ? id : 0;
        } catch {
            return 0;
        }
    }

    function _drop(uint256 tokenId) internal {
        address owner = holderOf[tokenId];
        if (owner == address(0)) return;
        delete holderOf[tokenId];
        uint256 packed = books[owner];
        uint256 first = uint48(packed);
        uint256 second = uint48(packed >> 48);
        if (first == tokenId) first = 0;
        if (second == tokenId) second = 0;
        books[owner] = _pack(first, second);
    }

    function _pack(uint256 first, uint256 second) internal view returns (uint256) {
        return first | (second << 48) | (block.number << CHANGED_BLOCK_SHIFT);
    }
}
