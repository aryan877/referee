// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {IRefereeAdapter} from "../../src/interfaces/IRefereeAdapter.sol";

interface IModuleLike {
    struct Range {
        int24 lowerTick;
        int24 upperTick;
    }

    function getRanges() external view returns (Range[] memory);
    function token0() external view returns (address);
    function token1() external view returns (address);
    function managerBalance0() external view returns (uint256);
    function managerBalance1() external view returns (uint256);
    function managerFeePIPS() external view returns (uint256);
}

contract MockArrakisAdapter is IRefereeAdapter {
    function accepts(address) external pure returns (bool) {
        return true;
    }

    function positions(address m) external view returns (address, PositionRef[] memory r) {
        IModuleLike.Range[] memory g = IModuleLike(m).getRanges();
        r = new PositionRef[](g.length);
        for (uint256 k; k < g.length; k++) {
            r[k] = PositionRef(g[k].lowerTick, g[k].upperTick, bytes32(0));
        }
        return (m, r);
    }

    function idle(address m) external view returns (uint256, uint256) {
        IModuleLike a = IModuleLike(m);
        return (
            IERC20Minimal(a.token0()).balanceOf(m) - a.managerBalance0(),
            IERC20Minimal(a.token1()).balanceOf(m) - a.managerBalance1()
        );
    }

    function keptPips(address m) external view returns (uint24) {
        return uint24(1e6 - IModuleLike(m).managerFeePIPS());
    }
}
