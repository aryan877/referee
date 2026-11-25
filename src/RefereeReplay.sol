// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Slot0, Slot0Library} from "@uniswap/v4-core/src/types/Slot0.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SwapMath} from "@uniswap/v4-core/src/libraries/SwapMath.sol";
import {UnsafeMath} from "@uniswap/v4-core/src/libraries/UnsafeMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout} from "./libraries/Layout.sol";
import {RangeMath} from "./libraries/RangeMath.sol";
import {CreditMath} from "./libraries/CreditMath.sol";
import {Step, StepCredit, TwinRanges, ReplayIn, ReplayOut} from "./types/RefereeTypes.sol";

contract RefereeReplay {
    using Slot0Library for Slot0;

    uint256 internal constant REPLAY_CROSSINGS = 4;
    uint256 internal constant REPLAY_STEPS = 8;
    uint256 internal constant PIPS = 1_000_000;
    uint256 internal constant SPREAD_SHIFT = 16;
    uint256 internal constant MAX_CUTS = 24;
    bytes4 internal constant EXTSLOAD_SLOT = bytes4(keccak256("extsload(bytes32)"));

    address public immutable poolManager;

    constructor(address manager) {
        poolManager = manager;
    }

    struct SwapIn {
        uint256 stateSlot;
        int24 spacing;
        uint160 sqrtPrice;
        int24 tick;
        uint24 swapFee;
        uint256 protocolFee;
        uint128 liquidity;
        uint160 sqrtPriceAfter;
        int24 tickAfter;
        uint256 feeGrowthDelta;
        bool zeroForOne;
        int256 amountSpecified;
        uint160 priceLimit;
        uint256 feeGrowthAfter;
    }

    struct ReplayState {
        int256 remaining;
        uint160 sqrtPrice;
        int24 tick;
        uint128 liquidity;
        uint256 growthSum;
        uint256 crossings;
        uint256 feeSum;
    }

    struct Arms {
        uint256 ticks;
        uint256 count;
        uint256 liquidity;
        TwinRanges twin;
        uint256[2] growth;
        uint256 cons;
        uint256 real;
        uint256 leftOutTrade;
        uint256 excluded;
        bool twinOff;
        bool thin;
        bool clipped;
        uint256 others;
        uint256 realLiquidity;
        uint256 liquidityNow;
        uint256 liquidityAtMove;
    }

    struct Piece {
        uint160 sqrtPriceStart;
        uint160 sqrtPriceEnd;
        int24 tick;
        uint256 minLiquidity;
        uint256 maxLiquidity;
        uint256 feeGrowth;
        uint256 key;
    }

    struct TailWalk {
        int24 tick;
        uint256 liquidity;
        uint256 mask;
        uint256 cuts;
        Piece piece;
        int16 wordPos;
        uint256 word;
        bool cached;
        int24[24] edges;
        uint256 edgeCount;
        uint256 nextEdge;
    }

    /// @notice Credits each racing owner over a crossing swap. The first steps, up to the fourth crossing or eighth step,
    ///         are replayed exactly. The rest of the swap, the tail, is walked tick by tick for the pool's liquidity and
    ///         cut into pieces at every racing range edge and, inside a racing range, wherever that liquidity spreads by
    ///         more than 2^-16 of its least or of what the racing seats hold there, a bound that doubles with each such
    ///         cut, at most 24. Each piece is credited as one replayed step, at its thinnest liquidity where the owner
    ///         holds at least the twin's and at its deepest where the twin holds more, so a piece never scores the owner
    ///         above the steps it joins. The real arm is the owner's exact fee from its ranges' fee growth inside; on a
    ///         tail the part counted is at most what the pieces credit, and the rest is excluded.
    function replayCredit(ReplayIn calldata input) external view returns (ReplayOut memory output) {
        SwapIn memory swap = _decode(input);
        (Step[] memory steps, uint256 count, bool exact, ReplayState memory state) = _replay(swap);
        output.exact = exact;
        uint256 preSwap = input.preSwap;
        uint256 mask = uint8(preSwap >> Layout.PRESWAP_RACING_SHIFT);
        Arms[3] memory arms;
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((mask >> i) & 1 == 0) continue;
            arms[i] = _seatArms(
                input.seats[i].ticks,
                input.seats[i].count,
                input.seats[i].liquidity,
                input.seats[i].twinWord,
                input.seats[i].liquidityAtMove,
                (preSwap >> (Layout.PRESWAP_TWIN_OFF_SHIFT + i)) & 1 != 0
            );
            for (uint256 k; k < count; k++) {
                _creditStep(steps[k], arms[i], swap.zeroForOne);
            }
        }
        if (!exact) _creditTail(swap, state, arms, mask);
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((mask >> i) & 1 == 0) continue;
            _bookExactFee(arms[i], _exactReal(swap, arms[i], input.seats[i].growthInsideBefore), exact);
            output.seats[i].growth = arms[i].growth;
            output.seats[i].cons = arms[i].cons;
            output.seats[i].real = arms[i].real;
            output.seats[i].leftOutTrade = arms[i].leftOutTrade;
            output.seats[i].excluded = arms[i].excluded;
            if (arms[i].thin) output.thinSeats |= uint256(1) << i;
            if (arms[i].clipped) output.clippedSeats |= uint256(1) << i;
        }
    }

    function _decode(ReplayIn calldata input) internal pure returns (SwapIn memory swap) {
        uint256 preSwap = input.preSwap;
        swap.stateSlot = input.stateSlot;
        swap.sqrtPrice = uint160(preSwap);
        swap.tick = Slot0.wrap(bytes32(preSwap)).tick();
        swap.swapFee = uint24(preSwap >> Layout.PRESWAP_FEE_SHIFT);
        swap.protocolFee = uint16(preSwap >> Layout.PRESWAP_PROTOCOL_FEE_SHIFT);
        swap.sqrtPriceAfter = uint160(input.slot0Post);
        swap.tickAfter = Slot0.wrap(bytes32(input.slot0Post)).tick();
        swap.liquidity = uint128(input.liquidityBefore);
        swap.feeGrowthDelta = input.feeGrowthDelta;
        swap.amountSpecified = input.amountSpecified;
        swap.priceLimit = uint160(input.sqrtPriceLimit);
        swap.spacing = int24(uint24(input.tickSpacing));
        swap.zeroForOne = input.zeroForOne;
        swap.feeGrowthAfter = input.feeGrowthAfter;
    }

    function _replay(SwapIn memory swap)
        internal
        view
        returns (Step[] memory steps, uint256 count, bool exact, ReplayState memory state)
    {
        steps = new Step[](REPLAY_STEPS);
        state = ReplayState(swap.amountSpecified, swap.sqrtPrice, swap.tick, swap.liquidity, 0, 0, 0);
        while (!(state.remaining == 0 || state.sqrtPrice == swap.priceLimit)) {
            if (count == REPLAY_STEPS || state.crossings > REPLAY_CROSSINGS) break;
            _replayStep(state, swap, steps[count]);
            count++;
        }
        if (state.remaining == 0 || state.sqrtPrice == swap.priceLimit) {
            if (state.sqrtPrice == swap.sqrtPriceAfter && state.growthSum == swap.feeGrowthDelta) {
                return (steps, count, true, state);
            }
            count = 0;
            state = ReplayState(0, swap.sqrtPrice, swap.tick, swap.liquidity, 0, 0, 0);
        }
    }

    function _replayStep(ReplayState memory state, SwapIn memory swap, Step memory step) internal view {
        (int24 nextTick, bool initialized) =
            _nextInitializedTick(swap.stateSlot, swap.spacing, state.tick, swap.zeroForOne);
        if (nextTick < TickMath.MIN_TICK) nextTick = TickMath.MIN_TICK;
        if (nextTick > TickMath.MAX_TICK) nextTick = TickMath.MAX_TICK;
        step.sqrtPriceStart = state.sqrtPrice;
        step.tickStart = state.tick;
        step.liquidity = state.liquidity;
        uint160 sqrtNext = TickMath.getSqrtPriceAtTick(nextTick);
        _stepMath(state, swap, step, sqrtNext);
        if (step.sqrtPriceEnd == sqrtNext) {
            if (initialized) _crossTick(state, swap.stateSlot, nextTick, swap.zeroForOne);
            unchecked {
                state.tick = swap.zeroForOne ? nextTick - 1 : nextTick;
            }
        } else if (step.sqrtPriceEnd == swap.sqrtPriceAfter) {
            state.tick = swap.tickAfter;
        }
        state.sqrtPrice = step.sqrtPriceEnd;
        step.tickEnd = state.tick;
    }

    function _stepMath(ReplayState memory state, SwapIn memory swap, Step memory step, uint160 sqrtNext)
        internal
        pure
    {
        (uint160 sqrtAfter, uint256 amountIn, uint256 amountOut, uint256 fee) = SwapMath.computeSwapStep(
            state.sqrtPrice,
            SwapMath.getSqrtPriceTarget(swap.zeroForOne, sqrtNext, swap.priceLimit),
            state.liquidity,
            state.remaining,
            swap.swapFee
        );
        unchecked {
            if (swap.amountSpecified > 0) state.remaining -= int256(amountOut);
            else state.remaining += int256(amountIn + fee);
            if (swap.protocolFee > 0) {
                fee -= (swap.swapFee == swap.protocolFee) ? fee : (amountIn + fee) * swap.protocolFee / 1_000_000;
            }
            if (state.liquidity > 0) {
                step.feeGrowth = UnsafeMath.simpleMulDiv(fee, Layout.Q128, state.liquidity);
                state.growthSum += step.feeGrowth;
            }
        }
        step.fee = fee;
        state.feeSum += fee;
        step.sqrtPriceEnd = sqrtAfter;
    }

    function _crossTick(ReplayState memory state, uint256 stateSlot, int24 tick, bool zeroForOne) internal view {
        state.crossings++;
        int128 net = int128(int256(_read(Layout.managerTickSlot(stateSlot, tick))) >> 128);
        unchecked {
            if (zeroForOne) net = -net;
        }
        int256 liquidity = int256(uint256(state.liquidity)) + net;
        state.liquidity = liquidity < 0 ? 0 : uint128(uint256(liquidity));
    }

    function _nextInitializedTick(uint256 stateSlot, int24 spacing, int24 tick, bool lte)
        internal
        view
        returns (int24 next, bool initialized)
    {
        uint256 word = _read(Layout.managerBitmapSlot(stateSlot, CreditMath.bitmapWordOf(tick, lte, spacing)));
        return CreditMath.nextInitialized(tick, lte, word, spacing);
    }

    function _seatArms(
        uint256 ticks,
        uint256 count,
        uint256 liquidity,
        uint256 twinWord,
        uint256 liquidityAtMove,
        bool twinOff
    ) internal pure returns (Arms memory arms) {
        arms.ticks = ticks;
        arms.count = count > 2 ? 2 : count;
        arms.liquidity = liquidity;
        arms.twinOff = twinOff;
        (arms.liquidityNow, arms.liquidityAtMove) =
            liquidityAtMove != 0 ? (RangeMath.total(liquidity), liquidityAtMove) : (1, 1);
        arms.twin = CreditMath.twinRanges(twinWord);
    }

    function _realFee(Step memory step, uint256 liquidity) internal pure returns (uint256 real) {
        real = FullMath.mulDiv(step.feeGrowth, liquidity, Layout.Q128);
        if (real > step.fee) real = step.fee;
    }

    function _creditStep(Step memory step, Arms memory arms, bool zeroForOne) internal pure {
        if (step.fee == 0 || step.liquidity == 0) return;
        uint256 realLiquidity = RangeMath.liquidityInRange(arms.ticks, arms.liquidity, arms.count, step.tickStart);
        (arms.others, arms.realLiquidity) =
            (step.liquidity > realLiquidity ? step.liquidity - realLiquidity : 0, realLiquidity);
        if (arms.liquidityNow != arms.liquidityAtMove) {
            uint256 atMove = FullMath.mulDiv(realLiquidity, arms.liquidityAtMove, arms.liquidityNow);
            step = CreditMath.atMoveSize(step, realLiquidity, atMove);
            realLiquidity = atMove;
        }
        uint256 real = _realFee(step, realLiquidity);
        StepCredit memory credit;
        CreditMath.creditTwin(step, arms.twin, realLiquidity, zeroForOne, credit);
        if (arms.twinOff || credit.thin) {
            if (credit.thin) arms.thin = true;
            arms.leftOutTrade += credit.trade;
            if (credit.capped > real) arms.cons += credit.capped - real;
            arms.excluded += real;
            return;
        }
        arms.growth[0] += credit.growth[0];
        arms.growth[1] += credit.growth[1];
        uint256 excess = credit.excess > real ? real : credit.excess;
        arms.cons += arms.others == 0 && credit.cons < real - excess ? real - excess : credit.cons;
        if (excess != 0) arms.clipped = true;
        arms.real += real - excess;
        arms.excluded += excess;
    }

    function _creditTail(SwapIn memory swap, ReplayState memory state, Arms[3] memory arms, uint256 mask)
        internal
        view
    {
        TailWalk memory walk;
        (walk.tick, walk.liquidity, walk.mask) = (state.tick, state.liquidity, mask);
        walk.piece = Piece(state.sqrtPrice, 0, state.tick, state.liquidity, state.liquidity, 0, 0);
        _collectEdges(walk, swap, arms);
        Piece[3] memory pieces;
        while (_walkTick(walk, pieces, arms, swap)) {}
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((mask >> i) & 1 != 0) _creditPiece(pieces[i], arms[i], swap.zeroForOne);
        }
    }

    function _walkTick(TailWalk memory walk, Piece[3] memory pieces, Arms[3] memory arms, SwapIn memory swap)
        internal
        view
        returns (bool)
    {
        (int24 nextTick, bool initialized) = _nextInitializedCached(walk, swap);
        if (nextTick < TickMath.MIN_TICK) nextTick = TickMath.MIN_TICK;
        if (nextTick > TickMath.MAX_TICK) nextTick = TickMath.MAX_TICK;
        int24 stop = nextTick;
        bool edge;
        if (
            walk.nextEdge < walk.edgeCount
                && (swap.zeroForOne ? walk.edges[walk.nextEdge] >= nextTick : walk.edges[walk.nextEdge] <= nextTick)
        ) (stop, edge) = (walk.edges[walk.nextEdge], true);
        if (
            swap.zeroForOne
                ? stop <= swap.tickAfter
                : stop > swap.tickAfter
                    || (stop == swap.tickAfter && TickMath.getSqrtPriceAtTick(stop) == swap.sqrtPriceAfter)
        ) {
            walk.piece.sqrtPriceEnd = swap.sqrtPriceAfter;
            _closePiece(walk, pieces, arms, swap);
            return false;
        }
        while (walk.nextEdge < walk.edgeCount && walk.edges[walk.nextEdge] == stop) walk.nextEdge++;
        uint256 liquidity = walk.liquidity;
        if (initialized && stop == nextTick) {
            liquidity = _liquidityAcross(swap.stateSlot, nextTick, swap.zeroForOne, liquidity);
        }
        unchecked {
            walk.tick = swap.zeroForOne ? stop - 1 : stop;
        }
        bool cut = !edge && _cutsHere(walk, arms, liquidity);
        if (edge || cut) {
            uint160 sqrtStop = TickMath.getSqrtPriceAtTick(stop);
            walk.piece.sqrtPriceEnd = sqrtStop;
            _closePiece(walk, pieces, arms, swap);
            if (cut) walk.cuts++;
            walk.piece = Piece(sqrtStop, 0, walk.tick, liquidity, liquidity, 0, 0);
        } else if (liquidity < walk.piece.minLiquidity) {
            walk.piece.minLiquidity = liquidity;
        } else if (liquidity > walk.piece.maxLiquidity) {
            walk.piece.maxLiquidity = liquidity;
        }
        walk.liquidity = liquidity;
        return true;
    }

    function _cutsHere(TailWalk memory walk, Arms[3] memory arms, uint256 liquidity) internal pure returns (bool) {
        if (
            walk.cuts >= MAX_CUTS
                || !_spreadTooWide(walk.piece.minLiquidity, walk.piece.maxLiquidity, liquidity, liquidity, walk.cuts, 0)
        ) return false;
        uint256 held = _heldMax(walk, arms);
        return held != 0
            && _spreadTooWide(walk.piece.minLiquidity, walk.piece.maxLiquidity, liquidity, liquidity, walk.cuts, held);
    }

    function _collectEdges(TailWalk memory walk, SwapIn memory swap, Arms[3] memory arms) internal pure {
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((walk.mask >> i) & 1 == 0) continue;
            for (uint256 j; j < arms[i].count; j++) {
                if (uint128(arms[i].liquidity >> (128 * j)) == 0) continue;
                _addEdge(walk, swap, RangeMath.lowerTick(arms[i].ticks, j));
                _addEdge(walk, swap, RangeMath.upperTick(arms[i].ticks, j));
            }
            for (uint256 j; j < 2; j++) {
                if (arms[i].twin.liquidity[j] == 0) continue;
                _addEdge(walk, swap, arms[i].twin.lower[j]);
                _addEdge(walk, swap, arms[i].twin.upper[j]);
            }
        }
        for (uint256 i = 1; i < walk.edgeCount; i++) {
            int24 y = walk.edges[i];
            uint256 j = i;
            for (; j > 0 && (swap.zeroForOne ? walk.edges[j - 1] < y : walk.edges[j - 1] > y); j--) {
                walk.edges[j] = walk.edges[j - 1];
            }
            walk.edges[j] = y;
        }
    }

    function _addEdge(TailWalk memory walk, SwapIn memory swap, int24 edge) internal pure {
        if (
            swap.zeroForOne
                ? (edge > swap.tickAfter && edge <= walk.tick)
                : (edge > walk.tick && edge <= swap.tickAfter)
        ) walk.edges[walk.edgeCount++] = edge;
    }

    /// @dev Whether a piece's liquidity would spread past 2^-16 of its least or of `held`, what the racing seats hold
    ///      in it, whichever is larger; the bound doubles with each cut made.
    function _spreadTooWide(
        uint256 minLiquidity,
        uint256 maxLiquidity,
        uint256 nextMin,
        uint256 nextMax,
        uint256 cuts,
        uint256 held
    ) internal pure returns (bool) {
        uint256 least = nextMin < minLiquidity ? nextMin : minLiquidity;
        uint256 most = nextMax > maxLiquidity ? nextMax : maxLiquidity;
        return most - least > (least > held ? least : held) >> (cuts < SPREAD_SHIFT ? SPREAD_SHIFT - cuts : 0);
    }

    function _heldMax(TailWalk memory walk, Arms[3] memory arms) internal pure returns (uint256 held) {
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((walk.mask >> i) & 1 == 0) continue;
            uint256 seatHeld = _heldLiquidity(arms[i], _coverKey(arms[i], walk.piece.tick));
            if (seatHeld > held) held = seatHeld;
        }
    }

    function _heldLiquidity(Arms memory arms, uint256 key) internal pure returns (uint256 held) {
        held = uint200(key);
        for (uint256 j; j < 2; j++) {
            if ((key >> (200 + j)) & 1 != 0) held += arms.twin.liquidity[j];
        }
    }

    function _closePiece(TailWalk memory walk, Piece[3] memory pieces, Arms[3] memory arms, SwapIn memory swap)
        internal
        pure
    {
        Piece memory current = walk.piece;
        current.feeGrowth = _pieceGrowth(current.sqrtPriceStart, current.sqrtPriceEnd, swap);
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((walk.mask >> i) & 1 == 0) continue;
            Piece memory piece = pieces[i];
            uint256 key = _coverKey(arms[i], current.tick);
            if (
                key != 0 && key == piece.key
                    && !_spreadTooWide(
                        piece.minLiquidity,
                        piece.maxLiquidity,
                        current.minLiquidity,
                        current.maxLiquidity,
                        walk.cuts,
                        _heldLiquidity(arms[i], key)
                    )
            ) {
                piece.sqrtPriceEnd = current.sqrtPriceEnd;
                piece.feeGrowth += current.feeGrowth;
                if (current.minLiquidity < piece.minLiquidity) piece.minLiquidity = current.minLiquidity;
                if (current.maxLiquidity > piece.maxLiquidity) piece.maxLiquidity = current.maxLiquidity;
                continue;
            }
            _creditPiece(piece, arms[i], swap.zeroForOne);
            (
                piece.sqrtPriceStart,
                piece.sqrtPriceEnd,
                piece.tick,
                piece.minLiquidity,
                piece.maxLiquidity,
                piece.feeGrowth,
                piece.key
            ) = (
                current.sqrtPriceStart,
                current.sqrtPriceEnd,
                current.tick,
                current.minLiquidity,
                current.maxLiquidity,
                current.feeGrowth,
                key
            );
        }
    }

    function _coverKey(Arms memory arms, int24 tick) internal pure returns (uint256 key) {
        key = RangeMath.liquidityInRange(arms.ticks, arms.liquidity, arms.count, tick);
        for (uint256 j; j < 2; j++) {
            if (arms.twin.liquidity[j] != 0 && arms.twin.lower[j] <= tick && tick < arms.twin.upper[j]) {
                key |= uint256(1) << (200 + j);
            }
        }
    }

    function _creditPiece(Piece memory piece, Arms memory arms, bool zeroForOne) internal pure {
        if (piece.key == 0 || piece.feeGrowth == 0) return;
        uint256 realLiquidity = uint200(piece.key);
        uint256 atMove = arms.liquidityNow != arms.liquidityAtMove
            ? FullMath.mulDiv(realLiquidity, arms.liquidityAtMove, arms.liquidityNow)
            : realLiquidity;
        uint256 liquidity =
            atMove >= _heldLiquidity(arms, piece.key) - realLiquidity ? piece.minLiquidity : piece.maxLiquidity;
        liquidity = (liquidity > realLiquidity ? liquidity - realLiquidity : 0) + realLiquidity;
        if (liquidity > type(uint128).max) liquidity = type(uint128).max;
        _creditStep(
            Step(
                piece.sqrtPriceStart,
                piece.sqrtPriceStart,
                piece.tick,
                piece.tick,
                uint128(liquidity),
                FullMath.mulDivRoundingUp(piece.feeGrowth, liquidity, Layout.Q128),
                piece.feeGrowth
            ),
            arms,
            zeroForOne
        );
    }

    function _pieceGrowth(uint160 sqrtA, uint160 sqrtB, SwapIn memory swap) internal pure returns (uint256) {
        (uint160 lower, uint160 upper) = sqrtA < sqrtB ? (sqrtA, sqrtB) : (sqrtB, sqrtA);
        if (lower == upper || swap.swapFee <= swap.protocolFee || swap.swapFee >= PIPS) return 0;
        uint256 growth = swap.zeroForOne
            ? FullMath.mulDiv(FullMath.mulDiv(upper - lower, Layout.Q128, upper), 1 << 96, lower)
            : uint256(upper - lower) << 32;
        return FullMath.mulDiv(growth, swap.swapFee - swap.protocolFee, PIPS - swap.swapFee);
    }

    function _nextInitializedCached(TailWalk memory walk, SwapIn memory swap) internal view returns (int24, bool) {
        int16 wordPos = CreditMath.bitmapWordOf(walk.tick, swap.zeroForOne, swap.spacing);
        if (!walk.cached || wordPos != walk.wordPos) {
            walk.word = _read(Layout.managerBitmapSlot(swap.stateSlot, wordPos));
            (walk.wordPos, walk.cached) = (wordPos, true);
        }
        return CreditMath.nextInitialized(walk.tick, swap.zeroForOne, walk.word, swap.spacing);
    }

    function _liquidityAcross(uint256 stateSlot, int24 tick, bool zeroForOne, uint256 liquidity)
        internal
        view
        returns (uint256)
    {
        int256 net = int128(int256(_read(Layout.managerTickSlot(stateSlot, tick))) >> 128);
        int256 crossed = zeroForOne ? int256(liquidity) - net : int256(liquidity) + net;
        return crossed < 0 ? 0 : uint256(crossed);
    }

    /// @dev The owner's fee over the whole swap at its size at the move: each range's fee growth inside after the swap
    ///      less before it, as the PoolManager credits a position, times the range's opening liquidity.
    function _exactReal(SwapIn memory swap, Arms memory arms, uint256[2] calldata growthBefore)
        internal
        view
        returns (uint256 fee)
    {
        for (uint256 j; j < arms.count; j++) {
            uint256 liquidity = uint128(arms.liquidity >> (128 * j));
            if (liquidity == 0) continue;
            if (arms.liquidityNow != arms.liquidityAtMove) {
                liquidity = FullMath.mulDiv(liquidity, arms.liquidityAtMove, arms.liquidityNow);
            }
            uint256 growth;
            unchecked {
                growth = _growthInside(swap, RangeMath.lowerTick(arms.ticks, j), RangeMath.upperTick(arms.ticks, j))
                    - growthBefore[j];
            }
            fee += FullMath.mulDiv(growth, liquidity, Layout.Q128);
        }
    }

    function _growthInside(SwapIn memory swap, int24 lower, int24 upper) internal view returns (uint256) {
        uint256 side = swap.zeroForOne ? 1 : 2;
        uint256 outLo = _read(Layout.managerTickSlot(swap.stateSlot, lower) + side);
        uint256 outHi = _read(Layout.managerTickSlot(swap.stateSlot, upper) + side);
        return CreditMath.growthInside(swap.tickAfter, lower, upper, outLo, outHi, swap.feeGrowthAfter);
    }

    /// @dev Books the exact fee: on an exact replay the steps' rounding goes to the counted part, unless the steps
    ///      counted nothing; on a tail the counted part stays at most what the steps and pieces credited.
    function _bookExactFee(Arms memory arms, uint256 fee, bool exact) internal pure {
        uint256 real;
        if (exact && arms.real != 0) real = fee > arms.excluded ? fee - arms.excluded : 0;
        else real = arms.real < fee ? arms.real : fee;
        (arms.real, arms.excluded) = (real, fee - real);
    }

    /// @dev `extsload(bytes32)` in scratch space: a replay reads a tick or a bitmap word on every step, and the
    ///      ABI-encoded call costs about 270 gas more a read, enough to put the worst exact replay over its bound.
    function _read(uint256 slot) internal view returns (uint256 word) {
        address manager = poolManager;
        bytes4 selector = EXTSLOAD_SLOT;
        assembly ("memory-safe") {
            mstore(0, selector)
            mstore(4, slot)
            if iszero(staticcall(gas(), manager, 0, 0x24, 0, 0x20)) { revert(0, 0) }
            word := mload(0)
        }
    }
}
