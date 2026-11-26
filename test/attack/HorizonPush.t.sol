// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {AttackBase} from "../utils/AttackBase.sol";

/// The paid-win world of `GainVeto.t.sol`: 0.3%, a 1-day horizon, a 30-minute mark window.
contract HorizonPushTest is AttackBase {
    uint256 constant HONEST = 0;
    uint256 constant SETTLE_FIRST = 1;
    uint256 constant SWAP_BACK_FIRST = 2;
    uint256 constant HELD = 3;

    struct Out {
        uint256 pay;
        int256 cost;
        int256 cum;
        uint256 drawdown;
        RefereeLens.Card card;
    }

    function _win(uint256 others, int256 amt) internal {
        _world(3000, 60, 600, others);
        _raceTheLaunch();
        _move(-1200, 1200, 10);
        _noise(8, 1 hours, amt);
        _swTo(hkey, hid, _sq(300));
        _next(60);
        _next(60);
        _swTo(hkey, hid, _sq(900));
    }

    /// SETTLE_FIRST and SWAP_BACK_FIRST push in the last block before H, then settle or swap back first in the block at
    /// H; HELD pushes at H - 5 minutes, the start of the short window of a 30-minute mark window, and holds it to H.
    function _run(uint256 mode, int24 push, uint256 others, int256 amt) internal returns (Out memory o) {
        _win(others, amt);
        uint256 end = _vaultRace().end;
        _at(mode == HELD ? end - 5 minutes : end - 12);
        (uint160 s0, int24 t0) = _spot();
        if (mode == HONEST) {
            _at(end);
            vault.accrue();
        } else {
            (uint256 w0, uint256 w1) = _wallet();
            _swTo(hkey, hid, _sq(t0 + push));
            _at(end);
            if (mode == SWAP_BACK_FIRST) {
                _swTo(hkey, hid, s0);
                vault.accrue();
            } else {
                vault.accrue();
                _swTo(hkey, hid, s0);
            }
            o.cost = -_pnl(w0, w1, s0);
        }
        o.card = lens.card(address(vault), lens.cards(address(vault)) - 1);
        o.pay = _shareValue(vault.balanceOf(address(vault)));
        (o.cum,) = lens.series(address(vault));
        o.drawdown = vault.drawdown();
    }

    function _log(string memory n, Out memory o) internal pure {
        console2.log(n);
        console2.log("  verdict, flags, F_MARK set", o.card.verdict, o.card.flags, o.card.flags & Layout.F_MARK != 0);
        console2.log("  markTick, tickAtH");
        console2.logInt(o.card.markTick);
        console2.logInt(o.card.tickAtH);
        console2.log("  pay value (token1 wei)", o.pay);
        console2.log("  series cum, pusher cost (token1 wei)");
        console2.logInt(o.cum);
        console2.logInt(o.cost);
    }

    /// The push still moves the 30-minute mark by its size times 12 / 1800 seconds, and its own swap pays the vault fees.
    function _keeps(Out memory a, Out memory b, string memory n) internal pure {
        assertEq(a.card.flags & Layout.F_MARK, 0, n);
        assertEq(a.card.verdict, Layout.WIN, n);
        assertApproxEqAbs(a.card.markTick, b.card.markTick, 2, n);
        assertGe(a.pay, b.pay - b.pay / 100, n);
        assertLe(a.drawdown, b.drawdown, n);
    }

    function test_aOneBlockPushAcrossTheHorizon_keepsAPaidWin() public {
        uint256 s = vm.snapshotState();
        Out memory b = _run(HONEST, 0, 20e18, -1e17);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory a1 = _run(SETTLE_FIRST, 250, 20e18, -1e17);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory a2 = _run(SWAP_BACK_FIRST, 250, 20e18, -1e17);
        vm.revertToStateAndDelete(s);
        Out memory a3 = _run(SETTLE_FIRST, -250, 20e18, -1e17);
        _log("honest close", b);
        _log("push +250 in the last block, settle first in the end block", a1);
        _log("push +250 in the last block, swap back first in the end block", a2);
        _log("push -250 in the last block, settle first in the end block", a3);
        assertEq(b.card.verdict, Layout.WIN, "the honest race is a win");
        assertEq(b.card.flags & Layout.F_MARK, 0, "with no MARK");
        assertGt(b.pay, 0, "and is paid");
        _keeps(a1, b, "push, then settle first: still a paid win");
        _keeps(a2, b, "push, then swap back first: still a paid win");
        _keeps(a3, b, "push down: still a paid win");
        assertEq(a1.card.tickAtH, b.card.tickAtH + 250, "the tick at H still shows the push");
    }

    function test_aOneBlockPushAcrossTheHorizon_keepsThePay_atEveryDepth() public {
        uint256[3] memory dep = [uint256(20e18), 5e18, 2e18];
        for (uint256 k; k < 3; k++) {
            uint256 s = vm.snapshotState();
            Out memory b = _run(HONEST, 0, dep[k], -3e17);
            vm.revertToStateAndDelete(s);
            s = vm.snapshotState();
            Out memory a = _run(SETTLE_FIRST, 205, dep[k], -3e17);
            vm.revertToStateAndDelete(s);
            console2.log("others' full-range liquidity", dep[k]);
            _log(" honest", b);
            _log(" push +205", a);
            _keeps(a, b, "a one-block push of 205 ticks keeps the pay");
        }
    }

    function test_aPushHeldThroughTheShortWindow_stillSetsMark() public {
        uint256 s = vm.snapshotState();
        Out memory b = _run(HONEST, 0, 20e18, -1e17);
        vm.revertToStateAndDelete(s);
        Out memory a = _run(HELD, 300, 20e18, -1e17);
        _log("honest close", b);
        _log("push +300 held from H - sw to H", a);
        assertGt(b.pay, 0);
        assertEq(a.card.flags & Layout.F_MARK, Layout.F_MARK, "a push held through the short window sets MARK");
        assertEq(a.pay, 0, "and the win pays nothing");
    }
}
