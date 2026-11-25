// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Layout} from "./Layout.sol";
import {RangeMath} from "./RangeMath.sol";
import {ScoreLib} from "./ScoreLib.sol";
import {RefereeReader} from "../RefereeReader.sol";
import {IRefereeAdapter} from "../../interfaces/IRefereeAdapter.sol";
import {Snapshot, CloseIn, CloseOut} from "../types/RefereeTypes.sol";

library RaceLib {
    using StateLibrary for IPoolManager;

    error NotVault();
    error RaceOpen();
    error Armed();
    error AnchorFar();
    error AnchorYoung();
    error Refused();

    /// @notice Mirrors `RefereeHook.RaceOpened`: the library emits it in the hook's context.
    event RaceOpened(
        PoolId indexed id,
        address indexed owner,
        uint256 seat,
        uint256 flags,
        uint256 end,
        uint256 twinL0,
        uint256 twinL1,
        uint256 valueOpen
    );
    /// @notice Mirrors `RefereeHook.RaceClosed`: the library emits it in the hook's context.
    event RaceClosed(
        PoolId indexed id,
        address indexed owner,
        uint256 seat,
        uint256 verdict,
        uint256 flags,
        int256 trade,
        int256 cons,
        int256 delta
    );

    uint256 internal constant SAME = 0;
    uint256 internal constant MOVE = 1;
    uint256 internal constant FIRST = 2;

    struct Context {
        IPoolManager manager;
        RefereeReader reader;
        address adapter;
        address positionAdapter;
        address positionManager;
    }

    struct Sync {
        Context context;
        uint160 sqrtRef;
        uint256 valueBefore;
        PoolId id;
        uint256 pool;
        uint256 seat;
        uint256 seatBlock;
        uint256 race;
        uint256 header;
        uint256 seatWord;
        uint256 positionsWord;
        uint256 liquidityWord;
        uint256 activeLiquidity;
        uint160 sqrtNow;
        int24 tickNow;
    }

    struct NewRace {
        uint256 config;
        uint256 ticks;
        uint256 unitLiquidity;
        uint256 twinCount;
        uint256 flags;
        uint256 realValue;
        uint256 twinFloat0;
        uint256 twinFloat1;
        uint256 twinLiquidity;
        uint256 end;
        uint256 markStart;
        uint256 start;
        uint160 sqrtPrice;
        uint256 lapseDelay;
        int24 centre;
    }

    /// @notice An owner's syncOwner: closes a race past its horizon, then opens a race on a move. A running race keeps its
    ///         snapshot: an outside owner's move goes BLIND there, and the vault cannot move in one. `sqrtRef` is the vault's move
    ///         price; a syncOwner without it on the vault only closes. An outside owner's race opens only if its adapter accepts
    ///         it and its new holding has 2% of the active liquidity in range at the block's opening tick. After an ABSENT race
    ///         a seat opens none until a mark window past that race's end, and a move meanwhile is only recorded.
    function syncOwner(Context memory context, address owner, uint160 sqrtRef, uint256 valueBefore) external {
        Sync memory sync;
        (sync.context, sync.sqrtRef, sync.valueBefore) = (context, sqrtRef, valueBefore);
        (sync.id, sync.pool, sync.seat, sync.seatWord) = Layout.seatOf(owner);
        if (sqrtRef != 0 && sync.seat != 0) revert NotVault();
        sync.seatBlock = Layout.seatSlot(sync.pool, sync.seat);
        sync.race = Layout.raceSlot(sync.pool, sync.seat);
        uint256 raceWord = Layout.load(sync.race);
        if (
            (raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_OPEN != 0
                && block.timestamp >= uint40(raceWord >> Layout.RACE_END_SHIFT)
        ) {
            _close(context, sync.pool, sync.id, sync.seat, sync.seatWord, raceWord);
            raceWord = Layout.load(sync.race);
        }
        if (sqrtRef == 0 && sync.seat == 0) return;
        bool open = (raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_OPEN != 0;
        if (open && sqrtRef != 0) revert RaceOpen();
        bool viaPositionManager = (sync.seatWord >> Layout.SEAT_VIA_POSITION_MANAGER_SHIFT) & 1 != 0;
        address source = sync.seat == 0 ? owner : viaPositionManager ? context.positionAdapter : context.adapter;
        Snapshot memory sn =
            context.reader.snapshot(sync.id, source, owner, viaPositionManager ? context.positionManager : owner);
        sync.positionsWord = Layout.load(sync.seatBlock + Layout.SEAT_POSITIONS_WORD);
        sync.liquidityWord = Layout.load(sync.seatBlock + Layout.SEAT_LIQUIDITY_WORD);
        uint256 kind = sqrtRef != 0
            ? (sync.positionsWord == 0 ? FIRST : MOVE)
            : _classify(sync.seatWord, sync.positionsWord, sync.liquidityWord, sn);
        if (open) {
            if (kind == MOVE) Layout.setRaceFlag(sync.race, Layout.F_BLIND);
            return;
        }
        sync.header = Layout.load(sync.pool);
        if (sqrtRef != 0) sync.header &= ~(uint256(1) << Layout.HEADER_LAPSE_ARMED_SHIFT);
        (sync.sqrtNow, sync.tickNow,,) = context.manager.getSlot0(sync.id);
        sync.activeLiquidity = context.manager.getLiquidity(sync.id);
        if (kind == MOVE && !_sitsOut(sync.pool, raceWord)) {
            if (sync.seat != 0) _requireMinShare(sync, source, owner, sn);
            _openRace(sync, sn);
        }
        uint256 newSeatWord = _seatWord(sync.seatWord, sn);
        if (newSeatWord != sync.seatWord) Layout.store(sync.seatBlock, newSeatWord);
        _writeSnapshot(sync.seatBlock, sn, kind);
        Layout.store(sync.pool, sync.header);
    }

    function _requireMinShare(Sync memory sync, address source, address owner, Snapshot memory sn) internal view {
        uint256 ringEntry =
            Layout.load(sync.pool + Layout.RING_WORD + uint8(sync.header >> Layout.HEADER_RING_INDEX_SHIFT));
        int24 spacing = int24(uint24(Layout.load(sync.pool + Layout.CONFIG_WORD) >> Layout.CONFIG_SPACING_SHIFT));
        if (
            !IRefereeAdapter(source).accepts(owner)
                || sync.context.reader.sizeAt(sync.id, sync.header, ringEntry, spacing, sn.ticks, sn.liquidity, sn.count)
                    < Layout.MIN_SHARE_PIPS
        ) {
            revert Refused();
        }
    }

    function _sitsOut(uint256 pool, uint256 raceWord) internal view returns (bool) {
        return (raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_ABSENT != 0
            && block.timestamp
                < uint40(raceWord >> Layout.RACE_END_SHIFT)
                    + uint32(Layout.load(pool + Layout.CONFIG_WORD) >> Layout.CONFIG_MARK_WINDOW_SHIFT);
    }

    function _idleWithKeptFees(Snapshot memory sn) internal pure returns (uint256 extra0, uint256 extra1) {
        extra0 = sn.idle0 + sn.fees0 * sn.keptPips / 1e6;
        extra1 = sn.idle1 + sn.fees1 * sn.keptPips / 1e6;
    }

    function _seatWord(uint256 seatWord, Snapshot memory sn) internal pure returns (uint256) {
        return (
            seatWord & ~(uint256(0xff) << Layout.SEAT_POSITION_COUNT_SHIFT)
                & ~(uint256(0xffffff) << Layout.SEAT_KEPT_PIPS_SHIFT)
        ) | (sn.count << Layout.SEAT_POSITION_COUNT_SHIFT) | (sn.keptPips << Layout.SEAT_KEPT_PIPS_SHIFT);
    }

    function _writeSnapshot(uint256 seatBlock, Snapshot memory sn, uint256 kind) internal {
        (uint256 e0, uint256 e1) = _idleWithKeptFees(sn);
        Layout.store(seatBlock + Layout.SEAT_POSITIONS_WORD, Layout.positionsWord(sn.ticks, sn.salts, sn.liquidity));
        Layout.store(seatBlock + Layout.SEAT_IDLE_WORD, RangeMath.packIdle(e0, e1));
        Layout.store(seatBlock + Layout.SEAT_LIQUIDITY_WORD, sn.liquidity);
        uint256 season = Layout.load(seatBlock + Layout.SEAT_SEASON_WORD);
        if (kind != SAME) {
            season = (season & ~(Layout.MASK40 << Layout.SEASON_HELD_SINCE_SHIFT))
                | ((kind == MOVE ? uint256(uint40(block.timestamp)) : Layout.MASK40) << Layout.SEASON_HELD_SINCE_SHIFT);
        }
        Layout.store(
            seatBlock + Layout.SEAT_SEASON_WORD,
            (season & ~(Layout.MASK40 << Layout.SEASON_LAST_SYNC_SHIFT))
                | (uint256(uint40(block.number)) << Layout.SEASON_LAST_SYNC_SHIFT)
        );
    }

    function _classify(uint256 seatWord, uint256 positionsWord, uint256 liquidityWord, Snapshot memory sn)
        internal
        pure
        returns (uint256)
    {
        uint256 heldCount = uint8(seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT);
        if (heldCount == 0) return sn.count != 0 ? FIRST : SAME;
        if (
            sn.count != heldCount || uint96(positionsWord) != sn.ticks
                || uint96(positionsWord >> Layout.POSITIONS_SALTS_SHIFT) != sn.salts
        ) return MOVE;
        if (sn.liquidity == liquidityWord) return SAME;
        return RangeMath.isProportional(liquidityWord, sn.liquidity, heldCount) ? SAME : MOVE;
    }

    function _openRace(Sync memory sync, Snapshot memory sn) internal {
        NewRace memory race;
        race.config = Layout.load(sync.pool + Layout.CONFIG_WORD);
        race.start = block.timestamp;
        _setTwin(sync, uint32(race.config), race);
        race.sqrtPrice = _movePrice(sync);
        race.centre = TickMath.getTickAtSqrtPrice(race.sqrtPrice);
        if (sync.seat != 0) race.flags |= Layout.F_UNPAID;
        (uint256 extra0, uint256 extra1) = _idleWithKeptFees(sn);
        if (sync.valueBefore == 0) {
            _matchValue(race, sn.ticks, sn.liquidity, sn.count, extra0, extra1);
        } else {
            uint256 value = RangeMath.valueAt(race.sqrtPrice, sn.ticks, sn.liquidity, sn.count, extra0, extra1);
            _matchValue(race, 0, 0, 0, 0, value > sync.valueBefore ? value : sync.valueBefore);
        }
        _writeRace(sync, race, sn.ticks, sn.liquidity, sn.count);
    }

    function _matchValue(
        NewRace memory race,
        uint256 ticks,
        uint256 liquidity,
        uint256 count,
        uint256 extra0,
        uint256 extra1
    ) internal pure {
        race.realValue = RangeMath.valueAt(race.sqrtPrice, ticks, liquidity, count, extra0, extra1);
        uint256 unitValue = RangeMath.valueAt(race.sqrtPrice, race.ticks, race.unitLiquidity, race.twinCount, 0, 0);
        bool capped = unitValue == 0;
        if (!capped) {
            bool capped0;
            bool capped1;
            (race.twinFloat0, capped0) = _scaleLiquidity(uint128(race.unitLiquidity), race.realValue, unitValue);
            (race.twinFloat1, capped1) = _scaleLiquidity(race.unitLiquidity >> 128, race.realValue, unitValue);
            capped = capped0 || capped1;
        }
        if (capped || race.realValue == 0) race.flags |= Layout.F_UNSEASONED;
    }

    function _scaleLiquidity(uint256 liquidity, uint256 value, uint256 unitValue)
        private
        pure
        returns (uint256, bool)
    {
        if (liquidity == 0) return (0, false);
        if (value / unitValue >= type(uint128).max / liquidity) {
            return (RangeMath.packLiquidity(type(uint128).max), true);
        }
        return (RangeMath.packLiquidity(FullMath.mulDiv(liquidity, value, unitValue)), false);
    }

    function _writeRace(Sync memory sync, NewRace memory race, uint256 ticks, uint256 liquidity, uint256 count)
        internal
    {
        uint256 horizon = uint32(race.config);
        race.twinLiquidity =
            RangeMath.unpackLiquidity(race.twinFloat0) | (RangeMath.unpackLiquidity(race.twinFloat1) << 128);
        race.end = race.start + horizon;
        race.markStart = race.end - uint32(race.config >> Layout.CONFIG_MARK_WINDOW_SHIFT);
        race.flags |= Layout.F_OPEN | (horizon > Layout.LONG_WINDOW ? 0 : Layout.F_LONG_START_LATCHED);
        Layout.store(
            sync.race,
            Layout.KEEP_WARM | race.start | (race.end << Layout.RACE_END_SHIFT)
                | (race.markStart << Layout.RACE_MARK_START_SHIFT) | (race.flags << Layout.RACE_FLAGS_SHIFT)
                | (race.twinCount << Layout.RACE_TWIN_COUNT_SHIFT) | (race.ticks << Layout.RACE_TWIN_TICKS_SHIFT)
        );
        Layout.store(
            sync.race + Layout.RACE_TWIN_WORD,
            race.ticks | (race.twinFloat0 << Layout.TWIN_LIQUIDITY0_SHIFT)
                | (race.twinFloat1 << Layout.TWIN_LIQUIDITY1_SHIFT)
        );
        for (uint256 k; k < 4; k++) {
            Layout.store(sync.race + Layout.RACE_TWIN_GROWTH_WORD + k, 1);
        }
        Layout.store(sync.race + Layout.RACE_CREDIT_WORD, 1);
        Layout.store(sync.race + Layout.RACE_CREDIT_WORD + 1, 1);
        Layout.store(
            sync.race + Layout.RACE_LATCH_WORD,
            Layout.KEEP_WARM | (uint256(uint24(race.centre)) << Layout.LATCH_CENTRE_SHIFT)
        );
        Layout.store(
            sync.race + Layout.RACE_OPEN_WORD,
            _openWord(sync, race, RangeMath.liquidityInRange(ticks, liquidity, count, sync.tickNow))
        );
        _markRacing(sync);
        emit RaceOpened(
            sync.id,
            address(uint160(sync.seatWord)),
            sync.seat,
            race.flags,
            race.end,
            uint128(race.twinLiquidity),
            race.twinLiquidity >> 128,
            race.realValue
        );
    }

    function _openWord(Sync memory sync, NewRace memory race, uint256 realInRange)
        internal
        view
        returns (uint256 openWord)
    {
        uint256 twinInRange = RangeMath.liquidityInRange(race.ticks, race.twinLiquidity, race.twinCount, sync.tickNow);
        uint256 activeWithTwin =
            (sync.activeLiquidity > realInRange ? sync.activeLiquidity - realInRange : 0) + twinInRange;
        openWord = Layout.KEEP_WARM | (race.realValue > type(uint128).max ? type(uint128).max : race.realValue)
            | ((activeWithTwin == 0 ? 0 : twinInRange * 1e6 / activeWithTwin) << Layout.OPEN_TWIN_SHARE_SHIFT)
            | ((race.lapseDelay > 0x7fffff ? 0x7fffff : race.lapseDelay) << Layout.OPEN_LAPSE_DELAY_SHIFT);
        if (race.flags & Layout.F_LONG_START_LATCHED == 0) return openWord;
        openWord |= Layout.cumulativeAt(sync.header, sync.tickNow, block.timestamp) << Layout.OPEN_LONG_CUMULATIVE_SHIFT;
    }

    function _markRacing(Sync memory sync) internal view {
        uint256 header = sync.header | (uint256(1) << (Layout.HEADER_RACING_SHIFT + sync.seat))
            | (uint256(1) << (Layout.HEADER_OPEN_RACES_SHIFT + sync.seat));
        uint256 nextEvent = Layout.nextRaceEvent(Layout.load(sync.race));
        if (nextEvent < uint40(header >> Layout.HEADER_NEXT_EVENT_SHIFT)) {
            header = (header & ~(Layout.MASK40 << Layout.HEADER_NEXT_EVENT_SHIFT))
                | (nextEvent << Layout.HEADER_NEXT_EVENT_SHIFT);
        }
        sync.header = header;
    }

    function _setTwin(Sync memory sync, uint256 horizon, NewRace memory race) internal view {
        uint256 heldCount = uint8(sync.seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT);
        (race.ticks, race.unitLiquidity, race.twinCount) = (uint96(sync.positionsWord), sync.liquidityWord, heldCount);
        if (
            heldCount == 0
                || block.timestamp
                    < uint256(uint40(Layout.load(sync.seatBlock + Layout.SEAT_SEASON_WORD) >> Layout.SEASON_HELD_SINCE_SHIFT))
                        + horizon
        ) {
            race.flags = Layout.F_UNSEASONED;
        }
    }

    /// @notice The vault's commit: arms the lapse race of the committed offsets from `lapseBlock` on.
    function arm(
        Context memory context,
        address owner,
        int24 lowerOffset,
        int24 upperOffset,
        bool full,
        uint256 lapseBlock
    ) external {
        (PoolId id, uint256 pool, uint256 i,) = Layout.seatOf(owner);
        if (i != 0) revert NotVault();
        uint256 header = Layout.load(pool);
        if ((header >> Layout.HEADER_LAPSE_ARMED_SHIFT) & 1 != 0) revert Armed();
        if ((Layout.load(Layout.raceSlot(pool, 0)) >> Layout.RACE_FLAGS_SHIFT) & Layout.F_OPEN != 0) revert RaceOpen();
        uint256 ringEntry = Layout.load(pool + Layout.RING_WORD + uint8(header >> Layout.HEADER_RING_INDEX_SHIFT));
        int24 commitTick;
        if (uint40(ringEntry) == block.number) commitTick = int24(uint24(ringEntry >> Layout.RING_TICK_SHIFT));
        else (, commitTick,,) = context.manager.getSlot0(id);
        _requireNearMean(pool, header, commitTick);
        Layout.store(
            Layout.seatSlot(pool, 0) + Layout.SEAT_COMMIT_WORD,
            Layout.KEEP_WARM | uint256(uint24(lowerOffset))
                | (uint256(uint24(upperOffset)) << Layout.COMMIT_UPPER_SHIFT)
                | ((full ? uint256(1) : 0) << Layout.COMMIT_FULL_SHIFT)
                | (uint256(uint24(commitTick)) << Layout.COMMIT_TICK_SHIFT)
        );
        Layout.store(
            pool,
            (header & ~(Layout.MASK32 << Layout.HEADER_LAPSE_BLOCK_SHIFT))
                | (uint256(1) << Layout.HEADER_LAPSE_ARMED_SHIFT)
                | (uint256(uint32(lapseBlock)) << Layout.HEADER_LAPSE_BLOCK_SHIFT)
        );
    }

    function _requireNearMean(uint256 pool, uint256 header, int24 commitTick) internal view {
        (int24 mean, uint256 age) = _meanSinceCheckpoint(pool, header, commitTick);
        if (age < Layout.CHECKPOINT_INTERVAL) revert AnchorYoung();
        if (RangeMath.beyond(commitTick, mean, Layout.COMMIT_BAND_TICKS)) revert AnchorFar();
    }

    function _meanSinceCheckpoint(uint256 pool, uint256 header, int24 tick)
        internal
        view
        returns (int24 mean, uint256 age)
    {
        uint256 older = uint96(Layout.load(pool + Layout.CHECKPOINT_WORD) >> Layout.CHECKPOINT_OLDER_SHIFT);
        age = block.timestamp - uint40(older >> Layout.CHECKPOINT_TIME_SHIFT);
        mean = ScoreLib.meanTick(uint56(older), Layout.cumulativeAt(header, tick, block.timestamp), age);
    }

    /// @notice The vault's call: opens its armed lapse race now when it is due and no swap came first.
    function lapse(Context memory context, address owner) external {
        (PoolId id, uint256 pool, uint256 i,) = Layout.seatOf(owner);
        if (i != 0) revert NotVault();
        uint256 header = Layout.load(pool);
        if (
            (header >> Layout.HEADER_LAPSE_ARMED_SHIFT) & 1 != 0
                && uint32(block.number) >= uint32(header >> Layout.HEADER_LAPSE_BLOCK_SHIFT)
        ) _openLapse(context, pool, id);
    }

    /// @notice The vault's re-draw: moves its armed lapse block later, to `lapseBlock`, while the armed one is not due.
    function rearm(address owner, uint256 lapseBlock) external {
        (, uint256 pool, uint256 i,) = Layout.seatOf(owner);
        if (i != 0) revert NotVault();
        uint256 header = Layout.load(pool);
        uint256 lapseBlockNow = uint32(header >> Layout.HEADER_LAPSE_BLOCK_SHIFT);
        if (
            (header >> Layout.HEADER_LAPSE_ARMED_SHIFT) & 1 == 0 || block.number >= lapseBlockNow
                || lapseBlock <= lapseBlockNow
        ) revert Refused();
        Layout.store(
            pool,
            (header & ~(Layout.MASK32 << Layout.HEADER_LAPSE_BLOCK_SHIFT))
                | (uint256(uint32(lapseBlock)) << Layout.HEADER_LAPSE_BLOCK_SHIFT)
        );
    }

    /// @notice The first swap at or after the lapse block: opens the armed lapse race.
    function openDueLapse(Context memory context, PoolId id, uint256 pool) external {
        _openLapse(context, pool, id);
    }

    function _openLapse(Context memory context, uint256 pool, PoolId id) internal {
        Sync memory sync;
        (sync.context, sync.id, sync.pool, sync.seatBlock, sync.race) =
            (context, id, pool, Layout.seatSlot(pool, 0), Layout.raceSlot(pool, 0));
        sync.seatWord = Layout.load(sync.seatBlock);
        sync.positionsWord = Layout.load(sync.seatBlock + Layout.SEAT_POSITIONS_WORD);
        sync.header = Layout.load(pool);
        (sync.sqrtNow, sync.tickNow,,) = context.manager.getSlot0(id);
        sync.activeLiquidity = context.manager.getLiquidity(id);
        uint256 liquidity = Layout.load(sync.seatBlock + Layout.SEAT_LIQUIDITY_WORD);
        NewRace memory race;
        race.config = Layout.load(pool + Layout.CONFIG_WORD);
        race.start = block.timestamp;
        (race.centre,) = _meanSinceCheckpoint(pool, sync.header, sync.tickNow);
        race.sqrtPrice = TickMath.getSqrtPriceAtTick(race.centre);
        race.ticks = _lapseRange(
            race.centre,
            Layout.load(sync.seatBlock + Layout.SEAT_COMMIT_WORD),
            int24(uint24(race.config >> Layout.CONFIG_SPACING_SHIFT))
        );
        (race.unitLiquidity, race.twinCount) = (1e18, 1);
        race.flags = Layout.F_LAPSE;
        unchecked {
            race.lapseDelay = uint32(uint32(block.number) - uint32(sync.header >> Layout.HEADER_LAPSE_BLOCK_SHIFT));
        }
        uint256 idleWord = Layout.load(sync.seatBlock + Layout.SEAT_IDLE_WORD);
        uint256 count = uint8(sync.seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT);
        _matchValue(race, uint96(sync.positionsWord), liquidity, count, uint128(idleWord), idleWord >> 128);
        sync.header &= ~(uint256(1) << Layout.HEADER_LAPSE_ARMED_SHIFT);
        _writeRace(sync, race, uint96(sync.positionsWord), liquidity, count);
        Layout.store(pool, sync.header);
    }

    function _lapseRange(int24 tick, uint256 commitWord, int24 spacing) internal pure returns (uint256) {
        (int24 lower, int24 upper) = RangeMath.rangeAround(
            tick,
            int24(uint24(commitWord)),
            int24(uint24(commitWord >> Layout.COMMIT_UPPER_SHIFT)),
            (commitWord >> Layout.COMMIT_FULL_SHIFT) & 1 != 0,
            spacing
        );
        return uint256(uint24(lower)) | (uint256(uint24(upper)) << Layout.COMMIT_UPPER_SHIFT);
    }

    function _movePrice(Sync memory sync) internal view returns (uint160) {
        return sync.sqrtRef != 0 ? sync.sqrtRef : _blockOpenPrice(sync.pool, sync.header, sync.sqrtNow);
    }

    function _blockOpenPrice(uint256 pool, uint256 header, uint160 spot) internal view returns (uint160) {
        uint256 ringEntry = Layout.load(pool + Layout.RING_WORD + uint8(header >> Layout.HEADER_RING_INDEX_SHIFT));
        return uint40(ringEntry) == block.number ? uint160(ringEntry >> Layout.RING_SQRT_PRICE_SHIFT) : spot;
    }

    /// @notice Closes an owner's race past its horizon and writes its scorecard entry and series.
    function close(Context memory context, uint256 pool, PoolId id, uint256 seat, uint256 seatWord, uint256 raceWord)
        external
    {
        _close(context, pool, id, seat, seatWord, raceWord);
    }

    function _close(Context memory context, uint256 pool, PoolId id, uint256 seat, uint256 seatWord, uint256 raceWord)
        internal
    {
        uint256 race = Layout.raceSlot(pool, seat);
        CloseIn memory input = _loadClose(race, Layout.seatSlot(pool, seat), seatWord);
        input.latch = Layout.load(race + Layout.RACE_LATCH_WORD);
        input.header = Layout.load(pool);
        uint256 config = Layout.load(pool + Layout.CONFIG_WORD);
        input.markWindow = uint32(config >> Layout.CONFIG_MARK_WINDOW_SHIFT);
        (, input.tickNow,,) = context.manager.getSlot0(id);
        CloseOut memory output = ScoreLib.close(input);
        if (seat != 0) output.flags |= _absentAtMark(input, output);
        address owner = address(uint160(seatWord));
        _addToSeries(owner, output.delta);
        _appendCard(owner, raceWord, config, input.openWord, output, seat);
        Layout.store(
            race,
            (raceWord & ~(uint256(0xffffff) << Layout.RACE_FLAGS_SHIFT))
                | (((output.flags & ~Layout.F_OPEN) | Layout.F_CLOSED) << Layout.RACE_FLAGS_SHIFT)
        );
        Layout.store(
            pool,
            _withNextEvent(
                pool,
                input.header & ~(uint256(1) << (Layout.HEADER_RACING_SHIFT + seat))
                    & ~(uint256(1) << (Layout.HEADER_OPEN_RACES_SHIFT + seat))
            )
        );
        emit RaceClosed(id, owner, seat, output.verdict, output.flags, output.trade, output.cons, output.delta);
    }

    /// @dev ABSENT when under half the liquidity in range at the move is in range at the mark; never on a MARK race.
    function _absentAtMark(CloseIn memory input, CloseOut memory output) internal pure returns (uint256) {
        if (output.flags & Layout.F_MARK != 0) return 0;
        uint256 count = uint8(input.seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT);
        uint256 atMove = RangeMath.liquidityInRange(
            input.positionsWord, input.liquidity, count, int24(uint24(input.latch >> Layout.LATCH_CENTRE_SHIFT))
        );
        uint256 atMark =
            RangeMath.liquidityInRange(input.positionsWord, input.liquidity, count, int24(output.markTick));
        return 2 * atMark < atMove ? Layout.F_ABSENT : 0;
    }

    function _loadClose(uint256 race, uint256 seatBlock, uint256 seatWord)
        internal
        view
        returns (CloseIn memory input)
    {
        input.raceWord = Layout.load(race);
        input.twinWord = Layout.load(race + Layout.RACE_TWIN_WORD);
        for (uint256 k; k < 4; k++) {
            input.twinGrowth[k] = Layout.load(race + Layout.RACE_TWIN_GROWTH_WORD + k);
        }
        input.credit0 = Layout.load(race + Layout.RACE_CREDIT_WORD);
        input.credit1 = Layout.load(race + Layout.RACE_CREDIT_WORD + 1);
        input.liquidity = Layout.load(seatBlock + Layout.SEAT_LIQUIDITY_WORD);
        if ((input.raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_LEFT_OUT != 0) {
            (input.leftOutWord, input.excludedWord) =
                (Layout.load(race + Layout.RACE_LEFT_OUT_WORD), Layout.load(race + Layout.RACE_EXCLUDED_WORD));
        }
        input.openWord = Layout.load(race + Layout.RACE_OPEN_WORD);
        input.seatWord = seatWord;
        input.positionsWord = Layout.load(seatBlock + Layout.SEAT_POSITIONS_WORD);
        input.idleWord = Layout.load(seatBlock + Layout.SEAT_IDLE_WORD);
    }

    function _appendCard(
        address owner,
        uint256 raceWord,
        uint256 config,
        uint256 openWord,
        CloseOut memory output,
        uint256 seat
    ) internal {
        uint256 cards = Layout.cardSlot(owner);
        uint256 count = uint64(Layout.load(cards));
        uint256 entry = cards + 1 + 3 * count;
        uint256 first = uint256(uint40(raceWord))
            | (uint256(uint40(raceWord >> Layout.RACE_END_SHIFT)) << Layout.CARD_END_SHIFT)
            | (uint256(uint32(config)) << Layout.CARD_HORIZON_SHIFT);
        first |= (output.verdict << Layout.CARD_VERDICT_SHIFT) | ((output.flags & 0xffffff) << Layout.CARD_FLAGS_SHIFT)
            | (uint256(uint24(openWord >> Layout.OPEN_TWIN_SHARE_SHIFT)) << Layout.CARD_TWIN_SHARE_SHIFT);
        first |= (uint256(uint24(int24(output.markTick))) << Layout.CARD_MARK_TICK_SHIFT)
            | (uint256(uint24(int24(output.tickAtEnd))) << Layout.CARD_TICK_AT_END_SHIFT) | (seat << Layout.CARD_SEAT_SHIFT)
            | (((openWord >> Layout.OPEN_LAPSE_DELAY_SHIFT) & 0x7fffff) << Layout.CARD_LAPSE_DELAY_SHIFT);
        Layout.store(entry, first);
        Layout.store(entry + 1, uint256(uint128(int128(output.trade))) | (uint256(uint128(int128(output.cons))) << 128));
        Layout.store(entry + 2, output.realValue);
        Layout.store(cards, Layout.KEEP_WARM | (count + 1));
    }

    function _addToSeries(address owner, int256 delta) internal {
        uint256 slot = Layout.seriesSlot(owner);
        uint256 word = Layout.load(slot);
        int256 cumulative = int256(int120(uint120(word))) + delta;
        int256 mark = int256(int120(uint120(word >> 120)));
        if (cumulative > mark) mark = cumulative;
        Layout.store(
            slot, Layout.KEEP_WARM | uint256(uint120(int120(cumulative))) | (uint256(uint120(int120(mark))) << 120)
        );
    }

    function _withNextEvent(uint256 pool, uint256 header) internal view returns (uint256) {
        uint256 openRaces = uint8(header >> Layout.HEADER_OPEN_RACES_SHIFT);
        uint256 earliest = Layout.checkpointDue(Layout.load(pool + Layout.CHECKPOINT_WORD));
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((openRaces >> i) & 1 == 0) continue;
            uint256 nextEvent = Layout.nextRaceEvent(Layout.load(Layout.raceSlot(pool, i)));
            if (nextEvent < earliest) earliest = nextEvent;
        }
        return
            (header & ~(Layout.MASK40 << Layout.HEADER_NEXT_EVENT_SHIFT)) | (earliest << Layout.HEADER_NEXT_EVENT_SHIFT);
    }
}
