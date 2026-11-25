// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IExtsload} from "@uniswap/v4-core/src/interfaces/IExtsload.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Layout} from "../core/libraries/Layout.sol";
import {RangeMath} from "../core/libraries/RangeMath.sol";

contract RefereeLens {
    uint256 internal constant MAX_SWAP_OVERHEAD = 1_000_000;
    uint256 internal constant TAIL_TICK_OVERHEAD = 60_000;

    /// @notice The hook whose packed storage the lens decodes.
    IExtsload public immutable hook;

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

    constructor(address hook_) {
        hook = IExtsload(hook_);
    }

    function _word(uint256 slot) internal view returns (uint256) {
        return uint256(hook.extsload(bytes32(slot)));
    }

    function _pool(PoolId id) internal pure returns (uint256) {
        return Layout.poolSlot(PoolId.unwrap(id));
    }

    /// @notice Published bound on the hook's extra gas over a hookless swap in any configuration, with the swap its
    ///         own transaction so every slot it reads starts cold, plus `tailTickOverhead` for each initialized tick
    ///         the swap crosses.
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
        return PoolId.wrap(bytes32(_word(Layout.indexSlot(owner))));
    }

    /// @notice Horizon, mark window and the vault of a pool.
    function config(PoolId id) external view returns (uint256 horizon, uint256 markWindow, address vault) {
        uint256 c = _word(_pool(id) + Layout.CONFIG_WORD);
        return
            (uint32(c), uint32(c >> Layout.CONFIG_MARK_WINDOW_SHIFT), address(uint160(c >> Layout.CONFIG_VAULT_SHIFT)));
    }

    /// @notice The pool's price-observation header.
    function header(PoolId id) external view returns (Header memory x) {
        uint256 word = _word(_pool(id));
        x.obsTime = uint40(word);
        x.tickCum = int56(uint56(word >> Layout.HEADER_CUMULATIVE_SHIFT));
        x.obsTick = int24(uint24(word >> Layout.HEADER_BLOCK_OPEN_TICK_SHIFT));
        x.nextEvent = uint40(word >> Layout.HEADER_NEXT_EVENT_SHIFT);
        x.racing = uint8(word >> Layout.HEADER_RACING_SHIFT);
        x.ringIdx = uint8(word >> Layout.HEADER_RING_INDEX_SHIFT);
        x.open = uint8(word >> Layout.HEADER_OPEN_RACES_SHIFT);
        x.observedBlock = uint32(word >> Layout.HEADER_BLOCK_SHIFT);
        x.lapseArmed = (word >> Layout.HEADER_LAPSE_ARMED_SHIFT) & 1 != 0;
        x.lapseBlock = uint32(word >> Layout.HEADER_LAPSE_BLOCK_SHIFT);
    }

    /// @notice The two tick-cumulative checkpoints a commit is measured against: (mod 2^56) older and newer, with their times.
    function anchor(PoolId id)
        external
        view
        returns (uint256 olderCum, uint256 olderTime, uint256 newerCum, uint256 newerTime)
    {
        uint256 word = _word(_pool(id) + Layout.CHECKPOINT_WORD);
        return (
            uint56(word >> Layout.CHECKPOINT_OLDER_SHIFT),
            uint40(word >> (Layout.CHECKPOINT_OLDER_SHIFT + Layout.CHECKPOINT_TIME_SHIFT)),
            uint56(word),
            uint40(word >> Layout.CHECKPOINT_TIME_SHIFT)
        );
    }

    /// @notice One ring entry: block, block-open sqrt price, its time and its opening tick.
    function ringAt(PoolId id, uint256 idx)
        external
        view
        returns (uint256 blockNumber, uint160 sqrtPriceX96, uint256 time, int24 tick)
    {
        uint256 word = _word(_pool(id) + Layout.RING_WORD + (idx & (Layout.RING_SIZE - 1)));
        return (
            uint40(word),
            uint160(word >> Layout.RING_SQRT_PRICE_SHIFT),
            uint32(word >> Layout.RING_TIME_SHIFT),
            int24(uint24(word >> Layout.RING_TICK_SHIFT))
        );
    }

    /// @notice A watched owner's position, snapshot and seasoning state.
    function seat(PoolId id, uint256 index) external view returns (Seat memory x) {
        uint256 seatBlock = Layout.seatSlot(_pool(id), index);
        uint256 seatWord = _word(seatBlock);
        uint256 positionsWord = _word(seatBlock + Layout.SEAT_POSITIONS_WORD);
        uint256 season = _word(seatBlock + Layout.SEAT_SEASON_WORD);
        uint256 liquidity = _word(seatBlock + Layout.SEAT_LIQUIDITY_WORD);
        x.owner = address(uint160(seatWord));
        x.nPos = uint8(seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT);
        x.kept = uint24(seatWord >> Layout.SEAT_KEPT_PIPS_SHIFT);
        x.enrolBlock = uint40(seatWord >> Layout.SEAT_ENROL_BLOCK_SHIFT);
        x.heldSince = uint40(season >> Layout.SEASON_HELD_SINCE_SHIFT);
        x.lastTouchBlock = uint40(season >> Layout.SEASON_LAST_SYNC_SHIFT);
        x.viaPositionManager = (seatWord >> Layout.SEAT_VIA_POSITION_MANAGER_SHIFT) & 1 != 0;
        for (uint256 k; k < 2; k++) {
            x.ticks[2 * k] = RangeMath.lowerTick(positionsWord, k);
            x.ticks[2 * k + 1] = RangeMath.upperTick(positionsWord, k);
            x.liquidity[k] = uint128(liquidity >> (128 * k));
        }
    }

    /// @notice A watched owner's current or last race; `valueOpen` is for display, no result reads it.
    function race(PoolId id, uint256 index) external view returns (Race memory x) {
        uint256 raceBlock = Layout.raceSlot(_pool(id), index);
        uint256 raceWord = _word(raceBlock);
        uint256 twinWord = _word(raceBlock + Layout.RACE_TWIN_WORD);
        uint256 openWord = _word(raceBlock + Layout.RACE_OPEN_WORD);
        x.start = uint40(raceWord);
        x.end = uint40(raceWord >> Layout.RACE_END_SHIFT);
        x.markStart = uint40(raceWord >> Layout.RACE_MARK_START_SHIFT);
        x.flags = uint24(raceWord >> Layout.RACE_FLAGS_SHIFT);
        x.nTwin = uint8(raceWord >> Layout.RACE_TWIN_COUNT_SHIFT);
        for (uint256 k; k < 2; k++) {
            x.twinTicks[2 * k] = RangeMath.lowerTick(twinWord, k);
            x.twinTicks[2 * k + 1] = RangeMath.upperTick(twinWord, k);
            x.twinL[k] = RangeMath.unpackLiquidity(twinWord >> (96 + 80 * k));
        }
        x.valueOpen = uint128(openWord);
        x.twinShare = uint24(openWord >> Layout.OPEN_TWIN_SHARE_SHIFT);
        x.centre = int24(uint24(_word(raceBlock + Layout.RACE_LATCH_WORD) >> Layout.LATCH_CENTRE_SHIFT));
    }

    /// @notice Twin trade credit in token wei: fee growth per twin liquidity times the twin liquidity.
    function twinTrade(PoolId id, uint256 index) external view returns (uint256 t0, uint256 t1) {
        uint256 raceBlock = Layout.raceSlot(_pool(id), index);
        uint256 raceWord = _word(raceBlock);
        uint256 twinWord = _word(raceBlock + Layout.RACE_TWIN_WORD);
        uint256 twinCount = uint8(raceWord >> Layout.RACE_TWIN_COUNT_SHIFT);
        for (uint256 k; k < twinCount && k < 2; k++) {
            uint256 twinLiquidity = RangeMath.unpackLiquidity(twinWord >> (96 + 80 * k));
            unchecked {
                t0 +=
                    FullMath.mulDiv(_word(raceBlock + Layout.RACE_TWIN_GROWTH_WORD + k) - 1, twinLiquidity, Layout.Q128);
                t1 += FullMath.mulDiv(
                    _word(raceBlock + Layout.RACE_TWIN_GROWTH_WORD + 2 + k) - 1, twinLiquidity, Layout.Q128
                );
            }
        }
    }

    /// @notice Twin conservative credit in token wei per opening unit, including what left-out steps count as losses.
    function twinCons(PoolId id, uint256 index) external view returns (uint256 c0, uint256 c1) {
        uint256 raceBlock = Layout.raceSlot(_pool(id), index);
        unchecked {
            c0 = uint128(_word(raceBlock + Layout.RACE_CREDIT_WORD)) - 1;
            c1 = uint128(_word(raceBlock + Layout.RACE_CREDIT_WORD + 1)) - 1;
        }
    }

    /// @notice Real-arm fees counted per step in the race, per opening unit.
    function realFees(PoolId id, uint256 index) external view returns (uint256 f0, uint256 f1) {
        uint256 raceBlock = Layout.raceSlot(_pool(id), index);
        f0 = _word(raceBlock + Layout.RACE_CREDIT_WORD) >> 128;
        f1 = _word(raceBlock + Layout.RACE_CREDIT_WORD + 1) >> 128;
    }

    /// @notice Twin trade share of the left-out steps (THIN, SELF and held swaps): each unit takes twenty units of fees off
    ///         the race's gain cap.
    function leftOutCredit(PoolId id, uint256 index) external view returns (uint256 t0, uint256 t1) {
        uint256 raceBlock = Layout.raceSlot(_pool(id), index);
        if ((_word(raceBlock) >> Layout.RACE_FLAGS_SHIFT) & Layout.F_LEFT_OUT == 0) return (0, 0);
        uint256 word = _word(raceBlock + Layout.RACE_LEFT_OUT_WORD);
        return (uint120(word), uint120(word >> 120));
    }

    /// @notice Real-arm fees earned on left-out steps, clipped steps and approximate tails; the close subtracts them.
    function excludedFees(PoolId id, uint256 index) external view returns (uint256 f0, uint256 f1) {
        uint256 raceBlock = Layout.raceSlot(_pool(id), index);
        if ((_word(raceBlock) >> Layout.RACE_FLAGS_SHIFT) & Layout.F_LEFT_OUT == 0) return (0, 0);
        uint256 word = _word(raceBlock + Layout.RACE_EXCLUDED_WORD);
        return (uint120(word), uint120(word >> 120));
    }

    /// @notice Latched tick cumulatives (mod 2^56): the mark window's start, the race's end, the 4-hour window's start
    ///         and the short window's start (`F_SHORT_START_LATCHED`, the window ending at H that `F_MARK` checks); the tick at the
    ///         horizon and the real liquidity the race scores.
    function latches(PoolId id, uint256 index)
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
        uint256 raceBlock = Layout.raceSlot(_pool(id), index);
        uint256 latch = _word(raceBlock + Layout.RACE_LATCH_WORD);
        uint256 openWord = _word(raceBlock + Layout.RACE_OPEN_WORD);
        realLiquidity = _word(Layout.seatSlot(_pool(id), index) + Layout.SEAT_LIQUIDITY_WORD);
        return (
            uint56(latch),
            uint56(latch >> Layout.LATCH_END_SHIFT),
            uint56(openWord >> Layout.OPEN_LONG_CUMULATIVE_SHIFT),
            int24(uint24(openWord >> Layout.OPEN_TICK_AT_END_SHIFT)),
            realLiquidity,
            uint56(latch >> Layout.LATCH_SHORT_SHIFT)
        );
    }

    /// @notice Number of scorecard entries of an owner.
    function cards(address owner) external view returns (uint256) {
        return uint64(_word(Layout.cardSlot(owner)));
    }

    /// @notice One scorecard entry; `trade` and `cons` are fractions of the larger arm (1e18).
    function card(address owner, uint256 n) external view returns (Card memory x) {
        uint256 entry = Layout.cardSlot(owner) + 1 + 3 * n;
        uint256 first = _word(entry);
        uint256 second = _word(entry + 1);
        uint256 third = _word(entry + 2);
        x.start = uint40(first);
        x.end = uint40(first >> Layout.CARD_END_SHIFT);
        x.horizon = uint32(first >> Layout.CARD_HORIZON_SHIFT);
        x.verdict = uint8(first >> Layout.CARD_VERDICT_SHIFT);
        x.flags = uint24(first >> Layout.CARD_FLAGS_SHIFT);
        x.twinShare = uint24(first >> Layout.CARD_TWIN_SHARE_SHIFT);
        x.markTick = int24(uint24(first >> Layout.CARD_MARK_TICK_SHIFT));
        x.tickAtH = int24(uint24(first >> Layout.CARD_TICK_AT_END_SHIFT));
        x.seat = uint8(first >> Layout.CARD_SEAT_SHIFT);
        x.lapseDelay = uint32(first >> Layout.CARD_LAPSE_DELAY_SHIFT) & 0x7fffff;
        x.trade = int128(uint128(second));
        x.cons = int128(uint128(second >> 128));
        x.realValue = third;
    }

    /// @notice Cumulative series and its never-reset mark for an owner, in fractions of a holding (1e18).
    function series(address owner) external view returns (int256 cum, int256 mark) {
        uint256 word = _word(Layout.seriesSlot(owner));
        return (int120(uint120(word)), int120(uint120(word >> 120)));
    }
}
