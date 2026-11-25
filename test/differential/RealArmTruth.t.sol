// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RaceWorldBase} from "../attack/FlashFlows.t.sol";

contract RealArmTruthTest is RaceWorldBase {
    using StateLibrary for IPoolManager;

    uint256 minSupply;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _nav(int24 tick) internal view returns (uint256) {
        return FullMath.mulDiv(planner.vaultValue(address(vault), _sq(tick)), 1e18, vault.totalSupply());
    }

    function _armPerShare(RefereeLens.Card memory k, uint256 s0) internal pure returns (uint256) {
        return FullMath.mulDiv(k.realValue, 1e18, s0);
    }

    function _flowWorld(uint256 seed)
        internal
        returns (uint256 s0, RefereeLens.Card memory k, uint256 nav, uint256 xv)
    {
        _openRace(-300, 300);
        s0 = vault.totalSupply();
        RefereeLens.Race memory r = _vaultRace();
        uint256 x = seed;
        minSupply = s0;
        for (uint256 i; i < 8; i++) {
            x = uint256(keccak256(abi.encode(x, i)));
            _next(1 hours);
            _sw(hkey, x % 2 == 0, -int256(1e15 + ((x >> 8) % 1e17)));
            uint256 kind = (x >> 80) % 3;
            if (kind == 0) {
                _next(1);
                _deposit(ALICE, 1e18 + ((x >> 96) % 500e18));
            } else if (kind == 1) {
                uint256 sh = vault.balanceOf(ALICE);
                if (sh > 1) _withdraw(ALICE, 1 + ((x >> 96) % (sh - 1)));
            } else {
                uint256 sh = vault.balanceOf(CURATOR);
                if (sh > 1e12) _withdraw(CURATOR, 1 + ((x >> 96) % (sh - 1e12)));
            }
            if (vault.totalSupply() < minSupply) minSupply = vault.totalSupply();
        }
        _at(r.end - 1);
        _sw(hkey, true, -1e9);
        _at(r.end + 1);
        _sw(hkey, true, -1);
        int24 mark = _markOf();
        nav = _nav(mark);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        xv = RangeMath.valueInToken1(x0, x1, _sq(mark));
        hook.settle(address(vault));
        k = lens.card(address(vault), lens.cards(address(vault)) - 1);
        assertEq(k.markTick, mark, "the mark the check used");
    }

    function _markOf() internal returns (int24 m) {
        uint256 snap = vm.snapshotState();
        hook.settle(address(vault));
        m = lens.card(address(vault), lens.cards(address(vault)) - 1).markTick;
        vm.revertToStateAndDelete(snap);
    }

    function testFuzz_realArm_matchesTheVaultsNavPerShare(uint256 seed) public {
        (uint256 s0, RefereeLens.Card memory k, uint256 nav, uint256 xv) = _flowWorld(seed);
        uint256 arm = FullMath.mulDiv(k.realValue + xv, 1e18, s0);
        assertApproxEqRel(arm, nav, 1e11, "the arm per opening share, excluded fees put back, is the truth within 1e-7");
        assertLe(
            arm,
            nav + nav / 1e12 + FullMath.mulDiv(32, 1e18, minSupply),
            "above the truth by at most the position's own fee floor: a wei per token per collect, at the smallest supply"
        );
    }

    function test_realArm_feesSweptByAFlow_countOnce() public {
        _openRace(-300, 300);
        uint256 s0 = vault.totalSupply();
        RefereeLens.Race memory r = _vaultRace();
        _noise(4, 1 hours, -1e17);
        (uint256 f0, uint256 f1) = _vaultFees(hid, address(vault), 0);
        assertGt(f0 + f1, 0, "fees sit in the position");
        _next(12);
        _deposit(ALICE, 3e18);
        (uint256 g0, uint256 g1) = _vaultFees(hid, address(vault), 0);
        assertEq(g0 + g1, 0, "the deposit swept them into idle");
        assertGe(vault.idle0() + vault.idle1(), f0 + f1, "where they sit now");
        _noise(4, 1 hours, -1e17);
        _withdraw(ALICE, 2e18);
        _noise(4, 1 hours, -1e17);
        _at(r.end + 1);
        _sw(hkey, true, -1);
        int24 mark = _markOf();
        uint256 nav = _nav(mark);
        hook.settle(address(vault));
        RefereeLens.Card memory k = lens.card(address(vault), lens.cards(address(vault)) - 1);
        assertApproxEqRel(_armPerShare(k, s0), nav, 1e11, "neither counted twice nor lost");
    }

    function _edgeWorld(uint256 seed)
        internal
        returns (RefereeLens.Card memory k, int256 d, uint256 fees, uint256 gainPerShare, uint256 payPerShare)
    {
        _openRace(-300, 300);
        uint256 s0 = vault.totalSupply();
        RefereeLens.Race memory r = _vaultRace();
        uint256 x = seed;
        for (uint256 i; i < 10; i++) {
            x = uint256(keccak256(abi.encode(x, i)));
            _next(2 hours);
            _sw(hkey, x % 2 == 0, -int256(1e16 + ((x >> 8) % 1e18)));
            if ((x >> 80) % 3 == 0) {
                uint256 sh = 1e18 + ((x >> 96) % 2000e18);
                _next(1);
                _deposit(BOB, sh);
                if ((x >> 200) % 2 == 0) _withdraw(BOB, sh);
            }
        }
        if (seed % 3 == 0) _swTo(hkey, hid, _sq(int24(int256(uint256((seed >> 16) % 1200))) - 600));
        _at(r.end + 1);
        _sw(hkey, true, -1);
        int24 mark = _markOf();
        fees = _feeValue(mark);
        uint256 navBefore = _nav(mark);
        (uint256 tl,,) = _snapValue(mark);
        gainPerShare = navBefore - FullMath.mulDiv(tl, 1e18, s0);
        vault.accrue();
        k = lens.card(address(vault), lens.cards(address(vault)) - 1);
        d = _cumV();
        uint256 navAfter = _nav(mark);
        payPerShare = navBefore > navAfter ? navBefore - navAfter : 0;
    }

    function _snapValue(int24 mark) internal view returns (uint256 v, uint256 e0, uint256 e1) {
        uint256 sb = Layout.seatSlot(_baseSlot(), 0);
        uint256 w = _sl(sb + Layout.SEAT_IDLE_WORD);
        (e0, e1) = (uint128(w), w >> 128);
        v = RangeMath.valueAt(
            _sq(mark),
            uint96(_sl(sb + Layout.SEAT_POSITIONS_WORD)),
            _sl(sb + Layout.SEAT_LIQUIDITY_WORD),
            uint8(_sl(sb) >> 168),
            e0,
            e1
        );
    }

    function testFuzz_gainCap_aGainNeverAboveFiveTimesTheRealFeeFraction(uint256 seed) public {
        (RefereeLens.Card memory k, int256 d, uint256 fees, uint256 gain, uint256 pay) = _edgeWorld(seed);
        if (d > 0) {
            assertEq(k.flags & Layout.GAIN_BLOCKING_FLAGS, 0);
            assertLe(
                uint256(d),
                5 * FullMath.mulDiv(fees, 1e18, k.realValue) + 1,
                "delta <= five times the real fee fraction"
            );
            assertLe(pay, gain, "stayers' fee gain per share is never below pay per share");
            assertLe(pay, gain / 5 + gain / 100 + 1e6, "and pay is a fifth of it");
        } else {
            assertLe(pay, 1e6, "no gain, no pay");
        }
    }

    function _h3(bool attack)
        internal
        returns (int256 cum, uint256 gain, uint256 pay, uint256 escrow, RefereeLens.Card memory k)
    {
        _raceTheLaunch();
        _openRace(-60, 60);
        uint256 s0 = vault.totalSupply();
        _swTo(hkey, hid, _sq(330));
        RefereeLens.Race memory r = _vaultRace();
        _noise(4, 1 hours, -1e15);
        _at(r.end - 7200);
        if (attack) {
            uint256 sh = 1000 * vault.totalSupply();
            _deposit(ALICE, sh);
            _lp(hkey, 300, 360, 2_000e18, bytes32(uint256(55)));
            for (uint256 i; i < 6; i++) {
                _sw(hkey, i % 2 == 0, -1e20);
            }
            _lpd(hkey, 300, 360, -2_000e18, bytes32(uint256(55)));
            _withdraw(ALICE, sh);
        }
        _at(r.end + 1);
        _sw(hkey, true, -1);
        int24 mark = _markOf();
        uint256 navBefore = _nav(mark);
        (uint256 tl,,) = _snapValue(mark);
        gain = navBefore - FullMath.mulDiv(tl, 1e18, s0);
        vault.accrue();
        k = lens.card(address(vault), lens.cards(address(vault)) - 1);
        cum = _cumV();
        pay = navBefore - _nav(mark);
        escrow = vault.balanceOf(address(vault));
    }

    function test_aFlashDepositFlashLpAndWash_payAtMostAFifthOfWhatStayersGained() public {
        uint256 s = vm.snapshotState();
        (int256 a,,, uint256 ea,) = _h3(false);
        vm.revertToStateAndDelete(s);
        (int256 b, uint256 gain, uint256 pay, uint256 eb, RefereeLens.Card memory k) = _h3(true);
        console2.log("series without and with the attack");
        console2.logInt(a);
        console2.logInt(b);
        console2.log("escrow without and with", ea, eb);
        console2.log("fee gain and pay per share", gain, pay);
        console2.log("verdict", k.verdict);
        console2.logInt(k.cons);
        assertEq(k.flags & Layout.GAIN_BLOCKING_FLAGS, 0, "a clean race");
        assertLe(pay, gain / 5 + gain / 100 + 1e6, "pay per share at most a fifth of the fee per share stayers gained");
    }
}
