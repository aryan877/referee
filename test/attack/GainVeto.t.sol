// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract GainVetoTest is AttackBase {
    struct Out {
        uint256 pay;
        uint256 cost;
        uint256 left;
        RefereeLens.Card card;
    }

    function _grief(uint256 flash, int256 amt, bool up) internal returns (uint256 cost) {
        (uint160 s0,) = _spot();
        (uint256 w0, uint256 w1) = _wallet();
        (uint256 a0, uint256 a1) = _bal(ALICE);
        uint256 sh = flash * vault.totalSupply();
        if (sh != 0) _deposit(ALICE, sh);
        _sw(hkey, !up, amt);
        _swTo(hkey, hid, s0);
        if (sh != 0) _withdraw(ALICE, sh);
        (uint256 b0, uint256 b1) = _bal(ALICE);
        int256 p = _pnl(w0, w1, s0) + _worth(int256(b0) - int256(a0), int256(b1) - int256(a1), s0);
        cost = p < 0 ? uint256(-p) : 0;
    }

    function _race(bool attack, uint256 flash, int256 amt, bool up) internal returns (Out memory o) {
        _world(3000, 60, 600, 20e18);
        _raceTheLaunch();
        _move(-1200, 1200, 10);
        _noise(8, 1 hours, -1e17);
        _swTo(hkey, hid, _sq(300));
        _next(60);
        if (attack) o.cost = _grief(flash, amt, up);
        o.left = _leftCredit(0);
        _next(60);
        _swTo(hkey, hid, _sq(900));
        o.card = _settleVault();
        o.pay = _shareValue(vault.balanceOf(address(vault)));
    }

    function _both(uint256 flash, int256 amt, bool up) internal returns (Out memory b, Out memory a) {
        uint256 s = vm.snapshotState();
        b = _race(false, 0, 0, true);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        a = _race(true, flash, amt, up);
        vm.revertToStateAndDelete(s);
    }

    function test_aFlashDepositAndADustSwap_moveThePayOnlyByTheDustsOwnFee() public {
        (Out memory b, Out memory a) = _both(20, -1e6, true);
        console2.log("pay with no attack, pay after a 20x flash deposit and a dust swap (before the fix: 38 wei less)");
        console2.log(b.pay, a.pay, a.cost);
        assertEq(b.card.verdict, Layout.WIN);
        assertGt(b.pay, 0, "the race is a paid win");
        assertEq(a.left, 0, "here the flash makes no step thin");
        assertEq(a.card.flags, b.card.flags, "and sets no flag here");
        assertApproxEqAbs(a.pay, b.pay, 1e6, "the dust's own fee is the only change");
    }

    function test_aBoughtCut_costsAtLeastATwentiethOfThePayItTakes() public {
        (Out memory b, Out memory a) = _both(20, -3e18, true);
        console2.log("pay with no attack, pay after a 20x flash deposit and a 3e18 swap there and back, griefer's cost");
        console2.log(b.pay, a.pay, a.cost);
        assertLt(a.pay, b.pay, "a large thin swap takes pay");
        assertLe(b.pay - a.pay, 20 * a.cost, "but never more than twenty times what it cost");
    }

    function testFuzz_aBoughtCut_costsAtLeastATwentiethOfThePayItTakes(uint256 flash, uint256 amt, bool up) public {
        flash = bound(flash, 0, 200);
        amt = bound(amt, 1e6, 3e19);
        (Out memory b, Out memory a) = _both(flash, -int256(amt), up);
        assertLe(a.pay, b.pay + a.cost + 1e6, "pay above the plain race is at most what the griefer paid");
        if (a.pay < b.pay) assertLe(b.pay - a.pay, 20 * a.cost + 1e6, "pay taken is at most twenty times what it paid");
    }
}
