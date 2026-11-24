// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout as L} from "./libraries/Layout.sol";
import {RangeMath as M} from "./libraries/RangeMath.sol";

interface IRefereeStorage {
    function sloads(bytes32[] calldata slots) external view returns (bytes32[] memory);
}

contract RefereeLens {
    uint256 internal constant MAX_SWAP_OVERHEAD = 650_000;
    uint256 internal constant TAIL_TICK_OVERHEAD = 60_000;

    IRefereeStorage public immutable hook;

    struct Header {
        uint256 obsTime;
        int256 tickCum;
        int256 obsTick;
        uint256 nextEvent;
        uint256 racing;
        uint256 ringIdx;
        uint256 open;
        uint256 observedBlock;
        bool lapseArmed;
        uint256 lapseBlock;
    }

    struct Seat {
        address owner;
        uint256 nPos;
        uint256 kept;
        uint256 enrolBlock;
        uint256 heldSince;
        uint256 lastTouchBlock;
        int24[4] ticks;
        uint256[2] liquidity;
        bool viaPositionManager;
    }

    struct Race {
        uint256 start;
        uint256 end;
        uint256 markStart;
        uint256 flags;
        uint256 nTwin;
        int24[4] twinTicks;
        uint256[2] twinL;
        uint256 valueOpen;
        uint256 twinShare;
        int24 centre;
    }

    struct Card {
        uint256 start;
        uint256 end;
        uint256 horizon;
        uint256 verdict;
        uint256 flags;
        uint256 twinShare;
        int24 markTick;
        int24 tickAtH;
        uint256 seat;
        uint256 lapseDelay;
        int256 trade;
        int256 cons;
        uint256 realValue;
    }

    constructor(address h) {
        hook = IRefereeStorage(h);
    }

    function _l(uint256 s) internal view returns (uint256) {
        bytes32[] memory a = new bytes32[](1);
        a[0] = bytes32(s);
        return uint256(hook.sloads(a)[0]);
    }

    function _b(PoolId id) internal pure returns (uint256) {
        return L.base(PoolId.unwrap(id));
    }

    /// @notice Published bound on the hook's extra gas over a hookless swap, cold, in any configuration, plus
    ///         `tailTickOverhead` for each initialized tick the swap crosses.
    function maxSwapOverhead() external pure returns (uint256) {
        return MAX_SWAP_OVERHEAD;
    }

    /// @notice Published bound on the hook's extra gas for each initialized tick a swap crosses: a tail past the
    ///         replay's reach is walked tick by tick.
    function tailTickOverhead() external pure returns (uint256) {
        return TAIL_TICK_OVERHEAD;
    }

    /// @notice The pool an owner is watched in, or zero.
    function poolOf(address owner) external view returns (PoolId) {
        return PoolId.wrap(bytes32(_l(L.index(owner))));
    }

    /// @notice Horizon, mark window and the vault of a pool.
    function config(PoolId id) external view returns (uint256 horizon, uint256 markWindow, address vault) {
        uint256 c = _l(_b(id) + L.O_CFG);
        return (uint32(c), uint32(c >> L.CFG_MARK), address(uint160(c >> L.CFG_VAULT)));
    }

    /// @notice The pool's price-observation header.
    function header(PoolId id) external view returns (Header memory x) {
        uint256 h = _l(_b(id));
        x.obsTime = uint40(h);
        x.tickCum = int56(uint56(h >> L.H_CUM));
        x.obsTick = int24(uint24(h >> L.H_OBSTICK));
        x.nextEvent = uint40(h >> L.H_NEXT);
        x.racing = uint8(h >> L.H_RACING);
        x.ringIdx = uint8(h >> L.H_RING);
        x.open = uint8(h >> L.H_OPEN);
        x.observedBlock = uint32(h >> L.H_OBSB);
        x.lapseArmed = (h >> L.H_ARM) & 1 != 0;
        x.lapseBlock = uint32(h >> L.H_LB);
    }

    /// @notice The two tick-cumulative checkpoints a commit is measured against: (mod 2^56) older and newer, with their times.
    function anchor(PoolId id)
        external
        view
        returns (uint256 olderCum, uint256 olderTime, uint256 newerCum, uint256 newerTime)
    {
        uint256 a = _l(_b(id) + L.O_ANCHOR);
        return (
            uint56(a >> L.ANCHOR_OLDER),
            uint40(a >> (L.ANCHOR_OLDER + L.ANCHOR_TIME)),
            uint56(a),
            uint40(a >> L.ANCHOR_TIME)
        );
    }

    /// @notice One ring entry: block, block-open sqrt price, its time and its opening tick.
    function ringAt(PoolId id, uint256 idx)
        external
        view
        returns (uint256 blockNumber, uint160 sqrtPriceX96, uint256 time, int24 tick)
    {
        uint256 e = _l(_b(id) + L.O_RING + (idx & (L.RING - 1)));
        return (uint40(e), uint160(e >> L.RING_SQRT), uint32(e >> L.RING_TIME), int24(uint24(e >> L.RING_TICK)));
    }

    /// @notice A watched owner's position, snapshot and seasoning state.
    function seat(PoolId id, uint256 i) external view returns (Seat memory x) {
        uint256 sb = L.seat(_b(id), i);
        uint256 s0 = _l(sb);
        uint256 s1 = _l(sb + L.S_SNAP);
        uint256 s4 = _l(sb + L.S_SEASON);
        uint256 s5 = _l(sb + L.S_LIVE);
        x.owner = address(uint160(s0));
        x.nPos = uint8(s0 >> L.S0_POSITIONS);
        x.kept = uint24(s0 >> L.S0_KEPT);
        x.enrolBlock = uint40(s0 >> L.S0_ENROL);
        x.heldSince = uint40(s4 >> L.SEASON_SINCE);
        x.lastTouchBlock = uint40(s4 >> L.SEASON_TOUCH);
        x.viaPositionManager = (s0 >> L.S0_POSM) & 1 != 0;
        for (uint256 k; k < 2; k++) {
            x.ticks[2 * k] = M.lo(s1, k);
            x.ticks[2 * k + 1] = M.hi(s1, k);
            x.liquidity[k] = uint128(s5 >> (128 * k));
        }
    }

    /// @notice A watched owner's current or last race; `valueOpen` is for display, no result reads it.
    function race(PoolId id, uint256 i) external view returns (Race memory x) {
        uint256 rb = L.race(_b(id), i);
        uint256 r0 = _l(rb);
        uint256 rh = _l(rb + L.R_HOT);
        uint256 ro = _l(rb + L.R_OPEN);
        x.start = uint40(r0);
        x.end = uint40(r0 >> L.R_END);
        x.markStart = uint40(r0 >> L.R_MARK_START);
        x.flags = uint24(r0 >> L.R_FLAGS);
        x.nTwin = uint8(r0 >> L.R_TWIN_COUNT);
        for (uint256 k; k < 2; k++) {
            x.twinTicks[2 * k] = M.lo(rh, k);
            x.twinTicks[2 * k + 1] = M.hi(rh, k);
            x.twinL[k] = M.dec(rh >> (96 + 80 * k));
        }
        x.valueOpen = uint128(ro);
        x.twinShare = uint24(ro >> L.OPEN_SHARE);
        x.centre = int24(uint24(_l(rb + L.R_LATCH) >> L.R_CENTRE));
    }

    /// @notice Twin trade credit in token wei: fee growth per twin liquidity times the twin liquidity.
    function twinTrade(PoolId id, uint256 i) external view returns (uint256 t0, uint256 t1) {
        uint256 rb = L.race(_b(id), i);
        uint256 r0 = _l(rb);
        uint256 rh = _l(rb + L.R_HOT);
        uint256 nT = uint8(r0 >> L.R_TWIN_COUNT);
        for (uint256 k; k < nT && k < 2; k++) {
            uint256 lk = M.dec(rh >> (96 + 80 * k));
            unchecked {
                t0 += FullMath.mulDiv(_l(rb + L.R_TG + k) - 1, lk, L.Q128);
                t1 += FullMath.mulDiv(_l(rb + L.R_TG + 2 + k) - 1, lk, L.Q128);
            }
        }
    }

    /// @notice Twin conservative credit in token wei per opening unit, including what left-out steps count as losses.
    function twinCons(PoolId id, uint256 i) external view returns (uint256 c0, uint256 c1) {
        uint256 rb = L.race(_b(id), i);
        unchecked {
            c0 = uint128(_l(rb + L.R_CR)) - 1;
            c1 = uint128(_l(rb + L.R_CR + 1)) - 1;
        }
    }

    /// @notice Real-arm fees counted per step in the race, per opening unit.
    function realFees(PoolId id, uint256 i) external view returns (uint256 f0, uint256 f1) {
        uint256 rb = L.race(_b(id), i);
        f0 = _l(rb + L.R_CR) >> 128;
        f1 = _l(rb + L.R_CR + 1) >> 128;
    }

    /// @notice Twin trade share of the left-out steps (THIN, SELF and held swaps): each unit takes twenty units of fees off
    ///         the race's gain cap.
    function leftOutCredit(PoolId id, uint256 i) external view returns (uint256 t0, uint256 t1) {
        uint256 rb = L.race(_b(id), i);
        if ((_l(rb) >> L.R_FLAGS) & L.F_LEFT_OUT == 0) return (0, 0);
        uint256 r6 = _l(rb + L.R_LEFT_CREDIT);
        return (uint120(r6), uint120(r6 >> 120));
    }

    /// @notice Real-arm fees earned on left-out steps, clipped steps and approximate tails; the close subtracts them.
    function excludedFees(PoolId id, uint256 i) external view returns (uint256 f0, uint256 f1) {
        uint256 rb = L.race(_b(id), i);
        if ((_l(rb) >> L.R_FLAGS) & L.F_LEFT_OUT == 0) return (0, 0);
        uint256 r1 = _l(rb + L.R_EXCLUDED);
        return (uint120(r1), uint120(r1 >> 120));
    }

    /// @notice Latched tick cumulatives (mod 2^56): the mark window's start, the race's end, the 4-hour window's start
    ///         and the short window's start (`F_LH`, the window ending at H that `F_MARK` checks); the tick at the
    ///         horizon and the real liquidity the race scores.
    function latches(PoolId id, uint256 i)
        external
        view
        returns (
            uint256 cumMarkStart,
            uint256 cumEnd,
            uint256 cumLongStart,
            int24 tickAtH,
            uint256 realLiquidity,
            uint256 cumShortStart
        )
    {
        uint256 rb = L.race(_b(id), i);
        uint256 r4 = _l(rb + L.R_LATCH);
        uint256 ro = _l(rb + L.R_OPEN);
        realLiquidity = _l(L.seat(_b(id), i) + L.S_LIVE);
        return (
            uint56(r4),
            uint56(r4 >> L.LATCH_END),
            uint56(ro >> L.OPEN_LONG_CUM),
            int24(uint24(ro >> L.OPEN_TICK_H)),
            realLiquidity,
            uint56(r4 >> L.LATCH_H)
        );
    }

    /// @notice Number of scorecard entries of an owner.
    function cards(address owner) external view returns (uint256) {
        return uint64(_l(L.card(owner)));
    }

    /// @notice One scorecard entry; `trade` and `cons` are fractions of the larger arm (1e18).
    function card(address owner, uint256 n) external view returns (Card memory x) {
        uint256 at = L.card(owner) + 1 + 3 * n;
        uint256 a = _l(at);
        uint256 b = _l(at + 1);
        uint256 c = _l(at + 2);
        x.start = uint40(a);
        x.end = uint40(a >> L.CARD_END);
        x.horizon = uint32(a >> L.CARD_HORIZON);
        x.verdict = uint8(a >> L.CARD_VERDICT);
        x.flags = uint24(a >> L.CARD_FLAGS);
        x.twinShare = uint24(a >> L.CARD_SHARE);
        x.markTick = int24(uint24(a >> L.CARD_MARK_TICK));
        x.tickAtH = int24(uint24(a >> L.CARD_TICK_H));
        x.seat = uint8(a >> L.CARD_SEAT);
        x.lapseDelay = uint32(a >> L.CARD_GAP) & 0x7fffff;
        x.trade = int128(uint128(b));
        x.cons = int128(uint128(b >> 128));
        x.realValue = c;
    }

    /// @notice Cumulative series and its never-reset mark for an owner, in fractions of a holding (1e18).
    function series(address who) external view returns (int256 cum, int256 mark) {
        uint256 v = _l(L.series(who));
        return (int120(uint120(v)), int120(uint120(v >> 120)));
    }
}
