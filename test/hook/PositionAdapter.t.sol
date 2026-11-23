// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PositionInfo} from "@uniswap/v4-periphery/src/libraries/PositionInfoLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {PositionAdapter} from "../../src/PositionAdapter.sol";
import {PositionLP, IPositionManagerActions} from "../../script/PositionLP.sol";
import {PositionBase} from "../utils/PositionBase.sol";

contract PositionAdapterTest is PositionBase {
    function setUp() public {
        _bookWorld(20e18);
    }

    function test_aBook_holdsTheOwnersSubscribedTokens_atMostTwo() public {
        uint256 a = _mint(lp, -600, 600, 1e18);
        uint256 b = _mint(lp, -1200, 1200, 1e18);
        (uint256 x, uint256 y) = positions.book(NFT);
        assertEq(x, a);
        assertEq(y, b);
        (address heldBy, IRefereeSource.PositionRef[] memory r) = positions.positions(NFT);
        assertEq(heldBy, address(posm), "the PoolManager owner is the PositionManager");
        assertEq(r.length, 2);
        assertEq(r[0].tickLower, -600);
        assertEq(r[1].tickUpper, 1200);
        assertEq(r[0].salt, bytes32(a), "the salt is the token id");
        assertEq(positions.keptPips(NFT), 1e6);
        (uint256 i0, uint256 i1) = positions.idle(NFT);
        assertEq(i0 + i1, 0);
        vm.prank(NFT);
        vm.expectRevert();
        lp.mint(hkey, -60, 60, 1e18);
    }

    function test_aBook_staysInOnePool() public {
        _mint(lp, -600, 600, 1e18);
        PoolKey memory other = PoolKey(currency0, currency1, 500, 10, IHooks(address(0)));
        manager.initialize(other, P0);
        vm.prank(NFT);
        vm.expectRevert();
        lp.mint(other, -600, 600, 1e18);
    }

    function test_onlyThePositionManager_callsTheBook() public {
        uint256 a = _mint(lp, -600, 600, 1e18);
        vm.expectRevert(PositionAdapter.NotPositionManager.selector);
        positions.notifySubscribe(a, "");
        vm.expectRevert(PositionAdapter.NotPositionManager.selector);
        positions.notifyUnsubscribe(a);
        vm.expectRevert(PositionAdapter.NotPositionManager.selector);
        positions.notifyBurn(a, NFT, PositionInfo.wrap(0), 0, BalanceDelta.wrap(0));
        vm.expectRevert(PositionAdapter.NotPositionManager.selector);
        positions.notifyModifyLiquidity(a, 0, BalanceDelta.wrap(0));
    }

    function test_unsubscribeTransferAndBurn_dropTheToken() public {
        uint256 a = _mint(lp, -600, 600, 1e18);
        uint256 b = _mint(lp, -1200, 1200, 1e18);
        vm.prank(NFT);
        posm.unsubscribe(a);
        (uint256 x, uint256 y) = positions.book(NFT);
        assertEq(x, b);
        assertEq(y, 0);
        vm.prank(NFT);
        posm.transferFrom(NFT, NFT2, b);
        (x,) = positions.book(NFT);
        assertEq(x, 0, "a transfer unsubscribes");
        assertFalse(positions.accepts(NFT), "an empty book is not accepted");
        uint256 c = _mint(lp, -600, 600, 1e18);
        vm.prank(NFT);
        lp.burn(hkey, c);
        (x,) = positions.book(NFT);
        assertEq(x, 0, "a burn notifies and drops the token");
    }

    function _loseNotice(uint256 id) internal {
        vm.store(address(positions), keccak256(abi.encode(id, uint256(1))), bytes32(0));
    }

    function test_aLostUnsubscribeNotice_neverCountsSomeoneElsesPosition() public {
        uint256 a = _mint(lp, -600, 600, 1e18);
        _loseNotice(a);
        vm.prank(NFT);
        posm.transferFrom(NFT, NFT2, a);
        (address heldBy, IRefereeSource.PositionRef[] memory r) = positions.positions(NFT);
        assertEq(heldBy, address(posm));
        assertEq(r.length, 0, "the token is read only while owned by the owner");
        assertGt(positions.books(NFT) & type(uint96).max, 0, "the stale id is still in the packed book");
    }

    function test_aLostTransferNotice_neverCountsATokenResubscribedByItsNewOwner() public {
        uint256 a = _mint(lp, -600, 600, 1e18);
        _loseNotice(a);
        vm.prank(NFT);
        posm.transferFrom(NFT, NFT2, a);
        vm.prank(NFT2);
        posm.subscribe(a, address(positions), "");
        (, IRefereeSource.PositionRef[] memory r) = positions.positions(NFT);
        assertEq(r.length, 0, "subscribed here, but no longer the old owner's");
        (, r) = positions.positions(NFT2);
        assertEq(r.length, 1, "it is the new owner's");
    }

    function test_aLostUnsubscribeNotice_neverCountsAnUnsubscribedPosition() public {
        uint256 a = _mint(lp, -600, 600, 1e18);
        _loseNotice(a);
        vm.prank(NFT);
        posm.unsubscribe(a);
        (, IRefereeSource.PositionRef[] memory r) = positions.positions(NFT);
        assertEq(r.length, 0, "the token is read only while subscribed here");
    }

    function test_aLiquidityChangeInThisBlock_isNotAccepted() public {
        uint256 a = _mint(lp, -600, 600, 2e18);
        _next(1);
        assertTrue(positions.accepts(NFT));
        bytes[] memory p = new bytes[](2);
        p[0] = abi.encode(a, uint256(1e18), uint128(0), uint128(0), bytes(""));
        p[1] = abi.encode(currency0, currency1, NFT);
        vm.prank(NFT);
        posm.modifyLiquidities(abi.encode(abi.encodePacked(uint8(0x01), uint8(0x11)), p), block.timestamp);
        assertFalse(positions.accepts(NFT), "a decrease in this block makes the book fresh");
        _next(1);
        assertTrue(positions.accepts(NFT));
    }

    function test_anEmptiedBook_isNotAcceptedInLaterBlocks() public {
        uint256 a = _mint(lp, -600, 600, 1e18);
        vm.prank(NFT);
        lp.burn(hkey, a);
        _next(1);
        assertFalse(positions.accepts(NFT), "a burned token leaves no book behind");
    }

    function test_aBookChangedInThisBlock_isNotAccepted() public {
        _mint(lp, -600, 600, 1e18);
        assertFalse(positions.accepts(NFT));
        _next(1);
        assertTrue(positions.accepts(NFT));
    }

    function test_tokenIdsWiderThanTheSaltField_areRefused() public {
        vm.store(address(posm), bytes32(uint256(_nextTokenIdSlot())), bytes32(uint256(1) << 48));
        assertEq(posm.nextTokenId(), uint256(1) << 48);
        vm.prank(NFT);
        vm.expectRevert();
        lp.mint(hkey, -600, 600, 1e18);
        vm.store(address(posm), bytes32(uint256(_nextTokenIdSlot())), bytes32(uint256(type(uint48).max)));
        vm.prank(NFT);
        assertEq(lp.mint(hkey, -600, 600, 1e18), type(uint48).max, "the widest id that fits the salt field");
    }

    function _nextTokenIdSlot() internal view returns (uint256 s) {
        uint256 want = posm.nextTokenId();
        for (; s < 64; s++) {
            if (uint256(vm.load(address(posm), bytes32(s))) == want) return s;
        }
        revert("slot");
    }
}
