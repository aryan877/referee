// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PositionManager} from "@uniswap/v4-periphery/src/PositionManager.sol";
import {IAllowanceTransfer} from "permit2/src/interfaces/IAllowanceTransfer.sol";
import {IPositionDescriptor} from "@uniswap/v4-periphery/src/interfaces/IPositionDescriptor.sol";
import {IWETH9} from "@uniswap/v4-periphery/src/interfaces/external/IWETH9.sol";
import {PositionAdapter} from "../../src/PositionAdapter.sol";
import {PositionLP, IPositionManagerActions, IRefereeEnrol} from "../../script/PositionLP.sol";
import {AttackBase} from "./AttackBase.sol";

abstract contract PositionBase is AttackBase {
    address constant NFT = address(0x4E7F);
    address constant NFT2 = address(0x4E7F2);

    PositionManager posm;
    PositionAdapter positions;
    PositionLP lp;
    uint256 unsubscribeGas = 300_000;

    function _positionAdapter() internal override returns (address) {
        posm = new PositionManager(
            manager, IAllowanceTransfer(address(0)), unsubscribeGas, IPositionDescriptor(address(0)), IWETH9(address(0))
        );
        positions = new PositionAdapter(address(posm));
        return address(positions);
    }

    function _operator(address who) internal returns (PositionLP l) {
        l = new PositionLP(manager, IPositionManagerActions(address(posm)), address(positions), who);
        MockERC20(Currency.unwrap(currency0)).transfer(who, 1e28);
        MockERC20(Currency.unwrap(currency1)).transfer(who, 1e28);
        vm.startPrank(who);
        MockERC20(Currency.unwrap(currency0)).approve(address(l), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(l), type(uint256).max);
        posm.setApprovalForAll(address(l), true);
        vm.stopPrank();
    }

    function _mint(PositionLP l, int24 lo, int24 hi, uint128 liq) internal returns (uint256 id) {
        vm.prank(l.owner());
        id = l.mint(hkey, lo, hi, liq);
    }

    function _moveBook(PositionLP l, uint256 oldId, int24 lo, int24 hi, uint128 liq) internal returns (uint256 id) {
        vm.prank(l.owner());
        id = l.move(hkey, oldId, lo, hi, liq);
    }

    function _enrolBook(PositionLP l) internal returns (uint256 seat) {
        vm.prank(l.owner());
        seat = l.enrol(IRefereeEnrol(address(hook)), hkey);
    }

    function _bookWorld(uint256 others) internal {
        _world(3000, 60, 600, others);
        lp = _operator(NFT);
    }
}
