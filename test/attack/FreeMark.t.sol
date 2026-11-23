// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract FreeMarkTest is AttackBase {
    function _feesAt(int24 t) internal view returns (uint256) {
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        return _value1(f0 - x0, f1 - x1, _sq(t));
    }

    function _freeMark(int24 mark) internal returns (uint256 realPct, uint256 mint, uint256 s, int256 cum) {
        _world(3000, 10, 600, 0);
        _raceTheLaunch();
        _move(-10, 10, 10);
        s = vault.totalSupply();
        (uint160 sp,) = _spot();
        uint256 v0 = planner.vaultValue(address(vault), sp);
        uint128 g = 10 * vault.position(0).liquidity;
        _lp(hkey, 290, 310, g, bytes32(uint256(99)));
        _next(60);
        _swTo(hkey, hid, _sq(299));
        _swTo(hkey, hid, _sq(300));
        _lpd(hkey, 290, 310, -int256(uint256(g)), bytes32(uint256(99)));
        _next(60);
        if (mark != 300) _swTo(hkey, hid, _sq(mark));
        _settleVault();
        realPct = FullMath.mulDiv(_feesAt(_vaultRace().centre), 1e18, v0);
        (cum,) = lens.series(address(vault));
        mint = vault.balanceOf(address(vault));
    }

    function test_aFreeMark_cannotPriceAFeeUp() public {
        (uint256 real, uint256 mint, uint256 s, int256 cum) = _freeMark(95_000);
        console2.log("real fee fraction, mint fraction (before: 1.000%, g 0.73)", real, FullMath.mulDiv(mint, 1e18, s));
        console2.logInt(cum);
        assertGt(cum, 0, "the fee really was earned");
        assertLe(uint256(cum), 5 * real, "a gain at most five times the fee, valued at the centre");
        assertLe(FullMath.mulDiv(mint, 1e18, s), real + real / 100, "pay at most the fee");
    }

    function test_aPushedMarkRaisesAGainOnlyToFiveTimesTheFee() public {
        uint256 snap = vm.snapshotState();
        (,,, int256 flat) = _freeMark(300);
        vm.revertToStateAndDelete(snap);
        snap = vm.snapshotState();
        (uint256 real,,, int256 high) = _freeMark(95_000);
        vm.revertToStateAndDelete(snap);
        (,,, int256 low) = _freeMark(-1000);
        console2.log("real fee fraction", real);
        console2.logInt(flat);
        console2.logInt(high);
        console2.logInt(low);
        assertLe(uint256(high), 5 * real + real / 100, "a push up reaches the cap and no further");
        assertLe(low, 0, "a price loss is a loss");
    }

    function test_theRaceStoresTheMovesCentre() public {
        _world(3000, 10, 600, 0);
        _swTo(hkey, hid, _sq(700));
        _next(HZN + 1);
        _swTo(hkey, hid, _sq(8000));
        _rotate(8000);
        _move(-10, 10, 10);
        assertEq(_vaultRace().centre, 600 + vault.maxStep(), "a bid's centre is its bound, not the pushed price");
    }

    function test_aNormalMovesCentre_isItsReference() public {
        _world(3000, 60, 600, 20e18);
        _next(1);
        _move(-120, 120, 10);
        assertEq(_vaultRace().centre, 300);
    }
}
