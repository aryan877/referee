// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract BlockBoundaryPushTest is AttackBase {
    function _oneSided(uint24 fee, int24 sp, uint256 others, bool token1) internal {
        _world(fee, sp, 600 / sp * sp, others);
        _swTo(hkey, hid, _sq(token1 ? int24(700) : int24(-700)));
        _next(HZN + 1);
        _swTo(hkey, hid, _sq(token1 ? int24(701) : int24(-701)));
        _next(1);
    }

    function _up(uint160 s, uint256 pips) internal pure returns (uint160) {
        return uint160(FullMath.mulDiv(s, 2e6 + pips, 2e6));
    }

    function _down(uint160 s, uint256 pips) internal pure returns (uint160) {
        return uint160(FullMath.mulDivRoundingUp(s, 2e6, 2e6 + pips));
    }

    function test_aPushToTheOldEdge_isRefusedInItsBlock() public {
        _oneSided(3000, 10, 2e18, true);
        uint256 c = _commitAt(-10, 10, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint256 v = planner.vaultValue(address(vault), _down(so, 3000));
        uint256 snap = vm.snapshotState();
        _swTo(hkey, hid, _up(so, 3000));
        _refused();
        vm.revertToStateAndDelete(snap);
        (uint256 t0, uint256 t1) = _wallet();
        _swTo(hkey, hid, _up(so, 750));
        _exec(EXEC);
        _swTo(hkey, hid, so);
        int256 p = _pnl(t0, t1, _down(so, 3000));
        _pct("the guard at the new edge, market at the band's edge, % of V; before +0.017 to +0.17", p, v);
        assertLe(p, int256(FullMath.mulDiv(v, 750, 2e6)) + 1e6);
    }

    function test_aPushDownOnAToken0Vault_atTheBandsEdge() public {
        _oneSided(3000, 10, 20e18, false);
        uint256 c = _commitAt(-30, 30, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint160 sm = _up(so, 3000);
        uint256 v = planner.vaultValue(address(vault), sm);
        uint256 snap = vm.snapshotState();
        _swTo(hkey, hid, _down(so, 3000));
        _refused();
        vm.revertToStateAndDelete(snap);
        (uint256 t0, uint256 t1) = _wallet();
        _swTo(hkey, hid, _down(so, 750));
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertGt(o.sideLower, _tick(hid), "the side range starts above the reference, not the pushed spot");
        assertGe(o.sideLower, (-701 / 10) * 10, "above the reference's own spacing");
        _swTo(hkey, hid, so);
        int256 p = _pnl(t0, t1, sm);
        _pct("a token0 vault at the new edge, % of V; before +0.109", p, v);
        assertLe(p, 1e6, "a one-sided vault: nothing for sale below the reference");
    }

    function test_theSideRange_startsBeyondTheHigherOrTheLower() public {
        _bootEnv();
        (int24 lo, int24 hi,) = planner.side(10, 295, 305, -100, 100, 1e12, 0, 0);
        assertEq(lo, 310, "token0 above the higher");
        assertEq(hi, 410);
        (lo, hi,) = planner.side(10, 305, 295, -100, 100, 1e12, 0, 0);
        assertEq(lo, 310);
        (lo, hi,) = planner.side(10, 295, 305, -100, 100, 0, 1e12, 0);
        assertEq(hi, 290, "token1 below the lower");
        assertEq(lo, 190);
        (lo, hi,) = planner.side(10, 305, 295, -100, 100, 0, 1e12, 0);
        assertEq(hi, 290);
    }

    function test_theGuardOnTheBlocksOpen_isAQuarterOfTheFee() public {
        _oneSided(3000, 10, 20e18, true);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint256 snap = vm.snapshotState();
        _swTo(hkey, hid, _up(so, 750));
        assertTrue(planner.plan(address(vault)).ok);
        vm.revertToStateAndDelete(snap);
        _swTo(hkey, hid, _up(so, 751));
        assertFalse(planner.plan(address(vault)).ok, "in its block");
        _rollTo(c + 11);
        assertTrue(planner.plan(address(vault)).ok, "a refused block retries: it opens where the swap left it");
    }

    struct Rem {
        uint24 fee;
        int24 sp;
        uint256 others;
        bool oneSided;
        int24 w;
    }

    function _remains(Rem memory x) internal returns (int256 vaultPct, int256 pusherPct) {
        _world(x.fee, x.sp, 600 / x.sp * x.sp, x.others);
        if (x.oneSided) {
            _swTo(hkey, hid, _sq(int24(700) / x.sp * x.sp + x.sp));
            _next(HZN + 1);
            (, int24 t) = _spot();
            _swTo(hkey, hid, _sq(t + 1));
            _next(1);
        }
        uint256 c = _commitAt(-x.w, x.w, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        uint256 g = x.fee < 6000 ? x.fee : 6000;
        uint160 sm = _down(so, g);
        uint256 v = planner.vaultValue(address(vault), sm);
        (uint256 t0, uint256 t1) = _wallet();
        _swTo(hkey, hid, _up(so, g));
        _rollTo(c + 11);
        assertTrue(planner.plan(address(vault)).ok, "one boundary, a whole fee from the reference");
        _exec(EXEC);
        _swTo(hkey, hid, so);
        vaultPct = (int256(planner.vaultValue(address(vault), sm)) - int256(v)) * 100e6 / int256(v);
        pusherPct = _pnl(t0, t1, sm) * 100e6 / int256(v);
    }

    function _rem(string memory s, Rem memory x) internal {
        uint256 snap = vm.snapshotState();
        (int256 a, int256 b) = _remains(x);
        vm.revertToStateAndDelete(snap);
        console2.log(s);
        emit log_named_decimal_int("  vault %", a, 6);
        emit log_named_decimal_int("  pusher %", b, 6);
    }

    function test_whatRemains_theMainRangeAtAPushOfTheFee_5bp_30bp() public {
        _rem("5 bp / 10, 50/50, +-20, others 2x", Rem(500, 10, 20e18, false, 20));
        _rem("5 bp / 10, one-sided, +-20, others 2x", Rem(500, 10, 20e18, true, 20));
        _rem("5 bp / 10, 50/50, +-20, no others", Rem(500, 10, 0, false, 20));
        _rem("30 bp / 10, 50/50, +-30, others 2x", Rem(3000, 10, 20e18, false, 30));
        _rem("30 bp / 10, one-sided, +-30, others 2x", Rem(3000, 10, 20e18, true, 30));
        _rem("30 bp / 10, 50/50, +-30, no others", Rem(3000, 10, 0, false, 30));
        _rem("30 bp / 60, 50/50, +-120, others 2x", Rem(3000, 60, 20e18, false, 120));
    }

    function test_whatRemains_theMainRangeAtAPushOfTheFee_60bp() public {
        _rem("60 bp / 10, 50/50, +-60, others 2x", Rem(6000, 10, 20e18, false, 60));
        _rem("60 bp / 10, one-sided, +-60, others 2x", Rem(6000, 10, 20e18, true, 60));
        _rem("60 bp / 10, 50/50, +-60, no others", Rem(6000, 10, 0, false, 60));
        _rem("60 bp / 120, 50/50, +-120, others 2x", Rem(6000, 120, 20e18, false, 120));
    }
}
