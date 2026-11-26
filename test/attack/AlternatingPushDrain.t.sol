// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {VaultFactory} from "../../src/vault/VaultFactory.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract AlternatingPushDrainTest is AttackBase {
    struct Drain {
        int256 vault;
        int256 pusher;
        uint256 v0;
        uint256 secs;
        uint256 races;
    }

    function _launch(uint24 fee, int24 sp, uint32 h, uint32 mw) internal {
        _bootEnv();
        minU = TickMath.minUsableTick(sp);
        maxU = TickMath.maxUsableTick(sp);
        VaultFactory.Params memory p =
            _params(PoolKey(currency0, currency1, fee, sp, IHooks(address(hook))), -sp, sp, 10e18);
        p.horizon = h;
        p.markWindow = mw;
        p.maxWidth = 40 * sp;
        p.sqrtPriceX96 = _sq(0);
        vault = _createWith(CURATOR, p, 0);
        hkey = vault.poolKey();
        hid = vault.poolId();
        _fund(CURATOR);
        _next(h > 16 minutes ? h + 1 : 16 minutes);
    }

    function _to(int24 t, bool hold) internal {
        _swTo(hkey, hid, _sq(t));
        if (hold) _rotate(t);
        else _next(1);
    }

    function _endRace() internal {
        _at(_vaultRace().end + 1);
        vault.accrue();
    }

    /// The races of one up-and-down pair that ran before the curator was fired.
    function _pair(int24 sp, bool hold) internal returns (uint256) {
        int24 step = sp + vault.maxStep();
        int24 edge = step / sp * sp;
        _to(step + 1, hold);
        ScoredVault.ExecOut memory o = _move(-sp, sp, 10);
        assertEq(o.tickUpper, edge, "a bid one step above the vault's range at the market");
        assertEq(o.liquidity != 0 && o.sideLiquidity == 0, true);
        _swTo(hkey, hid, _sq(o.tickLower));
        _endRace();
        if (vault.fired()) return 1;
        _to(edge - 2 * sp - vault.maxStep() - 1, hold);
        o = _move(-sp, sp, 10);
        assertEq(o.tickLower, -sp, "and back at the market, one-sided, unfilled");
        assertEq(o.tickUpper, sp);
        _endRace();
        return 2;
    }

    function _drain(uint24 fee, int24 sp, uint32 h, uint32 mw, bool hold, uint256 cycles)
        internal
        returns (Drain memory d)
    {
        _launch(fee, sp, h, mw);
        uint160 sm = _sq(0);
        d.v0 = planner.vaultValue(address(vault), sm);
        (uint256 t0, uint256 t1) = _wallet();
        uint256 start = _now();
        for (uint256 i; i < cycles && !vault.fired(); i++) {
            d.races += _pair(sp, hold);
        }
        if (vault.fired()) vault.fire();
        d.secs = _now() - start;
        d.vault = int256(planner.vaultValue(address(vault), sm)) - int256(d.v0);
        d.pusher = _pnl(t0, t1, sm);
    }

    function _log(string memory s, Drain memory d, uint256 cycles) internal {
        console2.log(s);
        _pct("  vault change over all races, % of V", d.vault, d.v0);
        _pct("  pusher, % of V", d.pusher, d.v0);
        _pct("  vault change per two races, % of V", d.vault / int256(cycles), d.v0);
        console2.log("  seconds per two races, test clock (draw at c + 10)", d.secs / cycles);
        console2.log("  races run, fired", d.races, vault.fired());
    }

    function test_theAlternatingPush_drainsAStepEveryTwoRaces_1day30bp() public {
        Drain memory d = _drain(3000, 60, 1 days, 30 minutes, true, 4);
        _log("1 day, 30 bp, step 480, four up-and-down pairs, no other liquidity", d, 4);
        assertEq(d.races, 8, "its record never falls 3% below its best");
        assertApproxEqAbs(d.vault * 1e4 / int256(d.v0), -1559, 25, "-15.6% of V in eight races, -3.9% every two");
        assertGe(d.pusher, -d.vault * 97 / 100, "the pusher takes what the vault loses");
    }

    function test_theAlternatingPush_drainsAStepEveryTwoRaces_10minutes5bp() public {
        Drain memory d = _drain(500, 10, 10 minutes, 150, false, 4);
        _log("10 minutes, 5 bp, step 40, four pairs, no anchor hold", d, 4);
        assertEq(d.races, 8);
        assertApproxEqAbs(d.vault * 1e4 / int256(d.v0), -122, 5, "-1.22% of V in eight races, -0.30% every two");
        assertGe(d.pusher, -d.vault * 97 / 100);
    }

    /// The drain writes fair losses on the 7-day vault's record, so the curator is fired part way and anyone parks the
    /// vault; before firing, the same four pairs took 28.7% of V in eight races.
    function test_theAlternatingPush_drainsAStepEveryTwoRaces_7days60bp() public {
        Drain memory d = _drain(6000, 120, 7 days, 30 minutes, true, 4);
        _log("7 days, 60 bp, step 1,000, four pairs or until fired", d, 4);
        assertTrue(vault.parked(), "fired and parked part way");
        assertEq(d.races, 5, "fired after five races");
        assertApproxEqAbs(d.vault * 1e4 / int256(d.v0), -2227, 40, "-22.3% of V, where eight races took -28.7%");
        assertGe(d.pusher, -d.vault * 97 / 100);
        int256 v = d.vault;
        uint256 s = vm.snapshotState();
        _swTo(hkey, hid, _sq(5000));
        _swTo(hkey, hid, _sq(-5000));
        _swTo(hkey, hid, _sq(0));
        assertEq(
            int256(planner.vaultValue(address(vault), _sq(0))) - int256(d.v0), v, "a parked vault is drained no more"
        );
        vm.revertToStateAndDelete(s);
    }
}
