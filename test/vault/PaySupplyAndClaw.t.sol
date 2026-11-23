// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {RaceLib} from "../../src/libraries/RaceLib.sol";
import {VaultFactory} from "../../src/VaultFactory.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {RefereeHook} from "../../src/RefereeHook.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {MockOwner} from "../mocks/MockOwner.sol";
import {MockVaultFactory} from "../mocks/MockFactories.sol";
import {RaceWorldBase} from "../attack/FlashFlows.t.sol";

abstract contract PaySupplyBase is RaceWorldBase {
    uint256 constant ONE = 1e18;
    uint256 cardsSet;

    function _setCum(int256 cum) internal {
        vm.store(
            address(hook), bytes32(Layout.series(address(vault))), bytes32(Layout.ALLOC | uint256(uint120(int120(cum))))
        );
    }

    function _cardNow() internal {
        uint256 cb = Layout.card(address(vault));
        uint256 end = _now();
        vm.store(address(hook), bytes32(cb), bytes32(Layout.ALLOC | (cardsSet + 1)));
        vm.store(
            address(hook), bytes32(cb + 1 + 3 * cardsSet), bytes32((end - HZN) | (end << 40) | (uint256(HZN) << 80))
        );
        cardsSet++;
    }

    function _raceEnds(int256 cum) internal {
        _next(1 hours);
        _cardNow();
        _setCum(cum);
    }

    function _escrow() internal view returns (uint256) {
        return vault.balanceOf(address(vault));
    }

    function _rollPastLapse() internal {
        vm.roll(_bn() + 231);
        vm.warp(_now() + 231);
    }

    function _shareValue(uint256 sh) internal view returns (uint256) {
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        (uint160 sp,) = _spot();
        return _value1(e0, e1, sp);
    }
}

contract CommitSupplyTest is PaySupplyBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function test_theWord_isSetAtACommit_andOnlyEverFalls() public {
        uint256 s = vault.totalSupply();
        assertEq(vault.commitSupply(), s);
        _deposit(ALICE, 5e18);
        assertEq(vault.commitSupply(), s, "a deposit never raises it");
        _withdraw(ALICE, 1e18);
        assertEq(vault.commitSupply(), s, "an exit above it does not touch it");
        uint256 cur = vault.balanceOf(CURATOR);
        _withdraw(CURATOR, cur / 2);
        assertEq(vault.commitSupply(), vault.totalSupply(), "an exit below it lowers it");
        uint256 low = vault.commitSupply();
        _deposit(BOB, 7e18);
        assertEq(vault.commitSupply(), low, "and a return does not lift it back");
        _raceEnds(1e16);
        vault.accrue();
        assertEq(vault.commitSupply(), low, "nor does a mint");
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        assertEq(vault.commitSupply(), vault.totalSupply(), "the next commit sets it");
    }

    function test_anExitDownToTheDeadShares_lowersTheWord_andNeverReverts() public {
        _withdraw(CURATOR, vault.balanceOf(CURATOR));
        assertEq(vault.totalSupply(), 1e6);
        assertEq(vault.commitSupply(), 1e6);
        _raceEnds(1e16);
        vault.accrue();
        assertLe(_escrow(), 1e4, "a mint at the dead shares is at most a hundredth of them");
    }

    function test_anExitWritesOnlyTheVaultsWord_evenWithTheRefereeBricked() public {
        uint256 cur = vault.balanceOf(CURATOR);
        vm.etch(address(hook), hex"fe");
        _withdraw(CURATOR, cur - 1);
        assertEq(vault.commitSupply(), vault.totalSupply());
    }

    function test_anExitPastH_paysItsShareFirst() public {
        _deposit(ALICE, vault.totalSupply());
        uint256 s = vault.totalSupply();
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        _raceEnds(1e16);
        _withdraw(ALICE, vault.balanceOf(ALICE));
        uint256 want = FullMath.mulDiv(s, 2e15, ONE - 2e15);
        assertEq(_escrow(), want, "the mint comes first, on the shares that stayed to it");
    }

    function test_aFlashAroundACommit_cannotRaiseAMint() public {
        uint256 s = vault.totalSupply();
        uint256 x = 1000 * s;
        _deposit(ALICE, x);
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        _withdraw(ALICE, x);
        assertEq(vault.commitSupply(), s);
        _raceEnds(1e16);
        vault.accrue();
        assertEq(_escrow(), FullMath.mulDiv(s, 2e15, ONE - 2e15), "before: 1,001 times this");
    }

    function test_aBurnAfterACommit_lowersWhatAMintIsSizedOn() public {
        _raceEnds(1e16);
        vault.accrue();
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        uint256 word = vault.commitSupply();
        assertEq(word, vault.totalSupply());
        _raceEnds(0);
        vault.accrue();
        uint256 s = vault.totalSupply();
        assertLt(s, word, "the burn took shares the word counted");
        _raceEnds(1e16);
        vault.accrue();
        assertEq(_escrow(), FullMath.mulDiv(s, 2e15, ONE - 2e15), "the mint is sized on what is left");
    }

    function test_aLateWhale_cannotRaiseAMint() public {
        uint256 s = vault.totalSupply();
        _deposit(ALICE, 1000 * s);
        _raceEnds(1e16);
        vault.accrue();
        assertEq(_escrow(), FullMath.mulDiv(s, 2e15, ONE - 2e15));
    }

    function _rig(uint128 lo) internal returns (uint256 before, uint256 afterV, int256 cum) {
        _lpd(hkey, minU, maxU, -20e18, S_FULL);
        _lpd(hkey, -1200, 1200, -20e18, S_CONC);
        _lpd(hkey, -2400, 2400, -60e18, bytes32(uint256(14)));
        _raceTheLaunch();
        uint256 c = _commitAt(-300, 300, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _withdraw(CURATOR, vault.balanceOf(CURATOR));
        _lp(hkey, -300, 300, lo, bytes32(uint256(99)));
        _next(60);
        for (uint256 i; i < 60; i++) {
            _swTo(hkey, hid, _sq(240));
            _swTo(hkey, hid, _sq(360));
        }
        _swTo(hkey, hid, _sq(300));
        _lpd(hkey, -300, 300, -int256(uint256(lo)), bytes32(uint256(99)));
        uint256 w = 1e18;
        _deposit(ALICE, w);
        before = _shareValue(w);
        _settleVault();
        afterV = _shareValue(w);
        cum = _cumV();
    }

    function test_aRumpRigThenAVictimsDeposit_costsTheVictimNothing() public {
        (uint256 before, uint256 afterV, int256 cum) = _rig(60e18);
        assertGt(cum, 2e16, "the rig writes a gain, with liquidity the curator owns");
        console2.log("victim's value before and after accrue", before, afterV);
        assertLe(_escrow(), 1e4, "before: 6.7e15, 0.67% of the victim's shares");
        assertApproxEqRel(afterV, before, 1e12, "the victim keeps its deposit");
    }

    function test_aRumpWashesItsRecord_withOtherLiquidityItOwns_andTheMintItBuys_isTheRumps() public {
        (,, int256 cum) = _rig(60e18);
        console2.log("record written with 60e18 of the curator's own liquidity at the wash ticks");
        console2.logInt(cum);
        assertGt(cum, 2e16, "a record for almost no vault capital, with liquidity the curator owns: 2.9%");
        assertLe(_escrow(), 1e4, "sized on the shares that stayed: a hundredth of the dead shares at most");
    }

    function test_aVaultEmptiedAfterTheMove_isScoredAtItsSizeAtTheMove_soADustRigWritesDust() public {
        (,, int256 cum) = _rig(1e15);
        console2.log("record written by the rig on a vault emptied after the move (before the fix: over 3e16)");
        console2.logInt(cum);
        assertLt(cum, 1e12, "the wash is credited to the holding that moved, at its size");
    }

    function test_withTheCapitalKeptIn_aRiggedRaceChargesAtMostOnePercent() public {
        uint256 s = vault.totalSupply();
        uint256 c = _commitAt(-300, 300, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        _deposit(ALICE, s);
        uint256 v0 = _shareValue(s);
        _raceEnds(5e17);
        vault.accrue();
        assertEq(_escrow(), s / 100, "a gain of half the holding wants a tenth of the supply, and gets a hundredth");
        (int256 mark, int256 last) = vault.payState();
        assertEq(mark, 5e17, "the rest is forfeited, not owed");
        assertEq(last, 5e17);
        uint256 v1 = _shareValue(s);
        assertLe((v0 - v1) * 100, v0, "the late share is charged at most 1%");
    }
}

contract PayClawTest is PaySupplyBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _burned(int256 up, int256 down, uint256 whaleIn, uint256 whaleOut) internal returns (uint256) {
        _raceEnds(up);
        vault.accrue();
        uint256 e = _escrow();
        if (whaleIn != 0) _deposit(ALICE, whaleIn);
        if (whaleOut != 0) _withdraw(ALICE, whaleOut);
        _raceEnds(down);
        vault.accrue();
        return e - _escrow();
    }

    function test_aFullLoss_burnsExactlyTheMint_noResidueOfTheSupply() public {
        uint256 s = vault.totalSupply();
        _raceEnds(1e16);
        vault.accrue();
        uint256 minted = _escrow();
        _raceEnds(0);
        vault.accrue();
        assertEq(_escrow(), 0, "fraction in, fraction out");
        assertEq(vault.totalSupply(), s, "before: 0.2% squared of the supply stayed with the curator");
        (int256 mark,) = vault.payState();
        assertEq(mark, 0, "the mark falls by what the burn really gave back");
        _raceEnds(1e16);
        vault.accrue();
        assertEq(_escrow(), minted, "a recovered loss re-earns exactly what was burned");
    }

    function test_aPartLoss_burnsThatFractionOfTheTranche() public {
        _raceEnds(1e16);
        vault.accrue();
        uint256 minted = _escrow();
        (, uint256 tv,,) = vault.tranche(block.timestamp / 1 weeks % 14);
        _raceEnds(9e15);
        vault.accrue();
        uint256 want = 2e14;
        assertEq(minted - _escrow(), FullMath.mulDivRoundingUp(minted, want, tv), "the fraction of the tranche, up");
        (int256 mark,) = vault.payState();
        assertEq(mark, 1e16 - 5 * int256(want), "and the mark by five times that");
    }

    function testFuzz_aBurnNeverDependsOnSupply(uint256 whaleIn, uint256 keep, uint256 g, uint256 l) public {
        g = bound(g, 1e13, 4e16);
        l = bound(l, 1e13, g);
        whaleIn = bound(whaleIn, 0, 1000e18);
        uint256 snap = vm.snapshotState();
        uint256 a = _burned(int256(g), int256(g - l), 0, 0);
        vm.revertToStateAndDelete(snap);
        keep = bound(keep, 0, whaleIn);
        uint256 b = _burned(int256(g), int256(g - l), whaleIn, whaleIn - keep);
        assertEq(b, a, "who came and who left changes nothing");
    }

    function test_aCuratorsExitAroundACommit_cannotShrinkItsClawback() public {
        _deposit(ALICE, vault.balanceOf(CURATOR));
        _openRace(-120, 120);
        _raceEnds(1e16);
        vault.accrue();
        uint256 e = _escrow();
        uint256 snap = vm.snapshotState();
        _raceEnds(0);
        vault.accrue();
        uint256 honest = e - _escrow();
        vm.revertToStateAndDelete(snap);
        uint256 sh = vault.balanceOf(CURATOR);
        _withdraw(CURATOR, sh);
        vm.prank(CURATOR);
        vm.expectRevert(RaceLib.RaceOpen.selector);
        vault.commitFullRange();
        _deposit(CURATOR, sh);
        _raceEnds(0);
        vault.accrue();
        assertEq(e - _escrow(), honest, "before: 2.0e16 burned against 4.0e16");
        assertEq(honest, e, "the whole tranche comes back");
    }

    function test_aWhalePresentAtACommit_cannotInflateABurn() public {
        _raceEnds(1e17);
        vault.accrue();
        uint256 e = _escrow();
        (, uint256 tv,,) = vault.tranche(block.timestamp / 1 weeks % 14);
        uint256 s = vault.totalSupply();
        _deposit(ALICE, 9 * s);
        vm.prank(CURATOR);
        vault.commit(-120, 120);
        _withdraw(ALICE, 9 * s);
        _next(1 hours);
        _blocks(231);
        _deposit(ALICE, 9 * s);
        _raceEnds(9e16);
        vault.accrue();
        assertEq(
            e - _escrow(), FullMath.mulDivRoundingUp(e, 2e15, tv), "before: the whole escrow, ten times the fair burn"
        );
    }

    function test_aFakeLoss_paysAGriefersShareOfTheBurn_boundedByUnvestedPay() public {
        _raceEnds(1e16);
        vault.accrue();
        uint256 e = _escrow();
        uint256 s = vault.totalSupply();
        _openRace(-120, 120);
        RefereeLens.Race memory r = _vaultRace();
        _at(r.markStart - 1);
        uint256 w = 9 * s;
        _deposit(ALICE, w);
        uint256 before = _shareValue(w);
        _raceEnds(0);
        vault.accrue();
        assertEq(_escrow(), 0, "the whole unvested tranche burns");
        uint256 gained = _shareValue(w) - before;
        uint256 mostOfIt = FullMath.mulDiv(_vaultValue(), e, vault.totalSupply());
        assertLe(gained, mostOfIt, "what the griefer collects is capped by the unvested pay");
        assertGt(gained, 0, "and it had to hold through the mark window to take any");
    }

    function test_aPartlyVestedTranche_burnsItsOwnFraction_andTheMarkReearnsIt() public {
        _raceEnds(1e16);
        vault.accrue();
        uint256 i = block.timestamp / 1 weeks % 14;
        (, uint256 tv0, uint256 last,) = vault.tranche(i);
        _next(last + 7 weeks - _now());
        uint256 snap = vm.snapshotState();
        _raceEnds(1e16 - 1e15);
        vault.accrue();
        (uint256 rem1, uint256 tv1,,) = vault.tranche(i);
        vm.revertToStateAndDelete(snap);
        assertGt(tv1, 0);
        assertLt(tv1, tv0);
        _raceEnds(0);
        vault.accrue();
        (int256 mark,) = vault.payState();
        assertEq(_escrow(), 0, "a loss above what stays unvested takes it whole");
        assertGt(vault.balanceOf(CURATOR), 10e18 - 1e6, "vested pay is never taken");
        assertGt(mark, 0, "so the mark stays up by what vested");
        assertLt(uint256(mark), 1e16);
        (uint256 remAfter, uint256 tvAfter,,) = vault.tranche(i);
        assertEq(remAfter, 0);
        assertEq(tvAfter, 0);
        uint256 s = vault.commitSupply();
        _raceEnds(1e16);
        vault.accrue();
        assertEq(_escrow(), FullMath.mulDiv(s, (1e16 - uint256(mark)) / 5, ONE - (1e16 - uint256(mark)) / 5));
        assertGt(rem1, 0);
    }

    uint256 constant CLAW_WEEK = 3000;

    function _clawWorld(uint256 rem, uint256 tv, uint256 rem2, uint256 tv2)
        internal
        pure
        returns (uint256[14] memory sh, uint256[14] memory meta)
    {
        uint256 until = CLAW_WEEK * 1 weeks;
        sh[CLAW_WEEK % 14] = rem;
        meta[CLAW_WEEK % 14] = tv | (until << 128) | (CLAW_WEEK << 160);
        sh[(CLAW_WEEK - 1) % 14] = rem2;
        meta[(CLAW_WEEK - 1) % 14] = tv2 | (until << 128) | ((CLAW_WEEK - 1) << 160);
    }

    function testFuzz_theClawbackArithmetic(uint256 rem, uint256 tv, uint256 want, uint256 rem2, uint256 tv2)
        public
        view
    {
        _claw(
            bound(rem, 1, type(uint128).max),
            bound(tv, 1, 1e18),
            bound(want, 0, 2e18),
            bound(rem2, 1, type(uint128).max),
            bound(tv2, 1, 1e18)
        );
    }

    function _claw(uint256 rem, uint256 tv, uint256 want, uint256 rem2, uint256 tv2) internal view {
        (uint256[14] memory sh, uint256[14] memory meta) = _clawWorld(rem, tv, rem2, tv2);
        (uint256[14] memory s2, uint256[14] memory m2, uint256 got, uint256 burned) =
            planner.claw(sh, meta, want, CLAW_WEEK * 1 weeks);
        assertEq(got, want < tv + tv2 ? want : tv + tv2, "takes what it can, newest first");
        assertEq(burned, rem + rem2 - s2[CLAW_WEEK % 14] - s2[(CLAW_WEEK - 1) % 14]);
        assertEq(uint128(m2[CLAW_WEEK % 14]), want >= tv ? 0 : tv - want);
        if (want < tv) {
            assertEq(burned, FullMath.mulDivRoundingUp(rem, want, tv), "a fraction of the newest tranche, rounded up");
        } else {
            assertEq(s2[CLAW_WEEK % 14], 0, "a tranche taken whole burns whole");
        }
    }

    function test_payIsExactAtFirstOrder_fractionsAddWhileValuesCompound_stated() public {
        uint256 s = vault.totalSupply();
        int256 x = 1e16;
        uint256 v = 1e18;
        for (uint256 i; i < 10; i++) {
            _raceEnds(x);
            vault.accrue();
            _raceEnds(0);
            vault.accrue();
            v = v * uint256(1e18 + x) / 1e18 * uint256(1e18 - x) / 1e18;
        }
        assertEq(vault.totalSupply(), s, "alternating gains and losses mint and burn nothing net");
        assertLt(v, 1e18, "yet ten pairs at 1% lose x^2 per pair in value");
        assertApproxEqRel(1e18 - v, 1e15, 0.01e18);
    }
}

contract PayCapTest is PaySupplyBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function test_oneRaceMints_atMostAHundredthOfTheSupply_theRestIsForfeit() public {
        uint256 s = vault.totalSupply();
        _raceEnds(5e17);
        vault.accrue();
        assertEq(_escrow(), s / 100);
        (int256 mark,) = vault.payState();
        assertEq(mark, 5e17, "the mark rises to the series all the same");
        _raceEnds(5e17);
        vault.accrue();
        assertEq(_escrow(), s / 100, "and nothing is owed to the next accrual");
        _raceEnds(5e17 + 1e16);
        vault.accrue();
        assertEq(_escrow(), s / 100 + FullMath.mulDiv(s, 2e15, ONE - 2e15), "only a new rise pays");
    }

    function test_justBelowAndAtTheCap() public {
        uint256 s = vault.totalSupply();
        uint256 snap = vm.snapshotState();
        _raceEnds(49e15);
        vault.accrue();
        assertEq(_escrow(), FullMath.mulDiv(s, 98e14, ONE - 98e14), "below the cap the formula stands");
        vm.revertToStateAndDelete(snap);
        snap = vm.snapshotState();
        _raceEnds(4975e13);
        vault.accrue();
        assertEq(_escrow(), s / 100, "0.995% wants a little more than a hundredth of the shares, and is capped");
        vm.revertToStateAndDelete(snap);
        _raceEnds(50e15);
        vault.accrue();
        assertEq(_escrow(), s / 100, "1% of the holding's fifth is capped by the shares");
    }

    function testFuzz_aMintIsNeverAboveAHundredth(uint256 g, uint256 extra, uint256 out) public {
        g = bound(g, 1, 1e18);
        extra = bound(extra, 0, 1000e18);
        out = bound(out, 0, vault.balanceOf(CURATOR));
        if (extra != 0) _deposit(ALICE, extra);
        if (out != 0) _withdraw(CURATOR, out);
        uint256 s = vault.totalSupply();
        uint256 ref = s < vault.commitSupply() ? s : vault.commitSupply();
        _raceEnds(int256(g));
        vault.accrue();
        assertLe(_escrow(), ref / 100);
        (int256 mark, int256 last) = vault.payState();
        assertEq(mark, int256(g));
        assertEq(last, int256(g));
    }

    function test_aCappedTranche_clawsWholeAndReearnsWhatItPaid() public {
        uint256 s = vault.totalSupply();
        _raceEnds(5e17);
        vault.accrue();
        (, uint256 tv,,) = vault.tranche(block.timestamp / 1 weeks % 14);
        assertEq(tv, FullMath.mulDivRoundingUp(s / 100, ONE, s + s / 100));
        _raceEnds(0);
        vault.accrue();
        assertEq(_escrow(), 0);
        assertEq(vault.totalSupply(), s);
        (int256 mark,) = vault.payState();
        assertEq(uint256(mark), 5e17 - 5 * tv, "the mark falls only by what the burn gave back");
        _raceEnds(5e17);
        vault.accrue();
        assertEq(_escrow(), s / 100, "so a recovery to the old high re-earns exactly that");
    }
}

contract MarkWindowTest is PaySupplyBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _noDeposit() internal {
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.MarkWindow.selector);
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
    }

    function test_noDeposit_fromTheMarkWindowUntilTheClose_exitsUntouched() public {
        _openRace(-120, 120);
        RefereeLens.Race memory r = _vaultRace();
        _at(r.markStart - 1);
        _deposit(ALICE, 1e18);
        _at(r.markStart);
        _noDeposit();
        _withdraw(ALICE, 5e17);
        _at(r.end - 1);
        _noDeposit();
        _withdraw(ALICE, 1e17);
        _at(r.end);
        _deposit(ALICE, 1e18);
        assertEq(lens.cards(address(vault)), 1, "the deposit past H settles the race and lands");
    }

    function test_aRacePastHButUnsettled_doesNotTrapADeposit() public {
        _openRace(-120, 120);
        RefereeLens.Race memory r = _vaultRace();
        _at(r.end + 3 days);
        _deposit(ALICE, 1e18);
        assertEq(_vaultRace().flags & F_OPEN, 0);
    }

    function test_nobodyCanExtendTheWindow_itClosesOnTimeAlone() public {
        _openRace(-120, 120);
        RefereeLens.Race memory r = _vaultRace();
        _at(r.markStart + 10);
        _sw(hkey, true, -1e12);
        _noDeposit();
        _at(r.end);
        _sw(hkey, true, -1e12);
        assertEq(_vaultRace().flags & F_FROZEN, F_FROZEN);
        _deposit(ALICE, 1e18);
    }

    function test_aLapseRaceHasAWindowToo() public {
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 231);
        _sw(hkey, true, -1e12);
        RefereeLens.Race memory r = _vaultRace();
        _at(r.markStart);
        _noDeposit();
    }

    function test_aLateWhale_cannotTakeABurn_withoutRealExposureThroughTheWindow() public {
        _raceEnds(1e16);
        vault.accrue();
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        _exec(EXEC);
        RefereeLens.Race memory r = _vaultRace();
        _at(r.end - 1);
        _noDeposit();
        _at(r.markStart - 1);
        uint256 sh = 9 * vault.totalSupply();
        _deposit(ALICE, sh);
        assertGt(r.end - _now(), MW, "the last moment is a whole mark window before H");
    }

    uint24 _feeTry;

    function _cfgMw(uint32 h, uint32 m) internal returns (bool ok) {
        VaultFactory.Params memory p = _params(hkey, -600, 600, 10e18);
        p.fee = 501 + _feeTry++;
        p.horizon = h;
        p.markWindow = m;
        address cur = address(uint160(0xBEEF0000 + uint256(h) + uint256(m) * 1e9));
        try this.createAs(cur, p) {
            ok = true;
        } catch {}
    }

    function createAs(address cur, VaultFactory.Params memory p) external {
        _createWith(cur, p, 0);
    }

    function test_theVaultsConstructorHasTheFloor() public {
        ScoredVault.Config memory c = _cfg(CURATOR, hkey);
        c.markWindow = 299;
        vm.expectRevert(ScoredVault.BadConfig.selector);
        new ScoredVault(c);
        c.markWindow = 300;
        new ScoredVault(c);
    }

    function test_theHookHasTheFloor() public {
        MockVaultFactory vf = new MockVaultFactory();
        seatFactory = address(vf);
        RefereeHook h = _deployHook(address(arrakis));
        PoolKey memory k = PoolKey(currency0, currency1, 3000, SP, IHooks(address(h)));
        MockOwner o = new MockOwner(manager, address(this), CURATOR, HZN, 299);
        vf.add(address(o));
        o.setKey(k);
        vm.expectRevert();
        o.launch(P0);
        MockOwner o2 = new MockOwner(manager, address(this), CURATOR, HZN, 300);
        vf.add(address(o2));
        o2.setKey(k);
        o2.launch(P0);
    }

    function test_theWindowHasAFloor() public {
        assertFalse(_cfgMw(1 days, 1), "before: one second was accepted");
        assertFalse(_cfgMw(1 days, 299));
        assertTrue(_cfgMw(1 days, 300));
        assertFalse(_cfgMw(600, 149), "a quarter of a short horizon");
        assertTrue(_cfgMw(600, 150));
        assertFalse(_cfgMw(600, 151));
        assertFalse(_cfgMw(1200, 299));
        assertTrue(_cfgMw(1200, 300));
    }
}
