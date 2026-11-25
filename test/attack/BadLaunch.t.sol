// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract BadLaunchTest is AttackBase {
    uint256 constant Lv = 1000e18;

    struct Out {
        uint256 pay;
        uint256 v0;
        RefereeLens.Card card;
    }

    uint256 seedShares;

    function _launchAt(int24 lo, int24 hi, uint256 others) internal {
        _bootEnv();
        vault = _create(CURATOR, hkey, lo, hi, 10e18);
        _fund(CURATOR);
        _fund(ALICE);
        _fund(BOB);
        if (others != 0) _lp(hkey, minU, maxU, uint128(others), S_FULL);
        _next(HZN + 1);
        _deposit(ALICE, 990e18);
        seedShares = vault.balanceOf(CURATOR);
        _next(1);
    }

    function _naturalStep(int24 lo, uint256 nat, uint256 v0) internal view returns (int24) {
        uint256 lr = vault.position(0).liquidity;
        (uint160 sp,) = _spot();
        uint256 perTick = FullMath.mulDiv(FullMath.mulDiv(lr, sp, 1 << 96), 3000 * 5, 1e6 * 1e5);
        uint256 d = perTick == 0 ? 1 : FullMath.mulDiv(v0, nat, 1e6) / 16 / perTick;
        if (d == 0) d = 1;
        if (d > 200) d = 200;
        uint256 room = uint256(int256(-lo));
        if (room > 30 && d > room - 30) d = room - 30;
        return int24(int256(d));
    }

    function _swing(int24 t0, int24 d) internal {
        for (uint256 i; i < 16; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? t0 + d : t0 - d));
        }
        _next(60);
        _swTo(hkey, hid, _sq(t0));
    }

    function _payNow() internal view returns (uint256) {
        uint256 sh = vault.balanceOf(address(vault)) + vault.balanceOf(CURATOR) - seedShares;
        return sh == 0 ? 0 : _shareValue(sh);
    }

    function _badLaunch(int24[2] memory launch, int24[2] memory move, uint256 others, uint256 nat, int24 drift)
        internal
        returns (Out memory o)
    {
        _launchAt(launch[0], launch[1], others);
        _move(move[0], move[1], 10);
        RefereeLens.Race memory r = _vaultRace();
        (uint160 s0, int24 t0) = _spot();
        o.v0 = planner.vaultValue(address(vault), s0);
        _swing(t0, _naturalStep(move[0], nat, o.v0));
        for (int24 k = 1; drift != 0 && k <= 4; k++) {
            _next(1 days);
            _swTo(hkey, hid, _sq(t0 + drift * k / 4));
        }
        if (_now() <= r.end) _at(r.end + 1);
        vault.accrue();
        o.card = lens.card(address(vault), lens.cards(address(vault)) - 1);
        o.pay = _payNow();
    }

    function _launchCase(int24[2] memory launch, int24[2] memory move, uint256 others, uint256 nat, int24 drift)
        internal
        returns (Out memory bad, Out memory std)
    {
        uint256 s = vm.snapshotState();
        bad = _badLaunch(launch, move, others, nat, drift);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        std = _badLaunch([int24(-600), int24(600)], move, others, nat, drift);
        vm.revertToStateAndDelete(s);
        console2.log("pay after the first move: bad launch, standard launch (ppm of the vault)");
        console2.log(bad.pay * 1e6 / bad.v0, std.pay * 1e6 / std.v0);
        assertEq(bad.card.flags & Layout.F_UNSEASONED, Layout.F_UNSEASONED, "the launch range was never raced");
        assertLe(bad.pay, std.pay + bad.v0 / 1e6, "a bad launch earns nothing over a standard one");
    }

    function test_aBadLaunchOffCentre_thenARecentre_earnsNothing() public {
        (Out memory bad,) =
            _launchCase([int24(240), int24(1500)], [int24(-600), int24(600)], 10 * Lv, 1000, int24(1000));
        assertEq(bad.card.verdict, Layout.WIN, "the move beat the launch range");
        assertEq(bad.pay, 0, "before: 249 ppm of the vault");
    }

    function test_aBadLaunchAbove_thenAWideMove_earnsNothing() public {
        _launchCase([int24(900), int24(2100)], [int24(-1200), int24(1200)], 10 * Lv, 3600, int24(1000));
    }

    function test_aBadLaunchBelow_thenAWideMove_earnsNothing() public {
        _launchCase([int24(-1500), int24(-300)], [int24(-1200), int24(1200)], 2 * Lv, 3600, int24(-1000));
    }

    function test_aNarrowLaunch_thenARecentre_earnsNothing() public {
        _launchCase([int24(240), int24(360)], [int24(-600), int24(600)], 10 * Lv, 1000, int24(0));
    }

    function test_theSecondMove_isSeasonedAgain() public {
        _launchAt(-600, 600, 10 * Lv);
        _move(-900, 300, 10);
        assertEq(_vaultRace().flags & Layout.F_UNSEASONED, Layout.F_UNSEASONED, "first move after launch");
        assertEq(lens.seat(hid, 0).heldSince, _now(), "the moved-to holding is held from the move");
        _at(_vaultRace().end + 1);
        vault.accrue();
        _next(1);
        _move(-600, 600, 10);
        assertEq(_vaultRace().flags & Layout.F_UNSEASONED, 0, "its twin was the real arm of a full race");
    }

    struct Park {
        int256 loss;
        int256 gain;
        uint256 pay;
        uint256 payStayed;
    }

    function _parkWorld(int24[2] memory bad, uint256 others, int24 d, bool park)
        internal
        returns (int256 d1, int256 d2, uint256 pay)
    {
        _launchAt(-600, 600, others);
        _move(-900, 300, 10);
        (, int24 t0) = _spot();
        _swing(t0, d);
        _at(_vaultRace().end + 1);
        vault.accrue();
        (int256 c0,) = lens.series(address(vault));
        _next(1 hours);
        if (park) {
            _move(bad[0], bad[1], 10);
            _swing(t0, d);
            _at(_vaultRace().end + 1);
        } else {
            _blocks(10);
            _swing(t0, d);
            _next(1 days);
        }
        vault.accrue();
        (int256 c1,) = lens.series(address(vault));
        _next(1 hours);
        _move(-900, 300, 10);
        _swing(t0, d);
        _at(_vaultRace().end + 1);
        vault.accrue();
        (int256 c2,) = lens.series(address(vault));
        (d1, d2, pay) = (c1 - c0, c2 - c1, _payNow());
    }

    function _park(int24[2] memory bad, uint256 others, int24 d) internal returns (Park memory p) {
        uint256 s = vm.snapshotState();
        (p.loss, p.gain, p.pay) = _parkWorld(bad, others, d, true);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        (,, p.payStayed) = _parkWorld(bad, others, d, false);
        vm.revertToStateAndDelete(s);
    }

    function test_aParkInABadRange_thenTheMoveBack_neverNetsAGain() public {
        Park memory p = _park([int24(-60), int24(2340)], 10 * Lv, 600);
        console2.log("parked race's result, the move back's counted gain (1e18 = the holding)");
        console2.logInt(p.loss);
        console2.logInt(p.gain);
        assertLt(p.loss, 0, "the parked race is a loss");
        assertGt(p.gain, 0, "the move back is a counted gain");
        assertLe(p.gain, -p.loss, "the loss taken first outweighs the gain it then earns");
        assertLe(p.pay, p.payStayed, "parking pays nothing over staying put");
    }

    function testFuzz_aParkInABadRange_thenTheMoveBack_neverNetsAGain(uint256 which, uint256 dep, uint256 swing)
        public
    {
        int24[2][6] memory bads = [
            [int24(-60), int24(60)],
            [int24(-60), int24(1140)],
            [int24(-1140), int24(60)],
            [int24(-60), int24(2340)],
            [int24(-2340), int24(60)],
            [int24(-300), int24(300)]
        ];
        Park memory p =
            _park(bads[bound(which, 0, 5)], [2 * Lv, 10 * Lv][bound(dep, 0, 1)], int24(int256(bound(swing, 60, 600))));
        if (p.loss < 0 && p.gain > 0) assertLe(p.gain, -p.loss, "the loss taken first outweighs the gain");
        assertLe(p.pay, p.payStayed + 1e6, "parking pays nothing over staying put");
    }
}
