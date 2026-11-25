// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract DepositSandwichTest is AttackBase {
    struct R {
        int256 loss;
        int256 atk;
        uint256 paid;
    }

    function _quote(uint256 sh) internal returns (uint256 q0, uint256 q1) {
        uint256 s = vm.snapshotState();
        (q0, q1) = _deposit(ALICE, sh);
        vm.revertToStateAndDelete(s);
    }

    function _try(uint256 sh, uint256 max0, uint256 max1) internal returns (bytes4 err) {
        vm.prank(ALICE);
        try vault.deposit(sh, max0, max1) {}
        catch (bytes memory e) {
            err = bytes4(e);
            if (err == bytes4(0)) err = bytes4(0xffffffff);
        }
    }

    /// The push is the first swap of the deposit's block and the deposit follows it with unlimited maxima.
    function _sameBlock(uint256 others, int24 half, int24 push, uint256 mult) internal returns (bytes4) {
        _world(3000, 60, half, others);
        (, int24 t0) = _spot();
        uint256 sh = mult * vault.totalSupply();
        _swTo(hkey, hid, _sq(t0 + push));
        return _try(sh, type(uint256).max, type(uint256).max);
    }

    function test_aDepositSandwichedInItsOwnBlock_isRefused() public {
        int24[8] memory pushes = [int24(20), 60, 300, 600, -20, -60, -300, -600];
        for (uint256 k; k < 8; k++) {
            uint256 s = vm.snapshotState();
            bytes4 e = _sameBlock(20e18, 600, pushes[k], 10);
            vm.revertToStateAndDelete(s);
            assertEq(e, ScoredVault.Refused.selector, "a deposit behind a push in its own block is refused");
        }
        assertEq(_sameBlock(0, 480, 120, 20), ScoredVault.Refused.selector, "also with no other LPs");
    }

    function test_aDepositAtTheBlockOpenPrice_passes() public {
        _world(3000, 60, 600, 20e18);
        (uint160 s0, int24 t0) = _spot();
        uint256 sh = 10 * vault.totalSupply();
        (uint256 q0, uint256 q1) = _quote(sh);
        uint256 s = vm.snapshotState();
        assertEq(_try(sh, q0, q1), bytes4(0), "no swap yet in the block");
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        _swTo(hkey, hid, _sq(t0 + 300));
        _swTo(hkey, hid, s0);
        assertEq(_try(sh, q0 * 10_050 / 10_000, q1 * 10_050 / 10_000), bytes4(0), "a push undone inside the block");
        vm.revertToStateAndDelete(s);
        _swTo(hkey, hid, _sq(t0 + 5));
        assertEq(_try(sh, type(uint256).max, type(uint256).max), bytes4(0), "a move inside a quarter of the fee");
    }

    /// The push held across a block boundary passes the block-open check; quoted maxima are what refuse it.
    function _held(int24 push, uint256 bps) internal returns (bytes4) {
        _world(3000, 60, 600, 20e18);
        (, int24 t0) = _spot();
        uint256 sh = vault.totalSupply();
        (uint256 q0, uint256 q1) = _quote(sh);
        if (push != 0) _swTo(hkey, hid, _sq(t0 + push));
        _next(12);
        return _try(sh, q0 * (10_000 + bps) / 10_000, q1 * (10_000 + bps) / 10_000);
    }

    function test_tightMaxima_refuseAPushedDeposit() public {
        int24[7] memory pushes = [int24(1), 2, 5, 10, 30, 300, -5];
        for (uint256 k; k < 7; k++) {
            uint256 s = vm.snapshotState();
            bytes4 e = _held(pushes[k], 50);
            vm.revertToStateAndDelete(s);
            if (pushes[k] == 1 || pushes[k] == 2) {
                assertEq(e, bytes4(0), "a push of one or two ticks fits the 0.5% tolerance");
            } else {
                assertEq(e, ScoredVault.Slippage.selector, "maxima at the quote plus 0.5% refuse a push of 5 ticks");
            }
        }
    }

    function _heldSandwich(uint256 others, int24 half, int24 push, uint256 mult) internal returns (R memory r) {
        _world(3000, 60, half, others);
        (uint160 s0, int24 t0) = _spot();
        uint256 sh = mult * vault.totalSupply();
        (uint256 w0, uint256 w1) = _wallet();
        _swTo(hkey, hid, _sq(t0 + push));
        _next(12);
        (uint256 a0, uint256 a1) = _bal(ALICE);
        _deposit(ALICE, sh);
        (uint256 b0, uint256 b1) = _bal(ALICE);
        _swTo(hkey, hid, s0);
        int256 paid = _worth(int256(a0) - int256(b0), int256(a1) - int256(b1), s0);
        r.paid = uint256(paid);
        r.loss = paid - int256(_shareValue(sh));
        r.atk = _pnl(w0, w1, s0);
    }

    /// What stays open: a push held across the block boundary into the deposit's block, against unlimited maxima.
    function test_aPushHeldAcrossABlock_stillTakesALooseDeposit_stated() public {
        R memory r = _heldSandwich(20e18, 600, 300, 10);
        console2.log("vault [-600,600], others 20e18 full range, deposit 10x supply, push 300 ticks held one block");
        console2.log("  depositor paid (token1 wei at the true price)", r.paid);
        console2.log("  depositor loss, attacker net (wei); loss in ppm of the deposit");
        console2.logInt(r.loss);
        console2.logInt(r.atk);
        console2.logInt(r.loss * 1e6 / int256(r.paid));
        assertGt(r.loss, 0, "a deposit with loose maxima still pays for a push held across the block boundary");
    }
}
