// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {AttackBase as AttackBase} from "../utils/AttackBase.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract ScorecardPinVaultTest is AttackBase {
    function _pin(RefereeLens.Card memory k, uint256 verdict, uint256 flags, int256 trade, int256 cons) internal pure {
        assertEq(k.verdict, verdict, "verdict");
        assertEq(k.flags & ~uint256(8), flags, "flags, the removed bit aside");
        assertEq(k.trade, trade, "trade");
        assertEq(k.cons, cons, "cons");
    }

    function _noiseTwo() internal {
        for (uint256 i; i < 8; i++) {
            _next(2 hours);
            _sw(hkey, i % 2 == 0, -3e16);
        }
    }

    function test_pin_vaultRace() public {
        _world(3000, 60, 600, 20e18);
        _next(1);
        _move(-300, 300, 10);
        _noiseTwo();
        _swTo(hkey, hid, _sq(420));
        RefereeLens.Card memory k = _settleVault();
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        _pin(k, 1, 526401, 251026598289359, 251026598289355);
        assertEq(k.realValue, 599815981321607861);
        assertEq(t0 + t1, 427383795501529);
        assertEq(f0 + f1, 619620298692190);
        (int256 cum,) = lens.series(address(vault));
        assertEq(cum, 0, "the first move after launch counts no gain");
    }

    function test_pin_lapse() public {
        _world(3000, 60, 600, 20e18);
        _next(1);
        _rotate(300);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 231);
        vault.lapse();
        _noiseTwo();
        RefereeLens.Card memory k = _settleVault();
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        _pin(k, 2, 557089, -793145484434973, -820274476414750);
        assertEq(k.realValue, 597730619243224942);
        assertEq(t0 + t1, 0);
        assertEq(f0 + f1, 239999999999992);
        (int256 cum,) = lens.series(address(vault));
        assertEq(cum, -820274476414750);
    }
}

contract ScorecardPinOutsideTest is RefereeBase {
    function setUp() public {
        _boot();
    }

    function test_pin_outsideRace() public {
        _seatAll(false, 2);
        _openRace(1, false);
        for (uint256 i; i < 6; i++) {
            _next(2 hours);
            _sw(hkey, i % 2 == 0, -1e16);
        }
        _at(lens.race(hid, 1).end + 1);
        hook.settle(address(own[1]));
        RefereeLens.Card memory k = lens.card(address(own[1]), 0);
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 1);
        (uint256 f0, uint256 f1) = lens.realFees(hid, 1);
        assertEq(k.verdict, 2);
        assertEq(k.flags & ~uint256(8), 10241, "unpaid and, first race after enrolment, unseasoned");
        assertEq(k.trade, -13352295319620);
        assertEq(k.cons, -14310652561714);
        assertEq(k.realValue, 671512823576562266);
        assertEq(t0 + t1, 30557878279552);
        assertEq(f0 + f1, 27457627118640);
        (int256 cum,) = lens.series(address(own[1]));
        assertEq(cum, -14310652561714);
    }
}
