// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickBitmap} from "@uniswap/v4-core/src/libraries/TickBitmap.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IRefereeSource} from "../interfaces/IRefereeSource.sol";
import {IRefereeAdapter} from "../interfaces/IRefereeAdapter.sol";
import {RangeMath} from "./libraries/RangeMath.sol";
import {IRefereeHook} from "../interfaces/IRefereeHook.sol";
import {Layout} from "./libraries/Layout.sol";
import {Snapshot} from "./types/RefereeTypes.sol";

contract RefereeReader {
    using StateLibrary for IPoolManager;

    error Refused();
    error NoPool();
    error AlreadySeated();
    error SeatsFull();

    /// @notice The PoolManager whose positions the reader reads.
    IPoolManager public immutable poolManager;

    constructor(IPoolManager pm) {
        poolManager = pm;
    }

    /// @notice The owner's positions, liquidity, uncollected fees, idle and kept share, read through `source`, whose
    ///         positions must be held in the PoolManager by `pmOwner`.
    function snapshot(PoolId id, address source, address owner, address pmOwner)
        external
        view
        returns (Snapshot memory sn)
    {
        return _snapshot(id, source, owner, pmOwner);
    }

    /// @notice A holding's liquidity in range at the block's opening tick (the current tick when no swap has opened the
    ///         block), in pips of the active liquidity there, rebuilt across at most eight initialized ticks.
    function sizeAt(
        PoolId id,
        uint256 header,
        uint256 ring,
        int24 spacing,
        uint256 ticks,
        uint256 liquidity,
        uint256 count
    ) external view returns (uint256) {
        (int24 openTick, uint256 active) = _openTickAndActive(id, header, ring, spacing);
        return active == 0 ? 0 : RangeMath.liquidityInRange(ticks, liquidity, count, openTick) * 1e6 / active;
    }

    /// @notice The writes that watch `owner` through `source` in slot 1 or 2 of the referee's
    ///         pool, displacing the smallest race-free outside owner if `owner` holds over twice its share, both
    ///         measured at the block's opening tick (active liquidity there rebuilt across at most eight initialized
    ///         ticks); reverts on any refusal. With `viaPositionManager` the owner's positions are held by `positionManager`.
    function planEnrol(
        address hook,
        PoolId id,
        address source,
        address owner,
        address positionManager,
        bool viaPositionManager
    ) external view returns (uint256 seat, address displaced, uint256[] memory writes) {
        EnrolPlan memory plan =
            EnrolPlan(Layout.poolSlot(PoolId.unwrap(id)), id, 0, address(0), owner, positionManager, viaPositionManager);
        EnrolState memory state = _readSeats(hook, plan.pool, owner);
        if (state.header == 0) revert NoPool();
        if (state.seatIndex != 0) revert AlreadySeated();
        if (!IRefereeAdapter(source).accepts(owner)) revert Refused();
        Snapshot memory sn = _snapshot(id, source, owner, viaPositionManager ? positionManager : owner);
        if (sn.count == 0 || uint128(sn.liquidity) == 0 || (sn.count > 1 && sn.liquidity >> 128 == 0)) revert Refused();
        _chooseSeat(plan, state, _shareAtOpen(id, state, sn));
        return (plan.seat, plan.displaced, _enrolWrites(plan, sn, state));
    }

    function _shareAtOpen(PoolId id, EnrolState memory state, Snapshot memory sn)
        private
        view
        returns (uint256 share)
    {
        (state.openTick, state.active) =
            _openTickAndActive(id, state.header, state.ring, int24(uint24(state.config >> Layout.CONFIG_SPACING_SHIFT)));
        share = state.active == 0
            ? 0
            : RangeMath.liquidityInRange(sn.ticks, sn.liquidity, sn.count, state.openTick) * 1e6 / state.active;
        if (share < Layout.MIN_SHARE_PIPS) revert Refused();
    }

    function _openTickAndActive(PoolId id, uint256 header, uint256 ring, int24 spacing)
        private
        view
        returns (int24 openTick, uint256 active)
    {
        (, int24 tick,,) = poolManager.getSlot0(id);
        active = poolManager.getLiquidity(id);
        openTick = uint40(ring) == block.number ? int24(uint24(header >> Layout.HEADER_BLOCK_OPEN_TICK_SHIFT)) : tick;
        if (openTick != tick) active = _activeLiquidityAt(id, tick, openTick, active, spacing);
    }

    struct TickWalk {
        int256 first;
        int256 last;
        int256 liquidity;
        uint256 seen;
    }

    function _activeLiquidityAt(PoolId id, int24 from, int24 to, uint256 liquidity, int24 spacing)
        private
        view
        returns (uint256)
    {
        bool up = to > from;
        TickWalk memory walk = TickWalk(
            int256(TickBitmap.compress(up ? from : to, spacing)) + 1,
            TickBitmap.compress(up ? to : from, spacing),
            int256(liquidity),
            0
        );
        if ((walk.last >> 8) - (walk.first >> 8) >= 4) revert Refused();
        for (int256 wordPos = walk.first >> 8; wordPos <= walk.last >> 8; wordPos++) {
            _scanBitmapWord(id, wordPos, walk, spacing, up);
        }
        return walk.liquidity < 0 ? 0 : uint256(walk.liquidity);
    }

    function _scanBitmapWord(PoolId id, int256 wordPos, TickWalk memory walk, int24 spacing, bool up) private view {
        uint256 word = poolManager.getTickBitmap(id, int16(wordPos));
        for (uint256 bit; bit < 256 && word != 0; bit++) {
            int256 compressed = wordPos * 256 + int256(bit);
            if ((word >> bit) & 1 == 0 || compressed < walk.first || compressed > walk.last) continue;
            if (++walk.seen > 8) revert Refused();
            (, int128 net) = poolManager.getTickLiquidity(id, int24(compressed * spacing));
            walk.liquidity += up ? int256(net) : -int256(net);
        }
    }

    /// @notice Liquidity of an owner's positions as its source reports them, else of its watched positions.
    function watched(PoolId id, address source, address owner, address pmOwner, uint256 seatWord, uint256 positionsWord)
        external
        view
        returns (uint256 liquidity)
    {
        try this.snapshot(id, source, owner, pmOwner) returns (Snapshot memory sn) {
            return sn.liquidity;
        } catch {}
        return _watchedLiquidity(id, pmOwner, seatWord, positionsWord);
    }

    function _watchedLiquidity(PoolId id, address pmOwner, uint256 seatWord, uint256 positionsWord)
        private
        view
        returns (uint256 liquidity)
    {
        for (uint256 k; k < uint8(seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT); k++) {
            (uint128 positionLiquidity,,) = poolManager.getPositionInfo(
                id,
                pmOwner,
                RangeMath.lowerTick(positionsWord, k),
                RangeMath.upperTick(positionsWord, k),
                bytes32(uint256(uint48(positionsWord >> (96 + 48 * k))))
            );
            liquidity |= uint256(positionLiquidity) << (128 * k);
        }
    }

    function _readSeats(address hook, uint256 pool, address owner) private view returns (EnrolState memory state) {
        bytes32[] memory slots = new bytes32[](9);
        slots[0] = bytes32(pool);
        slots[1] = bytes32(Layout.indexSlot(owner));
        slots[2] = bytes32(Layout.seriesSlot(owner));
        slots[3] = bytes32(Layout.cardSlot(owner));
        slots[4] = bytes32(Layout.seatSlot(pool, 1));
        slots[5] = bytes32(Layout.seatSlot(pool, 1) + Layout.SEAT_POSITIONS_WORD);
        slots[6] = bytes32(Layout.seatSlot(pool, 2));
        slots[7] = bytes32(Layout.seatSlot(pool, 2) + Layout.SEAT_POSITIONS_WORD);
        slots[8] = bytes32(Layout.raceSlot(pool, 1));
        bytes32[] memory words = IRefereeHook(hook).extsload(slots);
        slots = new bytes32[](3);
        slots[0] = bytes32(pool + Layout.RING_WORD + uint8(uint256(words[0]) >> Layout.HEADER_RING_INDEX_SHIFT));
        slots[1] = bytes32(Layout.raceSlot(pool, 2));
        slots[2] = bytes32(pool + Layout.CONFIG_WORD);
        bytes32[] memory more = IRefereeHook(hook).extsload(slots);
        (state.header, state.seatIndex, state.series, state.card) =
            (uint256(words[0]), uint256(words[1]), uint256(words[2]), uint256(words[3]));
        state.seats = [uint256(words[4]), uint256(words[6])];
        state.snaps = [uint256(words[5]), uint256(words[7])];
        state.races = [uint256(words[8]), uint256(more[1])];
        (state.ring, state.config) = (uint256(more[0]), uint256(more[2]));
    }

    function _chooseSeat(EnrolPlan memory plan, EnrolState memory state, uint256 share) private view {
        uint256 smallest = type(uint256).max;
        for (uint256 i = 1; i < Layout.SEATS; i++) {
            uint256 seatWord = state.seats[i - 1];
            if (seatWord == 0) {
                plan.seat = i;
                return;
            }
            if ((state.races[i - 1] >> Layout.RACE_FLAGS_SHIFT) & Layout.F_OPEN != 0) continue;
            uint256 heldShare = _heldInRange(plan, seatWord, state.snaps[i - 1], state.openTick) * 1e6 / state.active;
            if (heldShare < smallest) (plan.seat, smallest) = (i, heldShare);
        }
        if (plan.seat == 0 || share <= 2 * smallest) revert SeatsFull();
        plan.displaced = address(uint160(state.seats[plan.seat - 1]));
    }

    function _heldInRange(EnrolPlan memory plan, uint256 seatWord, uint256 positionsWord, int24 tick)
        private
        view
        returns (uint256)
    {
        address pmOwner = (seatWord >> Layout.SEAT_VIA_POSITION_MANAGER_SHIFT) & 1 != 0
            ? plan.positionManager
            : address(uint160(seatWord));
        return RangeMath.liquidityInRange(
            positionsWord,
            _watchedLiquidity(plan.id, pmOwner, seatWord, positionsWord),
            uint8(seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT),
            tick
        );
    }

    struct EnrolState {
        uint256 header;
        uint256 ring;
        uint256 seatIndex;
        uint256 series;
        uint256 card;
        uint256[2] seats;
        uint256[2] snaps;
        uint256[2] races;
        uint256 config;
        int24 openTick;
        uint256 active;
    }

    struct EnrolPlan {
        uint256 pool;
        PoolId id;
        uint256 seat;
        address displaced;
        address owner;
        address positionManager;
        bool viaPositionManager;
    }

    function _enrolWrites(EnrolPlan memory plan, Snapshot memory sn, EnrolState memory state)
        private
        view
        returns (uint256[] memory writes)
    {
        uint256 count =
            6 + (plan.displaced != address(0) ? 1 : 0) + (state.series == 0 ? 1 : 0) + (state.card == 0 ? 1 : 0);
        writes = new uint256[](2 * count);
        uint256 at;
        uint256 seatBlock = Layout.seatSlot(plan.pool, plan.seat);
        if (plan.displaced != address(0)) at = _pushWrite(writes, at, Layout.indexSlot(plan.displaced), 0);
        at = _pushWrite(writes, at, Layout.indexSlot(plan.owner), uint256(PoolId.unwrap(plan.id)));
        uint256 seatWord = uint256(uint160(plan.owner))
            | ((plan.viaPositionManager ? uint256(1) : 0) << Layout.SEAT_VIA_POSITION_MANAGER_SHIFT)
            | (sn.count << Layout.SEAT_POSITION_COUNT_SHIFT) | (sn.keptPips << Layout.SEAT_KEPT_PIPS_SHIFT)
            | (uint256(uint40(block.number)) << Layout.SEAT_ENROL_BLOCK_SHIFT);
        at = _pushWrite(writes, at, seatBlock, seatWord);
        at = _pushWrite(
            writes,
            at,
            seatBlock + Layout.SEAT_SEASON_WORD,
            Layout.KEEP_WARM | (Layout.MASK40 << Layout.SEASON_HELD_SINCE_SHIFT)
                | (uint256(uint40(block.number)) << Layout.SEASON_LAST_SYNC_SHIFT)
        );
        at = _pushWrite(
            writes, at, seatBlock + Layout.SEAT_POSITIONS_WORD, Layout.positionsWord(sn.ticks, sn.salts, sn.liquidity)
        );
        at = _pushWrite(
            writes,
            at,
            seatBlock + Layout.SEAT_IDLE_WORD,
            RangeMath.packIdle(sn.idle0 + sn.fees0 * sn.keptPips / 1e6, sn.idle1 + sn.fees1 * sn.keptPips / 1e6)
        );
        at = _pushWrite(writes, at, seatBlock + Layout.SEAT_LIQUIDITY_WORD, sn.liquidity);
        if (state.series == 0) at = _pushWrite(writes, at, Layout.seriesSlot(plan.owner), Layout.KEEP_WARM);
        if (state.card == 0) _pushWrite(writes, at, Layout.cardSlot(plan.owner), Layout.KEEP_WARM);
    }

    function _pushWrite(uint256[] memory writes, uint256 at, uint256 slot, uint256 value)
        private
        pure
        returns (uint256)
    {
        writes[at] = slot;
        writes[at + 1] = value;
        return at + 2;
    }

    function _snapshot(PoolId id, address source, address owner, address pmOwner)
        private
        view
        returns (Snapshot memory sn)
    {
        IRefereeSource adapter = IRefereeSource(source);
        (address heldBy, IRefereeSource.PositionRef[] memory refs) = adapter.positions(owner);
        uint256 count = refs.length;
        if (heldBy != pmOwner || count > 2) revert Refused();
        if (
            count == 2 && refs[0].tickLower == refs[1].tickLower && refs[0].tickUpper == refs[1].tickUpper
                && refs[0].salt == refs[1].salt
        ) revert Refused();
        (sn.idle0, sn.idle1) = adapter.idle(owner);
        if (sn.idle0 > type(uint128).max || sn.idle1 > type(uint128).max) revert Refused();
        sn.keptPips = adapter.keptPips(owner);
        if (sn.keptPips > 1e6) revert Refused();
        sn.count = count;
        for (uint256 k; k < count; k++) {
            _addPosition(id, pmOwner, refs[k], k, sn);
        }
        if (sn.fees0 > type(uint128).max || sn.fees1 > type(uint128).max) revert Refused();
    }

    function _addPosition(
        PoolId id,
        address pmOwner,
        IRefereeSource.PositionRef memory ref,
        uint256 k,
        Snapshot memory sn
    ) private view {
        if (uint256(ref.salt) > type(uint48).max || ref.tickLower >= ref.tickUpper) revert Refused();
        sn.ticks |= (uint256(uint24(ref.tickLower)) | (uint256(uint24(ref.tickUpper)) << 24)) << (48 * k);
        sn.salts |= uint256(ref.salt) << (48 * k);
        (uint128 liquidity, uint256 feeGrowth0Last, uint256 feeGrowth1Last) =
            poolManager.getPositionInfo(id, pmOwner, ref.tickLower, ref.tickUpper, ref.salt);
        sn.liquidity |= uint256(liquidity) << (128 * k);
        if (liquidity == 0) return;
        (uint256 feeGrowth0Inside, uint256 feeGrowth1Inside) =
            poolManager.getFeeGrowthInside(id, ref.tickLower, ref.tickUpper);
        unchecked {
            sn.fees0 += FullMath.mulDiv(feeGrowth0Inside - feeGrowth0Last, liquidity, Layout.Q128);
            sn.fees1 += FullMath.mulDiv(feeGrowth1Inside - feeGrowth1Last, liquidity, Layout.Q128);
        }
    }
}
