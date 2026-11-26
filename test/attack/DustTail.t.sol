// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {AttackBase} from "../utils/AttackBase.sol";

/// Dust liquidity on every tick spacing makes every swap longer than four crossings end in a tail. The tail is walked
/// tick by tick and credited piece by piece like replayed steps, and the real arm is the PoolManager's own fee, so a
/// dusted race scores as the honest one.
contract DustTailTest is AttackBase {
    /// Dust moves a race's delta and both its results by at most a hundred-millionth of its holding (1e18 is the
    /// whole holding), and its pay by at most a millionth of the honest pay.
    uint256 constant TOL = 1e10;
    uint256 constant PAY_TOL = 1e12;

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

    /// Every price target is a wei above its tick's price: a swap down that ends exactly on an initialized tick's price
    /// leaves the pool one tick lower, so a dust tick there would move the mark by a tick for a reason of the
    /// PoolManager's, not the hook's.
    function _to(int24 t) internal {
        _swTo(hkey, hid, _sq(t) + 1);
    }

    function _swings(int24 lo, int24 hi, uint256 n) internal {
        for (uint256 i; i < n; i++) {
            _next(1 hours);
            _to(i % 2 == 0 ? lo : hi);
        }
    }

    function _close(int24 at) internal returns (Out memory o) {
        _to(at);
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

    function _equal(Out memory b, Out memory a) internal pure {
        assertEq(a.card.flags & Layout.F_APPROX, Layout.F_APPROX, "dust made the swaps end in tails");
        assertEq(a.card.verdict, b.card.verdict, "dust leaves the verdict");
        assertApproxEqAbs(a.cum, b.cum, TOL, "and the series delta");
        assertApproxEqAbs(a.card.cons, b.card.cons, TOL, "and the conservative result");
        assertApproxEqAbs(a.card.trade, b.card.trade, TOL, "and the trade result");
        assertApproxEqRel(a.pay, b.pay, PAY_TOL, "and the pay");
        assertApproxEqAbs(a.counted + a.excluded, a.pmFees, 64, "the real arm is the fee the vault earned");
        assertApproxEqAbs(b.counted + b.excluded, b.pmFees, 64, "as it is without dust");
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

    /// Before the fix dust cut this paid win's pay by 46% (1.994e15 to 1.077e15 wei).
    function test_dustOnEveryTick_leavesAPaidWinAsTheHonestRun() public {
        uint256 s = vm.snapshotState();
        Out memory b = _run(false, 30, 570);
        vm.revertToStateAndDelete(s);
        Out memory a = _run(true, 30, 570);
        _log("no dust, swaps between ticks 30 and 570", b);
        _log("1e9 dust on every 60-tick spacing, same swaps", a);
        assertEq(b.card.flags & Layout.F_APPROX, 0, "honest: every swap replayed exactly");
        assertEq(b.card.verdict, Layout.WIN);
        assertGt(b.pay, 0);
        _equal(b, a);
    }

    /// The vault's range lies inside the tails, past where each swap broke off. Before the fix the no call of -0.091%
    /// read as a loss of -1.808%, and after the first fix (89cc043) as a loss of -0.983%.
    function test_dustBeforeTheRange_leavesANoCallAsTheHonestRun() public {
        uint256 s = vm.snapshotState();
        Out memory b = _run(false, -330, 930);
        vm.revertToStateAndDelete(s);
        Out memory a = _run(true, -330, 930);
        _log("no dust, swaps between ticks -330 and 930", b);
        _log("1e9 dust on every 60-tick spacing, same swaps", a);
        assertEq(b.card.flags & Layout.F_APPROX, 0, "honest: every swap replayed exactly");
        assertEq(b.card.verdict, Layout.NO_CALL, "honest: a no call");
        assertGe(b.cum, -0.001e18, "of -0.091%");
        _equal(b, a);
        assertEq(a.pay, 0);
    }

    /// A race against the very range it left, dust every 60 or 120 ticks, swings of 360 to 1,800 ticks centred from
    /// -300 to 900.
    function _same(bool dust, int24 c, int24 a, int24 step) internal returns (Out memory o) {
        _world(3000, 60, 600, 20e18);
        _raceTheLaunch();
        (int24 lo, int24 hi) = _sameRange();
        _move(lo, hi, 10);
        if (dust) _dust(-2400, 2400, step, 1e9);
        _swings(c - a, c + a, 12);
        o = _close(300);
    }

    /// forge-config: deep.fuzz.runs = 256
    function testFuzz_dustOnEveryTick_leavesARaceAgainstItsOwnRangeAsTheHonestRun(uint256 seed) public {
        int24 step = int24(int256(60 * (1 + seed % 2)));
        int24 a = int24(int256(180 + (seed >> 8) % 721));
        int24 c = int24(int256((seed >> 24) % 1201)) - 300;
        uint256 s = vm.snapshotState();
        Out memory b = _same(false, c, a, step);
        vm.revertToStateAndDelete(s);
        Out memory d = _same(true, c, a, step);
        if (d.card.flags & Layout.F_APPROX == 0) return;
        _equal(b, d);
    }

    /// The launch range [-1200, 1200] against a move to [300 + lo, 300 + hi], others 40e18 full range and, when `w` is
    /// not zero, `w` more on [cLo, cLo + cw], so the other LPs' depth changes inside the tails; dust every `step`
    /// ticks and twelve swings of `a` ticks either side of `c`.
    struct Moved {
        int24 lo;
        int24 hi;
        int24 step;
        int24 c;
        int24 a;
        int24 cLo;
        int24 cw;
        uint128 w;
    }

    function _moved(bool dust, Moved memory m) internal returns (Out memory o) {
        _world(3000, 60, 1200, 40e18);
        if (m.w != 0) _lp(hkey, m.cLo, m.cLo + m.cw, m.w, bytes32(uint256(77)));
        _raceTheLaunch();
        _move(m.lo, m.hi, 10);
        if (dust) _dust(-2400, 2400, m.step, 1e9);
        _swings(m.c - m.a, m.c + m.a, 12);
        o = _close(300);
    }

    function _shape(uint256 seed, bool varied) internal pure returns (Moved memory m) {
        m.step = int24(int256(60 * (1 + seed % 3)));
        m.lo = -int24(int256(60 * (1 + (seed >> 8) % 12)));
        m.hi = int24(int256(60 * (1 + (seed >> 16) % 12)));
        m.a = int24(int256(240 + (seed >> 24) % 961));
        m.c = int24(int256((seed >> 40) % 1201)) - 300;
        if (varied) {
            m.cLo = int24(int256(60 * ((seed >> 56) % 31))) - 600;
            m.cw = int24(int256(60 * (1 + (seed >> 72) % 10)));
            m.w = uint128(1e18 + (seed >> 88) % 80e18);
        }
    }

    function _compareMoved(uint256 seed, bool varied) internal {
        Moved memory m = _shape(seed, varied);
        uint256 s = vm.snapshotState();
        Out memory b = _moved(false, m);
        vm.revertToStateAndDelete(s);
        Out memory d = _moved(true, m);
        if (d.card.flags & Layout.F_APPROX == 0) return;
        _equal(b, d);
    }

    /// Dust spacing, the move's range, swing span and centre: the dusted race scores as the honest one.
    /// forge-config: deep.fuzz.runs = 256
    function testFuzz_dust_leavesAMovedRaceAsTheHonestRun(uint256 seed) public {
        _compareMoved(seed, false);
    }

    /// The same with another LP concentrated on a random range, so the tails cross changes of depth: each is a cut,
    /// and each piece is scored at its own depth.
    /// forge-config: deep.fuzz.runs = 256
    function testFuzz_dust_leavesTheResult_whereTheOtherLiquidityVaries(uint256 seed) public {
        _compareMoved(seed, true);
    }

    /// A move from a narrow launch [-360, 360] to a wide [-900, 1500] over thin other liquidity: the twin holds more
    /// than the vault where the price trades, and its steps there are thin. `dust` 1 puts dust on every spacing; 2 only
    /// one position whose ticks are the twin's edges, -360 and 360, which every swing crosses twice, replayed
    /// exactly.
    function _twinHeavy(uint256 dust) internal returns (Out memory o) {
        _world(3000, 60, 360, 2e18);
        _raceTheLaunch();
        _move(-1200, 1200, 10);
        if (dust == 1) _dust(-1800, 1800, 60, 1e9);
        if (dust == 2) _lp(hkey, -360, 360, 1e9, bytes32(uint256(91)));
        _swings(-600, 600, 12);
        o = _close(300);
    }

    /// A thin step leaves the owner's fee out and nets it against the twin's capped credit, over the whole step. With
    /// no initialized tick at the twin's edges the swaps here are single steps, so the vault's fees outside the twin
    /// offset the twin's credit inside it; a tick at each edge splits them, and the fees outside count on their own,
    /// clipped. That is the step rule, not the tail: one dust position on the edges, replayed exactly, move the result
    /// as much as dust on every tick, whose tails score as those exact steps.
    function test_dustAtTheTwinsEdges_splitsAThinStep_theTailAddsNothing_stated() public {
        uint256 s = vm.snapshotState();
        Out memory b = _twinHeavy(0);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory e = _twinHeavy(2);
        vm.revertToStateAndDelete(s);
        Out memory a = _twinHeavy(1);
        _log("no dust, a narrow twin over thin liquidity", b);
        _log("dust on the twin's two edges only, replayed exactly", e);
        _log("1e9 dust on every 60-tick spacing, tails", a);
        assertEq(b.card.flags & Layout.F_THIN, Layout.F_THIN, "honest: thin steps");
        assertEq(e.card.flags & Layout.F_APPROX, 0, "the edge dust is replayed exactly");
        _equal(e, a);
        assertLt(e.cum, b.cum, "stated: splitting the thin steps at the twin's edges lowers the result");
    }

    function _edges(uint256 others, int24 swing, bool dust) internal returns (Out memory o) {
        _world(3000, 60, 360, others);
        _raceTheLaunch();
        _move(-1200, 1200, 10);
        if (dust) _lp(hkey, -360, 360, 1e9, bytes32(uint256(91)));
        _swings(-swing, swing, 12);
        o = _close(300);
    }

    /// The vault's firing record reads `trade`, the result against the twin's fair share. A thin step credits the twin
    /// that share whether it is split or not, and splitting it at the twin's edges only lets the vault's fees outside the
    /// twin count, clipped, instead of being left out with the rest of the step. So dust on the edges can raise the
    /// stricter result's loss but never lowers `trade`, at any depth of the other liquidity.
    function test_dustAtTheTwinsEdges_movesTheFireRecordAtMost_stated() public {
        uint256[3] memory others = [uint256(2e18), 5e18, 20e18];
        int24[2] memory swings = [int24(600), 900];
        int256 lowest = type(int256).max;
        for (uint256 i; i < 3; i++) {
            for (uint256 j; j < 2; j++) {
                uint256 s = vm.snapshotState();
                Out memory b = _edges(others[i], swings[j], false);
                vm.revertToStateAndDelete(s);
                s = vm.snapshotState();
                Out memory e = _edges(others[i], swings[j], true);
                vm.revertToStateAndDelete(s);
                console2.log("others' liquidity (1e18), swing ticks", others[i] / 1e18, uint256(int256(swings[j])));
                console2.log("  verdicts, no dust and dust", b.card.verdict, e.card.verdict);
                console2.log(
                    "  thin flag, no dust and dust", b.card.flags & Layout.F_THIN, e.card.flags & Layout.F_THIN
                );
                emit log_named_decimal_int("  trade, no dust %", b.card.trade * 100, 18);
                emit log_named_decimal_int("  trade, dust on the twin's edges %", e.card.trade * 100, 18);
                emit log_named_decimal_int("  cons, no dust %", b.card.cons * 100, 18);
                emit log_named_decimal_int("  cons, dust on the twin's edges %", e.card.cons * 100, 18);
                if (e.card.trade - b.card.trade < lowest) lowest = e.card.trade - b.card.trade;
            }
        }
        emit log_named_decimal_int("lowest change in trade from the edge dust, %", lowest * 100, 18);
        assertGe(lowest, -int256(TOL), "edge dust never deepens the fair result");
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
    /// same tail: each piece is scored on its own. A comparison over the whole tail once lifted this loss of -2.332%
    /// to -0.500%.
    function test_dustCannotHideTheTwinsEdge_behindTheVaultsOwnRange() public {
        uint256 s = vm.snapshotState();
        Out memory b = _hide(false);
        vm.revertToStateAndDelete(s);
        Out memory a = _hide(true);
        _log("no dust, a vault on [240, 360], swings between -900 and 900", b);
        _log("1e9 dust on every 60-tick spacing, same swaps", a);
        assertLt(b.cum, -0.02e18, "honest: the twin earned more");
        _equal(b, a);
        assertEq(a.pay, 0);
    }

    /// Others only on [-1200, 1200], one-wei dust on every spacing above it: each one-wei step rounds its fee up to a
    /// whole wei over one unit of liquidity, so the pool's fee growth there runs far past what the price path paid. The
    /// tail credits pieces from the price path, and the real arm reads the vault's own ranges, which hold its
    /// liquidity.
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

    /// The price-split estimate this guards against valued the vault's tail fee at 3.4e20 wei against 1.6e16 earned and
    /// turned a loss of -0.459% into a paid win.
    function test_oneWeiDustInAnEmptyRegion_cannotInflateTheVaultsTailFee() public {
        uint256 s = vm.snapshotState();
        Out memory b = _empty(false);
        vm.revertToStateAndDelete(s);
        Out memory a = _empty(true);
        _log("no dust, others on [-1200, 1200], swings between 300 and 1800", b);
        _log("dust, one-wei liquidity above 1200", a);
        assertLe(a.counted + a.excluded, a.pmFees, "the real arm never above what the vault earned");
        assertEq(b.card.verdict, Layout.LOSS);
        _equal(b, a);
        assertEq(a.pay, 0);
    }

    /// Others only on [-1200, 1200] and another 30e18 on [120, 420], inside the vault's [0, 600]. One-wei positions on
    /// every other spacing above 1200 flip the liquidity between nothing and one wei at every tick there, so a swing
    /// down from 3000 crosses thirty such ticks before it reaches the vault. Measured against the liquidity there,
    /// each would be a cut and the cuts would run out before the depth changes at 420 and 120; measured against what
    /// the racing seats hold there, nothing, none is.
    function _stretch(bool dust) internal returns (Out memory o) {
        _world(3000, 60, 1200, 0);
        _lp(hkey, -1200, 1200, 20e18, bytes32(uint256(11)));
        _lp(hkey, 120, 420, 30e18, bytes32(uint256(12)));
        _raceTheLaunch();
        _move(-300, 300, 10);
        if (dust) {
            for (int24 t = 1200; t < 3600; t += 120) {
                _lp(hkey, t, t + 60, 1, bytes32(uint256(int256(t) + 2e6)));
            }
        }
        _swings(3000, 270, 12);
        o = _close(300);
    }

    function test_oneWeiTicksInAnEmptyStretch_cannotUseUpTheCuts() public {
        uint256 s = vm.snapshotState();
        Out memory b = _stretch(false);
        vm.revertToStateAndDelete(s);
        Out memory a = _stretch(true);
        _log("no dust, swings between 3000 and 270", b);
        _log("one-wei ticks flipping above 1200", a);
        assertEq(b.card.flags & Layout.F_APPROX, 0, "honest: replayed exactly");
        _equal(b, a);
    }

    /// A rump: the curator empties the vault right after its move to [0, 600], so the range holds almost nothing and is
    /// scored at the size it moved at. One-wei ticks on every spacing inside it split each wash into many PoolManager
    /// steps, each rounding its fee up over that tiny liquidity, so the range's fee growth inside runs above its price
    /// path. A tail counts the real fee only up to what its pieces credit from the price path, on which the twin is
    /// credited too, and leaves the rounding out; the record can fall by what the exactly replayed swaps count of it,
    /// never rise.
    function _rump(bool dust) internal returns (Out memory o) {
        _world(3000, 60, 1200, 0);
        _raceTheLaunch();
        _move(-300, 300, 10);
        _withdraw(CURATOR, vault.balanceOf(CURATOR));
        if (dust) _dust(0, 600, 60, 1);
        for (uint256 i; i < 40; i++) {
            _next(60);
            _to(i % 2 == 0 ? int24(30) : int24(570));
        }
        o = _close(300);
    }

    function test_aRumpsOneWeiTicks_cannotInflateItsTailFee() public {
        uint256 s = vm.snapshotState();
        Out memory b = _rump(false);
        vm.revertToStateAndDelete(s);
        Out memory a = _rump(true);
        _log("a rump, washes between 30 and 570", b);
        _log("the same with one-wei ticks inside its range", a);
        assertEq(a.card.flags & Layout.F_APPROX, Layout.F_APPROX, "the washes end in tails");
        assertGt(a.excluded, b.excluded, "what the PoolManager's rounding adds on the tails is left out");
        assertLe(a.cum, b.cum + int256(TOL), "so the record is no higher");
        assertEq(a.pay, 0);
    }
}
