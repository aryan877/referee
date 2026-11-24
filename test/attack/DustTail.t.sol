// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {AttackBase} from "../utils/AttackBase.sol";

/// Dust liquidity on every tick spacing makes every swap longer than four crossings end in an unreplayed tail.
contract DustTailTest is AttackBase {
    struct Out {
        uint256 pay;
        int256 cum;
        uint256 counted;
        uint256 excluded;
        uint256 pmFees;
        uint256 cons;
        RefereeLens.Card card;
    }

    function _dust(int24 from, int24 to, int24 step, uint128 l) internal {
        for (int24 t = from; t < to; t += step) {
            _lp(hkey, t, t + hkey.tickSpacing, l, bytes32(uint256(int256(t) + 1e6)));
        }
    }

    function _swings(int24 lo, int24 hi, uint256 n) internal {
        for (uint256 i; i < n; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? lo : hi));
        }
    }

    function _close(int24 at) internal returns (Out memory o) {
        _swTo(hkey, hid, _sq(at));
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        (uint256 c0, uint256 c1) = lens.twinCons(hid, 0);
        o.counted = _value1(f0 - x0, f1 - x1, _sq(at));
        o.excluded = _value1(x0, x1, _sq(at));
        o.cons = _value1(c0, c1, _sq(at));
        for (uint256 k; k < 2; k++) {
            (uint256 g0, uint256 g1) = _vaultFees(hid, address(vault), k);
            o.pmFees += _value1(g0, g1, _sq(at));
        }
        o.card = _settleVault();
        o.pay = _shareValue(vault.balanceOf(address(vault)));
        (o.cum,) = lens.series(address(vault));
    }

    /// The review's world: launch [-1200, 1200], a move to [0, 600], others 20e18 full range, twelve hourly swaps.
    function _run(bool dust, int24 lo, int24 hi) internal returns (Out memory o) {
        _world(3000, 60, 1200, 20e18);
        _raceTheLaunch();
        _move(-300, 300, 10);
        if (dust) _dust(-600, 1200, 60, 1e9);
        _swings(lo, hi, 12);
        o = _close(300);
    }

    function _frac(uint256 x, Out memory o) internal pure returns (int256) {
        return int256(FullMath.mulDiv(x, 1e18, o.card.realValue));
    }

    function _log(string memory n, Out memory o) internal pure {
        console2.log(n);
        console2.log("  verdict, flags", o.card.verdict, o.card.flags);
        console2.log("  real fees counted, excluded (token1 wei)", o.counted, o.excluded);
        console2.log("  twin's strict credit, fees the vault earned in the PoolManager", o.cons, o.pmFees);
        console2.log("  pay value (token1 wei)", o.pay);
        console2.log("  trade, cons, series");
        console2.logInt(o.card.trade);
        console2.logInt(o.card.cons);
        console2.logInt(o.cum);
    }

    function test_dustOnEveryTick_cutsAGainByAtMostItsTailShare() public {
        uint256 s = vm.snapshotState();
        Out memory b = _run(false, 30, 570);
        vm.revertToStateAndDelete(s);
        Out memory a = _run(true, 30, 570);
        _log("no dust, swaps between ticks 30 and 570", b);
        _log("1e9 dust on every 60-tick spacing, same swaps", a);
        assertEq(b.card.verdict, Layout.WIN);
        assertGt(b.pay, 0);
        assertEq(a.card.flags & Layout.F_APPROX, Layout.F_APPROX, "dust made the swaps approximate");
        assertEq(a.card.verdict, Layout.WIN, "still a win");
        assertApproxEqRel(a.counted + a.excluded, b.counted + b.excluded, 0.002e18, "the tails' fees are all accounted");
        assertLe(a.cum, b.cum, "a tail never adds a gain");
        assertGe(a.pay * b.counted, b.pay * a.counted, "pay falls at most in proportion to the fees left on tails");
    }

    /// The vault's range lies inside the tails, past where each swap broke off. Before the fix the tails credited the
    /// twin its full share there and the vault nothing: a no call of -0.091% became a loss of -1.808%. Now the twin is
    /// credited only on the tails' intervals where it held more liquidity than the vault, so its strict credit falls
    /// below the exact replay's; what dust still takes is the vault's edge over its twin on [0, 600], which needs the
    /// other LPs' depth there and a tail does not read it: the no call reads as a loss of -0.983%.
    function test_dustBeforeTheRange_neverCreditsTheTwinTheVaultsFees_stated() public {
        uint256 s = vm.snapshotState();
        Out memory b = _run(false, -330, 930);
        vm.revertToStateAndDelete(s);
        Out memory a = _run(true, -330, 930);
        _log("no dust, swaps between ticks -330 and 930", b);
        _log("1e9 dust on every 60-tick spacing, same swaps", a);
        assertEq(b.card.verdict, Layout.NO_CALL, "honest: a no call");
        assertEq(a.card.flags & Layout.F_APPROX, Layout.F_APPROX);
        assertApproxEqRel(
            a.counted + a.excluded, b.counted + b.excluded, 0.002e18, "the vault's fees on the tails are accounted"
        );
        assertLe(a.cons, b.cons, "the tails credit the twin no more than an exact replay");
        assertLe(a.cum, b.cum, "a tail never adds a gain");
        assertGe(a.cum, b.cum - _frac(b.counted - a.counted, a), "dust costs at most the vault's fees on the tails");
        assertEq(a.card.verdict, Layout.LOSS, "stated: the no call reads as a loss");
        assertGe(a.cum, -0.0099e18, "of 0.983%, against 1.808% before the fix");
        assertEq(a.pay, b.pay);
    }

    /// A race against the very range it left: the twin and the vault earn the same fees, so a tail has no excess to
    /// credit the twin.
    function _same(bool dust, int24 c, int24 a, int24 step) internal returns (Out memory o) {
        _world(3000, 60, 600, 20e18);
        _raceTheLaunch();
        (int24 lo, int24 hi) = _sameRange();
        _move(lo, hi, 10);
        if (dust) _dust(-2400, 2400, step, 1e9);
        _swings(c - a, c + a, 12);
        o = _close(300);
    }

    /// Dust every 60 or 120 ticks, swings of 360 to 1,800 ticks centred from -300 to 900, against a vault on
    /// [-600, 600]: the dusted result equals the honest one to a ten-thousandth of the vault's fees.
    /// forge-config: deep.fuzz.runs = 256
    function testFuzz_dustOnEveryTick_neverCreditsTheTwinTheOwnersFees(uint256 seed) public {
        int24 step = int24(int256(60 * (1 + seed % 2)));
        int24 a = int24(int256(180 + (seed >> 8) % 721));
        int24 c = int24(int256((seed >> 24) % 1201)) - 300;
        uint256 s = vm.snapshotState();
        Out memory b = _same(false, c, a, step);
        vm.revertToStateAndDelete(s);
        Out memory d = _same(true, c, a, step);
        uint256 fees = FullMath.mulDiv(d.pmFees, 1e18, d.card.realValue);
        assertGt(fees, 0);
        assertApproxEqAbs(d.cum, b.cum, fees / 1e4, "dust moves a race against its own range by rounding only");
    }

    /// The launch range [-1200, 1200] against a move to [300 + lo, 300 + hi], others 40e18 full range, dust every
    /// `step` ticks and twelve swings of `a` ticks either side of `c`.
    function _moved(bool dust, int24 lo, int24 hi, int24 step, int24 c, int24 a) internal returns (Out memory o) {
        _world(3000, 60, 1200, 40e18);
        _raceTheLaunch();
        _move(lo, hi, 10);
        if (dust) _dust(-2400, 2400, step, 1e9);
        _swings(c - a, c + a, 12);
        o = _close(300);
    }

    /// Dust never raises a race's result, and lowers it by at most the vault's own fees on the tails.
    /// forge-config: deep.fuzz.runs = 256
    function testFuzz_dust_neverRaisesTheResult_andCostsAtMostTheVaultsTailFees(uint256 seed) public {
        int24 step = int24(int256(60 * (1 + seed % 3)));
        int24 lo = -int24(int256(60 * (1 + (seed >> 8) % 12)));
        int24 hi = int24(int256(60 * (1 + (seed >> 16) % 12)));
        int24 a = int24(int256(240 + (seed >> 24) % 961));
        int24 c = int24(int256((seed >> 40) % 1201)) - 300;
        uint256 s = vm.snapshotState();
        Out memory b = _moved(false, lo, hi, step, c, a);
        vm.revertToStateAndDelete(s);
        Out memory d = _moved(true, lo, hi, step, c, a);
        int256 tol = int256(FullMath.mulDiv(d.pmFees, 1e18, d.card.realValue) / 1e4) + 1e6;
        assertLe(d.cum, b.cum + tol, "a tail never adds a gain");
        int256 lost = b.counted > d.counted ? _frac(b.counted - d.counted, d) : int256(0);
        assertGe(d.cum, b.cum - lost - tol, "dust costs at most the vault's fees on the tails");
    }

    /// A move to [240, 360] in the middle of the launch range, swings far into the twin's side: an honest loss.
    function _hide(bool dust) internal returns (Out memory o) {
        _world(3000, 60, 1200, 20e18);
        _raceTheLaunch();
        _move(-60, 60, 10);
        if (dust) _dust(-1200, 1200, 60, 1e9);
        _swings(-900, 900, 12);
        o = _close(300);
    }

    /// The vault's own concentrated range, crossed by every swing, cannot offset the twin's edge on the rest of the
    /// same tail: each price interval is scored on its own.
    function test_dustCannotHideTheTwinsEdge_behindTheVaultsOwnRange() public {
        uint256 s = vm.snapshotState();
        Out memory b = _hide(false);
        vm.revertToStateAndDelete(s);
        Out memory a = _hide(true);
        _log("no dust, a vault on [240, 360], swings between -900 and 900", b);
        _log("1e9 dust on every 60-tick spacing, same swaps", a);
        assertEq(a.card.flags & Layout.F_APPROX, Layout.F_APPROX);
        assertLt(b.cum, 0, "honest: the twin earned more");
        assertLe(a.cum, b.cum, "and the dust does not hide it");
        assertEq(a.pay, 0);
    }

    /// Others only on [-1200, 1200], one-wei dust on every spacing above it: each one-wei step rounds its fee up to a
    /// whole wei over one unit of liquidity, so the pool's fee growth over the tail runs far past what the price path
    /// paid. The tail values the vault from the price path, so the excluded fee stays what the vault earned.
    function _empty(bool dust) internal returns (Out memory o) {
        _world(3000, 60, 1200, 0);
        _lp(hkey, -1200, 1200, 20e18, bytes32(uint256(11)));
        _raceTheLaunch();
        _move(-300, 300, 10);
        if (dust) {
            _dust(-600, 1200, 60, 1e9);
            _dust(1200, 2400, 60, 1);
        }
        _swings(1800, 300, 12);
        o = _close(300);
    }

    function test_oneWeiDustInAnEmptyRegion_cannotInflateTheVaultsTailFee() public {
        uint256 s = vm.snapshotState();
        Out memory b = _empty(false);
        vm.revertToStateAndDelete(s);
        Out memory a = _empty(true);
        _log("no dust, others on [-1200, 1200], swings between 300 and 1800", b);
        _log("dust, one-wei liquidity above 1200", a);
        assertEq(a.card.flags & Layout.F_APPROX, Layout.F_APPROX);
        assertLe(a.counted + a.excluded, a.pmFees + 1e6, "the tails never value the vault above what it earned");
        assertLe(a.cum, b.cum, "a tail never adds a gain");
        assertGe(a.cum, b.cum - _frac(b.counted - a.counted, a), "dust costs at most the vault's fees on the tails");
    }
}
