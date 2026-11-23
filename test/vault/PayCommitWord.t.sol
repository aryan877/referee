// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {PayMath} from "../../src/libraries/PayMath.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract PayCommitWordTest is VaultBase {
    uint256 constant WEEK = 1 weeks;
    uint256 cardsSet;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _next(HZN + 1);
    }

    function _setCum(int256 cum) internal {
        vm.store(
            address(hook), bytes32(Layout.series(address(vault))), bytes32(Layout.ALLOC | uint256(uint120(int120(cum))))
        );
    }

    function _cardNow(uint256 flags) internal {
        uint256 cb = Layout.card(address(vault));
        uint256 end = _now();
        vm.store(address(hook), bytes32(cb), bytes32(Layout.ALLOC | (cardsSet + 1)));
        vm.store(
            address(hook),
            bytes32(cb + 1 + 3 * cardsSet),
            bytes32((end - HZN) | (end << 40) | (uint256(HZN) << 80) | (flags << 120))
        );
        cardsSet++;
    }

    function _raceEnds(int256 cum) internal {
        _next(1 hours);
        _cardNow(0);
        _setCum(cum);
    }

    function _commitSupply() internal view returns (uint256) {
        return vault.totalSupply() - vault.balanceOf(address(vault));
    }

    function _escrowSum() internal view returns (uint256 t) {
        for (uint256 i; i < 14; i++) {
            (uint256 sh,,,) = vault.tranche(i);
            t += sh;
        }
    }

    function _perShare() internal view returns (uint256) {
        return FullMath.mulDiv(_vaultValue(), 1e18, vault.totalSupply());
    }

    function test_aGainMintsSRefTimesItsFifthOverOneLessIt() public {
        uint256 s = vault.totalSupply();
        _raceEnds(1e16);
        vault.accrue();
        uint256 v = 2e15;
        assertEq(vault.balanceOf(address(vault)), FullMath.mulDiv(s, v, 1e18 - v), "S_ref * 0.2g / (1 - 0.2g), down");
        (int256 mark, int256 last) = vault.payState();
        assertEq(mark, 1e16);
        assertEq(last, 1e16);
    }

    function test_aLossBurnsAFifthOfItFromTheTranche() public {
        _raceEnds(1e16);
        vault.accrue();
        (, uint256 tv,,) = vault.tranche(block.timestamp / WEEK % 14);
        uint256 before = vault.balanceOf(address(vault));
        _raceEnds(5e15);
        vault.accrue();
        uint256 burned = before - vault.balanceOf(address(vault));
        assertEq(
            burned, FullMath.mulDivRoundingUp(before, 1e15, tv), "the loss's fifth as a fraction of the tranche, up"
        );
    }

    function _sRefAt(uint256 s) internal view returns (uint256) {
        uint256 c = vault.commitSupply();
        return c < s ? c : s;
    }

    function test_theCommitWordIsWrittenAtLaunchAndAtACommit() public {
        assertEq(vault.commitSupply(), vault.totalSupply());
        _deposit(ALICE, 3e18);
        assertLt(vault.commitSupply(), vault.totalSupply(), "a deposit moves it not");
        _commit(-600, 600);
        assertEq(vault.commitSupply(), vault.totalSupply());
    }

    function _lateWhale(uint256 mult, bool lose) internal returns (uint256 esc, int256 mark) {
        if (lose) {
            _raceEnds(1e16);
            vault.accrue();
        }
        if (mult != 0) _deposit(ALICE, mult * vault.totalSupply());
        _raceEnds(lose ? int256(5e15) : int256(1e16));
        vault.accrue();
        esc = vault.balanceOf(address(vault));
        (mark,) = vault.payState();
    }

    function test_aLateWhale_cannotRaiseAMintOrABurn() public {
        for (uint256 q; q < 2; q++) {
            uint256 s = vm.snapshotState();
            (uint256 a, int256 ma) = _lateWhale(0, q == 1);
            vm.revertToStateAndDelete(s);
            s = vm.snapshotState();
            (uint256 b, int256 mb) = _lateWhale(1000, q == 1);
            vm.revertToStateAndDelete(s);
            assertApproxEqAbs(b, a, 1, "the same shares");
            assertEq(mb, ma);
        }
    }

    function test_aBurnIsSharedProRata_stated() public {
        _raceEnds(1e16);
        vault.accrue();
        _deposit(ALICE, 1000e18);
        uint256 alice = vault.balanceOf(ALICE);
        uint256 esc = vault.balanceOf(address(vault));
        uint256 sup = vault.totalSupply();
        uint256 v = _vaultValue();
        _raceEnds(5e15);
        vault.accrue();
        uint256 burned = esc - vault.balanceOf(address(vault));
        assertGt(burned, 0, "a claw-back");
        (, uint256 tv,,) = vault.tranche(block.timestamp / WEEK % 14);
        assertEq(
            burned, FullMath.mulDivRoundingUp(esc, 1e15, tv + 1e15), "sized on the tranche: the whale plays no part"
        );
        uint256 before = FullMath.mulDiv(alice, v, sup);
        uint256 afterIt = FullMath.mulDiv(alice, _vaultValue(), vault.totalSupply());
        assertGt(afterIt, before, "the whale takes its part of the burn, pro rata");
    }

    function _flashAround(uint256 kind) internal returns (uint256 esc, uint256 perShare) {
        _deposit(BOB, 5e18);
        _raceEnds(1e16);
        if (kind == 1) {
            uint256 sh = 100 * vault.totalSupply();
            _deposit(ALICE, sh);
            _withdraw(ALICE, sh);
        } else if (kind == 2) {
            uint256 sh = vault.balanceOf(BOB);
            _withdraw(BOB, sh);
            _deposit(BOB, sh);
        }
        vault.accrue();
        esc = vault.balanceOf(address(vault));
        perShare = _perShare();
    }

    function test_aFlashAroundAnAccrual_changesNothing() public {
        uint256 s = vm.snapshotState();
        (uint256 a, uint256 pa) = _flashAround(0);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        (uint256 b, uint256 pb) = _flashAround(1);
        vm.revertToStateAndDelete(s);
        (uint256 c, uint256 pc) = _flashAround(2);
        assertEq(b, a, "a flash deposit accrues first");
        assertEq(c, a, "an exit accrues first too");
        assertApproxEqRel(pb, pa, 1e6);
        assertApproxEqRel(pc, pa, 1e6);
    }

    function _whaleExit(bool leaves) internal returns (uint256 perShare, uint256 esc) {
        _deposit(ALICE, 90e18);
        _commit(-600, 600);
        if (leaves) _withdraw(ALICE, 90e18);
        _raceEnds(1e16);
        vault.accrue();
        perShare = _perShare();
        esc = vault.balanceOf(address(vault));
    }

    function test_aWhalesExit_leavesStayersPayPerShareUnchanged() public {
        uint256 s = vm.snapshotState();
        (uint256 a, uint256 ea) = _whaleExit(false);
        vm.revertToStateAndDelete(s);
        (uint256 b, uint256 eb) = _whaleExit(true);
        assertApproxEqRel(b, a, 1e6, "each share pays its own fraction");
        assertLt(eb, ea / 5, "the whale that stepped out across H paid nothing, and stayers pay no more for it");
    }

    function test_aRecoveredLoss_reEarnsWhatWasClawed() public {
        _raceEnds(1e16);
        vault.accrue();
        uint256 first = vault.balanceOf(address(vault));
        _raceEnds(0);
        vault.accrue();
        (int256 m1,) = vault.payState();
        assertEq(m1, 0, "the mark falls by what was really clawed");
        uint256 left = vault.balanceOf(address(vault));
        assertLe(left, first / 400, "a mint and a full loss leave the second order at most");
        _raceEnds(1e16);
        vault.accrue();
        (int256 m2,) = vault.payState();
        assertEq(m2, 1e16, "the recovery re-earns exactly what was clawed");
        assertApproxEqRel(vault.balanceOf(address(vault)), first, 3e15, "in shares too, up to the second order");
    }

    function test_aRecoveredLoss_withACommitBetween_isExactToTheShare() public {
        _raceEnds(1e16);
        vault.accrue();
        uint256 first = vault.balanceOf(address(vault));
        vm.store(address(vault), bytes32(uint256(36)), bytes32(vault.totalSupply()));
        assertEq(vault.commitSupply(), vault.totalSupply(), "a commit after the mint");
        _raceEnds(0);
        vault.accrue();
        assertLe(vault.balanceOf(address(vault)), 1, "the loss burns all of it at the supply including it");
        vm.store(address(vault), bytes32(uint256(36)), bytes32(vault.totalSupply()));
        _raceEnds(1e16);
        vault.accrue();
        assertApproxEqAbs(vault.balanceOf(address(vault)), first, 100, "and the recovery mints the same shares");
    }

    function test_aClawback_doesNotWaitWhilePayVests() public {
        _raceEnds(1e15);
        vault.accrue();
        uint256 sh = vault.balanceOf(address(vault));
        _next(1 weeks);
        _cardNow(Layout.F_MARK);
        _setCum(0);
        vm.recordLogs();
        vault.releasePay();
        assertLt(vault.balanceOf(address(vault)), sh / 2, "a flagged card claws at once");
        (int256 m,) = vault.payState();
        assertLt(m, 1e14, "the mark falls by five times what it took");
    }

    function testFuzz_supplyAccountingMatchesEscrow(uint256 seed) public {
        int256 cum;
        for (uint256 i; i < 12; i++) {
            uint256 x = uint256(keccak256(abi.encode(seed, i)));
            cum += int256(uint256(x % 2e16)) - 1e16;
            _next(1 + (x >> 80) % 3 weeks);
            _cardNow(0);
            _setCum(cum);
            if ((x >> 120) % 3 == 0) vault.releasePay();
            else vault.accrue();
            if ((x >> 140) % 4 == 0) _deposit(ALICE, 1e18 + (x >> 160) % 50e18);
            if ((x >> 142) % 4 == 0 && vault.balanceOf(ALICE) > 1) _withdraw(ALICE, vault.balanceOf(ALICE) / 2);
            assertEq(_escrowSum(), vault.balanceOf(address(vault)), "escrow is the tranches");
            (int256 mark, int256 last) = vault.payState();
            assertEq(last, cum);
            assertGe(mark, cum, "the mark is never below the series");
        }
        assertEq(
            vault.balanceOf(address(vault)) + vault.balanceOf(CURATOR) + vault.balanceOf(ALICE)
                + vault.balanceOf(address(0xdEaD)),
            vault.totalSupply()
        );
    }

    function test_rounding_aMintTooSmallForAShare_staysOwed() public {
        _raceEnds(1);
        vault.accrue();
        assertEq(vault.balanceOf(address(vault)), 0);
        _raceEnds(5);
        vault.accrue();
        (int256 m,) = vault.payState();
        assertLe(m, 5);
    }

    function test_rounding_aDustMintRoundsDown_andTheRestIsForfeit() public {
        uint256 w = vault.balanceOf(CURATOR);
        _withdraw(CURATOR, w);
        assertEq(vault.totalSupply(), 1e6, "the dead shares");
        _raceEnds(14e12);
        vault.accrue();
        uint256 sh = vault.balanceOf(address(vault));
        assertEq(sh, 2, "2.8 shares round down");
        (int256 m,) = vault.payState();
        assertEq(m, 14e12, "the mark rises to the series and nothing stays owed");
    }
}
