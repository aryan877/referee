// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SwapMath} from "@uniswap/v4-core/src/libraries/SwapMath.sol";
import {UnsafeMath} from "@uniswap/v4-core/src/libraries/UnsafeMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout as L} from "./libraries/Layout.sol";
import {RangeMath} from "./libraries/RangeMath.sol";
import {CreditMath} from "./libraries/CreditMath.sol";
import {Step, StepCredit, TwinRanges, ReplayIn, ReplayOut} from "./types/RefereeTypes.sol";

contract RefereeReplay {
    uint256 internal constant REPLAY_CROSSINGS = 4;
    uint256 internal constant REPLAY_STEPS = 8;
    uint256 internal constant PIPS = 1_000_000;
    uint256 internal constant SPREAD = 16;
    uint256 internal constant MAX_CUTS = 24;

    address public immutable poolManager;

    constructor(address pm) {
        poolManager = pm;
    }

    struct SwapIn {
        uint256 ss;
        int24 sp;
        uint160 sqrtP;
        int24 tick;
        uint24 swapFee;
        uint256 pf;
        uint128 liq;
        uint160 sqrtPost;
        int24 tickPost;
        uint256 dG;
        bool zfo;
        int256 amountSpecified;
        uint160 limit;
        uint256 gPost;
    }

    struct Rep {
        int256 rem;
        uint160 s;
        int24 t;
        uint128 liq;
        uint256 gSum;
        uint256 cross;
        uint256 feeSum;
    }

    struct Arms {
        uint256 ticks;
        uint256 positions;
        uint256 live;
        TwinRanges twin;
        uint256[2] growth;
        uint256 cons;
        uint256 real;
        uint256 leftOutTrade;
        uint256 excluded;
        bool off;
        bool thin;
        bool clipped;
        uint256 lo;
        uint256 lr;
        uint256 num;
        uint256 den;
    }

    struct Seg {
        uint160 sA;
        uint160 sB;
        int24 t;
        uint256 lMin;
        uint256 lMax;
        uint256 g;
        uint256 key;
    }

    struct Walk {
        int24 t;
        uint256 liq;
        uint256 mask;
        uint256 cuts;
        Seg cur;
        int16 wordPos;
        uint256 word;
        bool cached;
        int24[24] e;
        uint256 ne;
        uint256 ei;
    }

    /// @notice Credits each racing owner over a crossing swap. The first steps, up to the fourth crossing or eighth step,
    ///         are replayed exactly. The rest of the swap, the tail, is walked tick by tick for the pool's liquidity and
    ///         cut into pieces at every racing range edge and, inside a racing range, wherever that liquidity spreads by
    ///         more than 2^-16 of its least or of what the racing seats hold there, a bound that doubles with each such
    ///         cut, at most 24. Each piece is credited as one replayed step, at its thinnest liquidity where the owner
    ///         holds at least the twin's and at its deepest where the twin holds more, so a piece never scores the owner
    ///         above the steps it joins. The real arm is the owner's exact fee from its ranges' fee growth inside; on a
    ///         tail the part counted is at most what the pieces credit, and the rest is excluded.
    function replayCredit(ReplayIn calldata w) external view returns (ReplayOut memory out) {
        SwapIn memory x = _decode(w);
        (Step[] memory steps, uint256 n, bool exact, Rep memory r) = _replay(x);
        out.exact = exact;
        uint256 packed = w.packed;
        uint256 mask = uint8(packed >> L.PRE_RACING);
        Arms[3] memory a;
        for (uint256 i; i < L.K; i++) {
            if ((mask >> i) & 1 == 0) continue;
            a[i] = _arms(
                w.seats[i].ticks,
                w.seats[i].positions,
                w.seats[i].live,
                w.seats[i].hot,
                w.seats[i].scaleDen,
                (packed >> (L.PRE_TWIN_OFF + i)) & 1 != 0
            );
            for (uint256 k; k < n; k++) {
                _creditStep(steps[k], a[i], x.zfo);
            }
        }
        if (!exact) _tail(x, r, a, mask);
        for (uint256 i; i < L.K; i++) {
            if ((mask >> i) & 1 == 0) continue;
            _settle(a[i], _exactReal(x, a[i], w.seats[i].insidePre), exact);
            out.seats[i].growth = a[i].growth;
            out.seats[i].cons = a[i].cons;
            out.seats[i].real = a[i].real;
            out.seats[i].leftOutTrade = a[i].leftOutTrade;
            out.seats[i].excluded = a[i].excluded;
            if (a[i].thin) out.thinSeats |= uint256(1) << i;
            if (a[i].clipped) out.clippedSeats |= uint256(1) << i;
        }
    }

    function _decode(ReplayIn calldata w) internal pure returns (SwapIn memory x) {
        uint256 packed = w.packed;
        x.ss = w.stateSlot;
        x.sqrtP = uint160(packed);
        x.tick = int24(uint24(packed >> L.SLOT0_TICK));
        x.swapFee = uint24(packed >> L.PRE_FEE);
        x.pf = uint16(packed >> L.PRE_PROTOCOL);
        x.sqrtPost = uint160(w.slot0Post);
        x.tickPost = int24(uint24(w.slot0Post >> L.SLOT0_TICK));
        x.liq = uint128(w.liquidityPre);
        x.dG = w.feeGrowthDelta;
        x.amountSpecified = w.amountSpecified;
        x.limit = uint160(w.sqrtPriceLimit);
        x.sp = int24(uint24(w.tickSpacing));
        x.zfo = w.zeroForOne;
        x.gPost = w.feeGrowthGlobal;
    }

    function _replay(SwapIn memory w)
        internal
        view
        returns (Step[] memory steps, uint256 n, bool exact, Rep memory r)
    {
        steps = new Step[](REPLAY_STEPS);
        r = Rep(w.amountSpecified, w.sqrtP, w.tick, w.liq, 0, 0, 0);
        while (!(r.rem == 0 || r.s == w.limit)) {
            if (n == REPLAY_STEPS || r.cross > REPLAY_CROSSINGS) break;
            _replayStep(r, w, steps[n]);
            n++;
        }
        if (r.rem == 0 || r.s == w.limit) {
            if (r.s == w.sqrtPost && r.gSum == w.dG) return (steps, n, true, r);
            n = 0;
            r = Rep(0, w.sqrtP, w.tick, w.liq, 0, 0, 0);
        }
    }

    function _replayStep(Rep memory r, SwapIn memory w, Step memory st) internal view {
        (int24 tn, bool init) = _nextInit(w.ss, w.sp, r.t, w.zfo);
        if (tn < TickMath.MIN_TICK) tn = TickMath.MIN_TICK;
        if (tn > TickMath.MAX_TICK) tn = TickMath.MAX_TICK;
        st.sA = r.s;
        st.tA = r.t;
        st.liq = r.liq;
        uint160 sn = TickMath.getSqrtPriceAtTick(tn);
        _stepMath(r, w, st, sn);
        if (st.sB == sn) {
            if (init) _cross(r, w.ss, tn, w.zfo);
            unchecked {
                r.t = w.zfo ? tn - 1 : tn;
            }
        } else if (st.sB == w.sqrtPost) {
            r.t = w.tickPost;
        }
        r.s = st.sB;
        st.tB = r.t;
    }

    function _stepMath(Rep memory r, SwapIn memory w, Step memory st, uint160 sn) internal pure {
        (uint160 s2, uint256 ain, uint256 aout, uint256 fee) =
            SwapMath.computeSwapStep(r.s, SwapMath.getSqrtPriceTarget(w.zfo, sn, w.limit), r.liq, r.rem, w.swapFee);
        unchecked {
            if (w.amountSpecified > 0) r.rem -= int256(aout);
            else r.rem += int256(ain + fee);
            if (w.pf > 0) fee -= (w.swapFee == w.pf) ? fee : (ain + fee) * w.pf / 1_000_000;
            if (r.liq > 0) {
                st.g = UnsafeMath.simpleMulDiv(fee, L.Q128, r.liq);
                r.gSum += st.g;
            }
        }
        st.fee = fee;
        r.feeSum += fee;
        st.sB = s2;
    }

    function _cross(Rep memory r, uint256 ss, int24 tn, bool zfo) internal view {
        r.cross++;
        int128 net = int128(int256(_extsloadOne(_mapSlot(int256(tn), ss + StateLibrary.TICKS_OFFSET))) >> 128);
        unchecked {
            if (zfo) net = -net;
        }
        int256 nl = int256(uint256(r.liq)) + net;
        r.liq = nl < 0 ? 0 : uint128(uint256(nl));
    }

    function _nextInit(uint256 ss, int24 sp, int24 tick, bool lte)
        internal
        view
        returns (int24 next, bool initialized)
    {
        uint256 word =
            _extsloadOne(_mapSlot(int256(CreditMath.wordOf(tick, lte, sp)), ss + StateLibrary.TICK_BITMAP_OFFSET));
        return CreditMath.nextInitialized(tick, lte, word, sp);
    }

    function _arms(uint256 ticks, uint256 positions, uint256 live, uint256 rh, uint256 den, bool off)
        internal
        pure
        returns (Arms memory a)
    {
        a.ticks = ticks;
        a.positions = positions > 2 ? 2 : positions;
        a.live = live;
        a.off = off;
        (a.num, a.den) = den != 0 ? (RangeMath.sum(live), den) : (1, 1);
        a.twin = CreditMath.ranges(rh);
    }

    function _realOf(Step memory st, uint256 lr) internal pure returns (uint256 real) {
        real = FullMath.mulDiv(st.g, lr, L.Q128);
        if (real > st.fee) real = st.fee;
    }

    function _creditStep(Step memory st, Arms memory a, bool zfo) internal pure {
        if (st.fee == 0 || st.liq == 0) return;
        uint256 lr = RangeMath.inRange(a.ticks, a.live, a.positions, st.tA);
        (a.lo, a.lr) = (st.liq > lr ? st.liq - lr : 0, lr);
        if (a.num != a.den) {
            uint256 open = FullMath.mulDiv(lr, a.den, a.num);
            st = CreditMath.atOpening(st, lr, open);
            lr = open;
        }
        uint256 real = _realOf(st, lr);
        StepCredit memory c;
        CreditMath.twinStep(st, a.twin, lr, zfo, c);
        if (a.off || c.thin) {
            if (c.thin) a.thin = true;
            a.leftOutTrade += c.trade;
            if (c.capped > real) a.cons += c.capped - real;
            a.excluded += real;
            return;
        }
        a.growth[0] += c.growth[0];
        a.growth[1] += c.growth[1];
        uint256 ex = c.excess > real ? real : c.excess;
        a.cons += a.lo == 0 && c.cons < real - ex ? real - ex : c.cons;
        if (ex != 0) a.clipped = true;
        a.real += real - ex;
        a.excluded += ex;
    }

    function _tail(SwapIn memory x, Rep memory r, Arms[3] memory a, uint256 mask) internal view {
        Walk memory k;
        (k.t, k.liq, k.mask) = (r.t, r.liq, mask);
        k.cur = Seg(r.s, 0, r.t, r.liq, r.liq, 0, 0);
        _edges(k, x, a);
        Seg[3] memory acc;
        while (_advance(k, acc, a, x)) {}
        for (uint256 i; i < L.K; i++) {
            if ((mask >> i) & 1 != 0) _flush(acc[i], a[i], x.zfo);
        }
    }

    function _advance(Walk memory k, Seg[3] memory acc, Arms[3] memory a, SwapIn memory x)
        internal
        view
        returns (bool)
    {
        (int24 tn, bool init) = _nextInitCached(k, x);
        if (tn < TickMath.MIN_TICK) tn = TickMath.MIN_TICK;
        if (tn > TickMath.MAX_TICK) tn = TickMath.MAX_TICK;
        int24 stop = tn;
        bool edge;
        if (k.ei < k.ne && (x.zfo ? k.e[k.ei] >= tn : k.e[k.ei] <= tn)) (stop, edge) = (k.e[k.ei], true);
        if (
            x.zfo
                ? stop <= x.tickPost
                : stop > x.tickPost || (stop == x.tickPost && TickMath.getSqrtPriceAtTick(stop) == x.sqrtPost)
        ) {
            k.cur.sB = x.sqrtPost;
            _emit(k, acc, a, x);
            return false;
        }
        while (k.ei < k.ne && k.e[k.ei] == stop) k.ei++;
        uint256 nl = k.liq;
        if (init && stop == tn) nl = _netAt(x.ss, tn, x.zfo, nl);
        unchecked {
            k.t = x.zfo ? stop - 1 : stop;
        }
        bool cut = !edge && _cutHere(k, a, nl);
        if (edge || cut) {
            uint160 sn = TickMath.getSqrtPriceAtTick(stop);
            k.cur.sB = sn;
            _emit(k, acc, a, x);
            if (cut) k.cuts++;
            k.cur = Seg(sn, 0, k.t, nl, nl, 0, 0);
        } else if (nl < k.cur.lMin) {
            k.cur.lMin = nl;
        } else if (nl > k.cur.lMax) {
            k.cur.lMax = nl;
        }
        k.liq = nl;
        return true;
    }

    function _cutHere(Walk memory k, Arms[3] memory a, uint256 nl) internal pure returns (bool) {
        if (k.cuts >= MAX_CUTS || !_wide(k.cur.lMin, k.cur.lMax, nl, nl, k.cuts, 0)) return false;
        uint256 held = _scale(k, a);
        return held != 0 && _wide(k.cur.lMin, k.cur.lMax, nl, nl, k.cuts, held);
    }

    function _edges(Walk memory k, SwapIn memory x, Arms[3] memory a) internal pure {
        for (uint256 i; i < L.K; i++) {
            if ((k.mask >> i) & 1 == 0) continue;
            for (uint256 j; j < a[i].positions; j++) {
                if (uint128(a[i].live >> (128 * j)) == 0) continue;
                _addEdge(k, x, RangeMath.lo(a[i].ticks, j));
                _addEdge(k, x, RangeMath.hi(a[i].ticks, j));
            }
            for (uint256 j; j < 2; j++) {
                if (a[i].twin.l[j] == 0) continue;
                _addEdge(k, x, a[i].twin.lo[j]);
                _addEdge(k, x, a[i].twin.hi[j]);
            }
        }
        for (uint256 i = 1; i < k.ne; i++) {
            int24 y = k.e[i];
            uint256 j = i;
            for (; j > 0 && (x.zfo ? k.e[j - 1] < y : k.e[j - 1] > y); j--) {
                k.e[j] = k.e[j - 1];
            }
            k.e[j] = y;
        }
    }

    function _addEdge(Walk memory k, SwapIn memory x, int24 e) internal pure {
        if (x.zfo ? (e > x.tickPost && e <= k.t) : (e > k.t && e <= x.tickPost)) k.e[k.ne++] = e;
    }

    /// @dev Whether a piece's liquidity would spread past 2^-16 of its least or of `ref`, what the racing seats hold
    ///      in it, whichever is larger; the bound doubles with each cut made.
    function _wide(uint256 lMin, uint256 lMax, uint256 nMin, uint256 nMax, uint256 cuts, uint256 ref)
        internal
        pure
        returns (bool)
    {
        uint256 lo = nMin < lMin ? nMin : lMin;
        uint256 hi = nMax > lMax ? nMax : lMax;
        return hi - lo > (lo > ref ? lo : ref) >> (cuts < SPREAD ? SPREAD - cuts : 0);
    }

    function _scale(Walk memory k, Arms[3] memory a) internal pure returns (uint256 s) {
        for (uint256 i; i < L.K; i++) {
            if ((k.mask >> i) & 1 == 0) continue;
            uint256 v = _held(a[i], _key(a[i], k.cur.t));
            if (v > s) s = v;
        }
    }

    function _held(Arms memory a, uint256 key) internal pure returns (uint256 v) {
        v = uint200(key);
        for (uint256 j; j < 2; j++) {
            if ((key >> (200 + j)) & 1 != 0) v += a.twin.l[j];
        }
    }

    function _emit(Walk memory k, Seg[3] memory acc, Arms[3] memory a, SwapIn memory x) internal pure {
        Seg memory cur = k.cur;
        cur.g = _growth(cur.sA, cur.sB, x);
        for (uint256 i; i < L.K; i++) {
            if ((k.mask >> i) & 1 == 0) continue;
            Seg memory c = acc[i];
            uint256 key = _key(a[i], cur.t);
            if (key != 0 && key == c.key && !_wide(c.lMin, c.lMax, cur.lMin, cur.lMax, k.cuts, _held(a[i], key))) {
                c.sB = cur.sB;
                c.g += cur.g;
                if (cur.lMin < c.lMin) c.lMin = cur.lMin;
                if (cur.lMax > c.lMax) c.lMax = cur.lMax;
                continue;
            }
            _flush(c, a[i], x.zfo);
            (c.sA, c.sB, c.t, c.lMin, c.lMax, c.g, c.key) = (cur.sA, cur.sB, cur.t, cur.lMin, cur.lMax, cur.g, key);
        }
    }

    function _key(Arms memory a, int24 t) internal pure returns (uint256 key) {
        key = RangeMath.inRange(a.ticks, a.live, a.positions, t);
        for (uint256 j; j < 2; j++) {
            if (a.twin.l[j] != 0 && a.twin.lo[j] <= t && t < a.twin.hi[j]) key |= uint256(1) << (200 + j);
        }
    }

    function _flush(Seg memory c, Arms memory a, bool zfo) internal pure {
        if (c.key == 0 || c.g == 0) return;
        uint256 lr = uint200(c.key);
        uint256 open = a.num != a.den ? FullMath.mulDiv(lr, a.den, a.num) : lr;
        uint256 l = open >= _held(a, c.key) - lr ? c.lMin : c.lMax;
        l = (l > lr ? l - lr : 0) + lr;
        if (l > type(uint128).max) l = type(uint128).max;
        _creditStep(Step(c.sA, c.sA, c.t, c.t, uint128(l), FullMath.mulDivRoundingUp(c.g, l, L.Q128), c.g), a, zfo);
    }

    function _growth(uint160 a, uint160 b, SwapIn memory x) internal pure returns (uint256) {
        (uint160 p, uint160 q) = a < b ? (a, b) : (b, a);
        if (p == q || x.swapFee <= x.pf || x.swapFee >= PIPS) return 0;
        uint256 g = x.zfo ? FullMath.mulDiv(FullMath.mulDiv(q - p, L.Q128, q), 1 << 96, p) : uint256(q - p) << 32;
        return FullMath.mulDiv(g, x.swapFee - x.pf, PIPS - x.swapFee);
    }

    function _nextInitCached(Walk memory k, SwapIn memory x) internal view returns (int24, bool) {
        int16 wp = CreditMath.wordOf(k.t, x.zfo, x.sp);
        if (!k.cached || wp != k.wordPos) {
            k.word = _extsloadOne(_mapSlot(int256(wp), x.ss + StateLibrary.TICK_BITMAP_OFFSET));
            (k.wordPos, k.cached) = (wp, true);
        }
        return CreditMath.nextInitialized(k.t, x.zfo, k.word, x.sp);
    }

    function _netAt(uint256 ss, int24 tn, bool zfo, uint256 liq) internal view returns (uint256) {
        int256 net = int128(int256(_extsloadOne(_mapSlot(int256(tn), ss + StateLibrary.TICKS_OFFSET))) >> 128);
        int256 nl = zfo ? int256(liq) - net : int256(liq) + net;
        return nl < 0 ? 0 : uint256(nl);
    }

    /// @dev The owner's fee over the whole swap at its size at the move: each range's fee growth inside after the swap
    ///      less before it, as the PoolManager credits a position, times the range's opening liquidity.
    function _exactReal(SwapIn memory x, Arms memory a, uint256[2] calldata pre) internal view returns (uint256 f) {
        for (uint256 j; j < a.positions; j++) {
            uint256 l = uint128(a.live >> (128 * j));
            if (l == 0) continue;
            if (a.num != a.den) l = FullMath.mulDiv(l, a.den, a.num);
            uint256 d;
            unchecked {
                d = _inside(x, RangeMath.lo(a.ticks, j), RangeMath.hi(a.ticks, j)) - pre[j];
            }
            f += FullMath.mulDiv(d, l, L.Q128);
        }
    }

    function _inside(SwapIn memory x, int24 lo, int24 hi) internal view returns (uint256) {
        uint256 base = x.ss + StateLibrary.TICKS_OFFSET;
        uint256 side = x.zfo ? 1 : 2;
        uint256 outLo = _extsloadOne(_mapSlot(int256(lo), base) + side);
        uint256 outHi = _extsloadOne(_mapSlot(int256(hi), base) + side);
        return CreditMath.growthInside(x.tickPost, lo, hi, outLo, outHi, x.gPost);
    }

    /// @dev Books the exact fee: on an exact replay the steps' rounding goes to the counted part, unless the steps
    ///      counted nothing; on a tail the counted part stays at most what the steps and pieces credited.
    function _settle(Arms memory a, uint256 f, bool exact) internal pure {
        uint256 real;
        if (exact && a.real != 0) real = f > a.excluded ? f - a.excluded : 0;
        else real = a.real < f ? a.real : f;
        (a.real, a.excluded) = (real, f - real);
    }

    function _extsloadOne(uint256 slot) internal view returns (uint256 v) {
        address pm = poolManager;
        bytes4 sel = L.EXTSLOAD_ONE;
        assembly ("memory-safe") {
            mstore(0, sel)
            mstore(4, slot)
            if iszero(staticcall(gas(), pm, 0, 0x24, 0, 0x20)) { revert(0, 0) }
            v := mload(0)
        }
    }

    function _mapSlot(int256 key, uint256 base) internal pure returns (uint256 s) {
        assembly ("memory-safe") {
            mstore(0, key)
            mstore(0x20, base)
            s := keccak256(0, 0x40)
        }
    }
}
