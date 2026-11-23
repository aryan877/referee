// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract GasStarvedReplayTest is RefereeBase {
    function setUp() public {
        _boot();
    }

    function _starve(uint256 seats) internal returns (uint256 found, uint256 full, uint256 least) {
        _seatAll(true, seats);
        for (uint256 j; j < seats; j++) {
            _openRace(j, true);
        }
        for (int24 t = -960; t <= 120; t += 60) {
            _lp(hkey, t, t + 60, 1e15, bytes32(uint256(int256(1000 + t))));
        }
        _next(12);
        _sw(hkey, true, -1);
        _next(12);
        uint160 target = TickMath.getSqrtPriceAtTick(-900);
        SwapParams memory p = SwapParams({zeroForOne: true, amountSpecified: -1e30, sqrtPriceLimitX96: target});
        PoolSwapTest.TestSettings memory ts = PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false});
        (uint256 tw0,,,) = _credit(0);
        uint256 s0 = vm.snapshotState();
        swapRouter.swap(hkey, p, ts, "");
        full = vm.lastCallGas().gasTotalUsed;
        vm.revertToStateAndDelete(s0);
        for (uint256 g = full + 40_000; g + 200_000 >= full + 40_000 && found == 0; g -= 250) {
            uint256 snap = vm.snapshotState();
            try swapRouter.swap{gas: g}(hkey, p, ts, "") {
                least = g;
                (uint256 tw1,,,) = _credit(0);
                if (_flags(0) & F_APPROX != 0 && tw1 == tw0) found = g;
            } catch {}
            vm.revertToStateAndDelete(snap);
        }
    }

    function test_aGasStarvedReplay_dropsOneSwapsCredit_stated() public {
        (uint256 found, uint256 full, uint256 least) = _starve(1);
        console2.log("one seat: gas with the replay starved (0: none found), the full swap, least gas it landed on");
        console2.log(found, full, least);
        assertEq(
            found, 0, "in this world a gas search does not reach it; if it did, one swap's credit drops from both arms"
        );
    }
}
