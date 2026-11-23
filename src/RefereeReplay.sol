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
        uint256 paid;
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

    /// @notice Replays a crossing swap's steps and credits each racing owner over them: per owner the twin's growth per
    ///         unit on each range, conservative credit, counted and excluded real fees and left-out twin credit; a
    ///         left-out step and the unreplayed tail exclude their real fees and count only the twin's excess over them,
    ///         all per opening unit, with the owner at its size at the move.
    function replayCredit(ReplayIn calldata w) external view returns (ReplayOut memory out) {
        SwapIn memory x = _decode(w);
        (Step[] memory steps, uint256 n, bool exact) = _replay(x);
        out.exact = exact;
        uint256 packed = w.packed;
        uint256 mask = uint8(packed >> L.PRE_RACING);
        for (uint256 i; i < L.K; i++) {
            if ((mask >> i) & 1 == 0) continue;
            Arms memory a = _arms(
                w.seats[i].ticks,
                w.seats[i].positions,
                w.seats[i].live,
                w.seats[i].hot,
                w.seats[i].scaleDen,
                (packed >> (L.PRE_TWIN_OFF + i)) & 1 != 0
            );
            for (uint256 k; k < n; k++) {
                _creditStep(steps[k], a, x.zfo, !exact && k == n - 1);
            }
            out.seats[i].growth = a.growth;
            out.seats[i].cons = a.cons;
            out.seats[i].real = a.real;
            out.seats[i].leftOutTrade = a.leftOutTrade;
            out.seats[i].excluded = a.excluded;
            if (a.thin) out.thinSeats |= uint256(1) << i;
            if (a.clipped) out.clippedSeats |= uint256(1) << i;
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
        x.paid = w.feePaid;
    }

    function _replay(SwapIn memory w) internal view returns (Step[] memory steps, uint256 n, bool exact) {
        steps = new Step[](REPLAY_STEPS + 1);
        Rep memory r = Rep(w.amountSpecified, w.sqrtP, w.tick, w.liq, 0, 0, 0);
        while (!(r.rem == 0 || r.s == w.limit)) {
            if (n == REPLAY_STEPS || r.cross > REPLAY_CROSSINGS) break;
            _replayStep(r, w, steps[n]);
            n++;
        }
        if (r.rem == 0 || r.s == w.limit) {
            if (r.s == w.sqrtPost && r.gSum == w.dG) return (steps, n, true);
            n = 0;
        }
        uint256 remG = w.dG > r.gSum ? w.dG - r.gSum : 0;
        if (n == 0) {
            r = Rep(0, w.sqrtP, w.tick, w.liq, 0, 0, 0);
            remG = w.dG;
        }
        uint256 left = w.paid > r.feeSum ? w.paid - r.feeSum : 0;
        uint256 fee = r.liq == 0 ? 0 : FullMath.mulDiv(remG, r.liq, L.Q128);
        if (fee > left) fee = left;
        steps[n] = Step(r.s, w.sqrtPost, r.t, w.tickPost, r.liq, fee, remG);
        return (steps, n + 1, false);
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

    function _creditStep(Step memory st, Arms memory a, bool zfo, bool tail) internal pure {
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
        if (tail || a.off || c.thin) {
            if (!tail) {
                if (c.thin) a.thin = true;
                a.leftOutTrade += c.trade;
            }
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
