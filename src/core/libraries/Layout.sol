// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {StorageSlot} from "@openzeppelin/contracts/utils/StorageSlot.sol";

library Layout {
    error NotSeated();

    uint256 internal constant POOL_NAMESPACE = 0x726566657265652e706f6f6c;
    uint256 internal constant SERIES_NAMESPACE = 0x726566657265652e736572696573;
    uint256 internal constant CARD_NAMESPACE = 0x726566657265652e63617264;
    uint256 internal constant INDEX_NAMESPACE = 0x726566657265652e696e646578;

    bytes4 internal constant EXTSLOAD_SLOT = bytes4(keccak256("extsload(bytes32)"));

    uint256 internal constant SEATS = 3;
    uint256 internal constant Q128 = 1 << 128;
    // KEEP_WARM and the lanes' starting value of 1 keep a slot non-zero between races, so the swap's first write costs 2,900 gas rather than 20,000.
    uint256 internal constant KEEP_WARM = 1 << 255;
    uint256 internal constant MASK32 = type(uint32).max;
    uint256 internal constant MASK40 = type(uint40).max;
    uint256 internal constant MASK128 = type(uint128).max;
    uint256 internal constant LONG_WINDOW = 4 hours;
    uint256 internal constant MIN_HORIZON = 600;
    uint256 internal constant MAX_HORIZON = 30 days;
    uint256 internal constant MIN_MARK_WINDOW = 5 minutes;
    uint256 internal constant MIN_SHORT_WINDOW = 1 minutes;
    uint256 internal constant MIN_SHARE_PIPS = 20_000;
    uint256 internal constant CHECKPOINT_INTERVAL = 15 minutes;
    int256 internal constant COMMIT_BAND_TICKS = 60;
    int256 internal constant EXECUTE_BAND_TICKS = 120;

    // Pool block: header (word 0), config, a ring of block-open prices, the 30-minute checkpoints, three seats and
    // three races of SEAT_STRIDE words each.
    uint256 internal constant CONFIG_WORD = 1;
    uint256 internal constant RING_WORD = 2;
    uint256 internal constant RING_SIZE = 32;
    uint256 internal constant CHECKPOINT_WORD = 34;
    uint256 internal constant SEATS_WORD = 40;
    uint256 internal constant RACES_WORD = 100;
    uint256 internal constant SEAT_STRIDE = 16;

    // Header: observation time (bits 0-39), then:
    uint256 internal constant HEADER_CUMULATIVE_SHIFT = 40;
    uint256 internal constant HEADER_BLOCK_OPEN_TICK_SHIFT = 96;
    uint256 internal constant HEADER_NEXT_EVENT_SHIFT = 120;
    uint256 internal constant HEADER_RACING_SHIFT = 160;
    uint256 internal constant HEADER_RING_INDEX_SHIFT = 168;
    uint256 internal constant HEADER_OPEN_RACES_SHIFT = 176;
    uint256 internal constant HEADER_LAPSE_ARMED_SHIFT = 184;
    uint256 internal constant HEADER_BLOCK_SHIFT = 192;
    uint256 internal constant HEADER_LAPSE_BLOCK_SHIFT = 224;

    // Config: horizon (bits 0-31), then:
    uint256 internal constant CONFIG_MARK_WINDOW_SHIFT = 32;
    uint256 internal constant CONFIG_VAULT_SHIFT = 64;
    uint256 internal constant CONFIG_SPACING_SHIFT = 224;

    // Ring entry: block (bits 0-39), then:
    uint256 internal constant RING_SQRT_PRICE_SHIFT = 40;
    uint256 internal constant RING_TIME_SHIFT = 200;
    uint256 internal constant RING_TICK_SHIFT = 232;

    // Checkpoints: newer cumulative (bits 0-55), then:
    uint256 internal constant CHECKPOINT_TIME_SHIFT = 56;
    uint256 internal constant CHECKPOINT_OLDER_SHIFT = 96;

    // Seat block: the seat word (owner, bits 0-159), then:
    uint256 internal constant SEAT_POSITIONS_WORD = 1;
    uint256 internal constant SEAT_IDLE_WORD = 2;
    uint256 internal constant SEAT_SEASON_WORD = 3;
    uint256 internal constant SEAT_LIQUIDITY_WORD = 4;
    uint256 internal constant SEAT_COMMIT_WORD = 8;
    uint256 internal constant SEAT_VIA_POSITION_MANAGER_SHIFT = 160;
    uint256 internal constant SEAT_POSITION_COUNT_SHIFT = 168;
    uint256 internal constant SEAT_KEPT_PIPS_SHIFT = 176;
    uint256 internal constant SEAT_ENROL_BLOCK_SHIFT = 200;

    // Positions word: two packed (lower, upper) tick pairs (bits 0-95), then:
    uint256 internal constant POSITIONS_SALTS_SHIFT = 96;
    uint256 internal constant POSITIONS_HASH_SHIFT = 192;

    // Season word:
    uint256 internal constant SEASON_HELD_SINCE_SHIFT = 104;
    uint256 internal constant SEASON_LAST_SYNC_SHIFT = 144;

    // Commit word: lower offset (bits 0-23), then:
    uint256 internal constant COMMIT_UPPER_SHIFT = 24;
    uint256 internal constant COMMIT_FULL_SHIFT = 48;
    uint256 internal constant COMMIT_TICK_SHIFT = 56;

    // Race block: the race word (start, bits 0-39), then:
    uint256 internal constant RACE_EXCLUDED_WORD = 1;
    uint256 internal constant RACE_TWIN_GROWTH_WORD = 2;
    uint256 internal constant RACE_CREDIT_WORD = 6;
    uint256 internal constant RACE_LATCH_WORD = 8;
    uint256 internal constant RACE_LEFT_OUT_WORD = 9;
    uint256 internal constant RACE_OPEN_WORD = 10;
    uint256 internal constant RACE_TWIN_WORD = 11;
    uint256 internal constant RACE_WORDS = 12;
    uint256 internal constant RACE_END_SHIFT = 40;
    uint256 internal constant RACE_MARK_START_SHIFT = 80;
    uint256 internal constant RACE_FLAGS_SHIFT = 120;
    uint256 internal constant RACE_TWIN_COUNT_SHIFT = 144;
    uint256 internal constant RACE_TWIN_TICKS_SHIFT = 152;

    // Twin word: packed tick pairs (bits 0-95), then each range's liquidity as a 72-bit float:
    uint256 internal constant TWIN_LIQUIDITY0_SHIFT = 96;
    uint256 internal constant TWIN_LIQUIDITY1_SHIFT = 176;

    // Open word: value at the move (bits 0-127), then:
    uint256 internal constant OPEN_TICK_AT_END_SHIFT = 128;
    uint256 internal constant OPEN_TWIN_SHARE_SHIFT = 152;
    uint256 internal constant OPEN_LONG_CUMULATIVE_SHIFT = 176;
    uint256 internal constant OPEN_LAPSE_DELAY_SHIFT = 232;

    // Latch word: mark-start cumulative (bits 0-55), then:
    uint256 internal constant LATCH_END_SHIFT = 56;
    uint256 internal constant LATCH_CENTRE_SHIFT = 112;
    uint256 internal constant LATCH_SHORT_SHIFT = 136;

    // Pre-swap transient word: sqrt price and tick as in slot0 (bits 0-183), then:
    uint256 internal constant PRESWAP_FEE_SHIFT = 184;
    uint256 internal constant PRESWAP_PROTOCOL_FEE_SHIFT = 208;
    uint256 internal constant PRESWAP_RACING_SHIFT = 224;
    uint256 internal constant PRESWAP_TWIN_OFF_SHIFT = 232;
    uint256 internal constant PRESWAP_RESCALED_SHIFT = 240;

    // Card entry, first word: start (bits 0-39), then:
    uint256 internal constant CARD_END_SHIFT = 40;
    uint256 internal constant CARD_HORIZON_SHIFT = 80;
    uint256 internal constant CARD_VERDICT_SHIFT = 112;
    uint256 internal constant CARD_FLAGS_SHIFT = 120;
    uint256 internal constant CARD_TWIN_SHARE_SHIFT = 144;
    uint256 internal constant CARD_MARK_TICK_SHIFT = 168;
    uint256 internal constant CARD_TICK_AT_END_SHIFT = 192;
    uint256 internal constant CARD_SEAT_SHIFT = 216;
    uint256 internal constant CARD_LAPSE_DELAY_SHIFT = 224;

    // Race flags. Gaps are flags since removed; written cards keep these values.
    uint256 internal constant F_OPEN = 1;
    uint256 internal constant F_FROZEN = 2;
    uint256 internal constant F_MARK_START_LATCHED = 4;
    uint256 internal constant F_CLOSED = 16;
    uint256 internal constant F_THIN = 32;
    uint256 internal constant F_CLIPPED = 64;
    uint256 internal constant F_APPROX = 128;
    uint256 internal constant F_BLIND = 256;
    uint256 internal constant F_SELF = 512;
    uint256 internal constant F_MARK = 1024;
    uint256 internal constant F_UNSEASONED = 2048;
    uint256 internal constant F_SHORT_START_LATCHED = 4096;
    uint256 internal constant F_UNPAID = 8192;
    uint256 internal constant F_LAPSE = 32768;
    uint256 internal constant F_LONG_START_LATCHED = 65536;
    uint256 internal constant F_LEFT_OUT = 524288;
    uint256 internal constant F_ABSENT = 1 << 21;
    uint256 internal constant F_HELD = 1 << 22;
    uint256 internal constant F_VOID = 1 << 23;

    uint256 internal constant GAIN_BLOCKING_FLAGS = F_BLIND | F_SELF | F_MARK | F_UNSEASONED | F_LAPSE | F_HELD;

    uint256 internal constant WIN = 1;
    uint256 internal constant LOSS = 2;
    uint256 internal constant NO_CALL = 3;

    function load(uint256 slot) internal view returns (uint256) {
        return StorageSlot.getUint256Slot(bytes32(slot)).value;
    }

    function store(uint256 slot, uint256 value) internal {
        StorageSlot.getUint256Slot(bytes32(slot)).value = value;
    }

    /// @dev The slot of `key` in a mapping at `slot`, hashed in scratch space: this runs several times in every swap.
    function mapSlot(bytes32 key, uint256 slot) internal pure returns (uint256 s) {
        assembly ("memory-safe") {
            mstore(0, key)
            mstore(0x20, slot)
            s := keccak256(0, 0x40)
        }
    }

    function poolSlot(bytes32 id) internal pure returns (uint256) {
        return mapSlot(id, POOL_NAMESPACE);
    }

    function seatSlot(uint256 pool, uint256 seat) internal pure returns (uint256) {
        unchecked {
            return pool + SEATS_WORD + seat * SEAT_STRIDE;
        }
    }

    function raceSlot(uint256 pool, uint256 seat) internal pure returns (uint256) {
        unchecked {
            return pool + RACES_WORD + seat * SEAT_STRIDE;
        }
    }

    function seriesSlot(address owner) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(uint160(owner))), SERIES_NAMESPACE);
    }

    function cardSlot(address owner) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(uint160(owner))), CARD_NAMESPACE);
    }

    function indexSlot(address owner) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(uint160(owner))), INDEX_NAMESPACE);
    }

    /// @dev One `extsload(bytes32)` from the PoolManager in scratch space: a replay reads a tick or a bitmap word on
    ///      every step, and an ABI-encoded call costs about 270 gas more a read.
    function readManager(address manager, uint256 slot) internal view returns (uint256 word) {
        bytes4 selector = EXTSLOAD_SLOT;
        assembly ("memory-safe") {
            mstore(0, selector)
            mstore(4, slot)
            if iszero(staticcall(gas(), manager, 0, 0x24, 0, 0x20)) { revert(0, 0) }
            word := mload(0)
        }
    }

    function managerTickSlot(uint256 stateSlot, int24 tick) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(int256(tick))), stateSlot + StateLibrary.TICKS_OFFSET);
    }

    function managerBitmapSlot(uint256 stateSlot, int16 wordPos) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(int256(wordPos))), stateSlot + StateLibrary.TICK_BITMAP_OFFSET);
    }

    function seatOf(address owner) internal view returns (PoolId id, uint256 pool, uint256 seat, uint256 seatWord) {
        id = PoolId.wrap(bytes32(load(indexSlot(owner))));
        if (PoolId.unwrap(id) == 0) revert NotSeated();
        pool = poolSlot(PoolId.unwrap(id));
        for (; seat < SEATS; seat++) {
            seatWord = load(seatSlot(pool, seat));
            if (address(uint160(seatWord)) == owner) return (id, pool, seat, seatWord);
        }
        revert NotSeated();
    }

    function setRaceFlag(uint256 race, uint256 flags) internal {
        uint256 raceWord = load(race);
        if ((raceWord >> RACE_FLAGS_SHIFT) & flags != flags) store(race, raceWord | (flags << RACE_FLAGS_SHIFT));
    }

    function nextRaceEvent(uint256 raceWord) internal pure returns (uint256 next) {
        uint256 flags = uint24(raceWord >> RACE_FLAGS_SHIFT);
        next = uint40(raceWord >> RACE_END_SHIFT);
        uint256 markStart = uint40(raceWord >> RACE_MARK_START_SHIFT);
        uint256 longFrom = longStart(uint40(raceWord), next);
        if (flags & F_SHORT_START_LATCHED == 0) next -= shortWindow(next - markStart);
        if (flags & F_MARK_START_LATCHED == 0 && markStart < next) next = markStart;
        if (flags & F_LONG_START_LATCHED == 0 && longFrom < next) next = longFrom;
    }

    function shortWindow(uint256 markWindow) internal pure returns (uint256 window) {
        window = markWindow / 6;
        if (window < MIN_SHORT_WINDOW) window = MIN_SHORT_WINDOW;
        if (window > markWindow) window = markWindow;
    }

    function checkpointDue(uint256 checkpoints) internal pure returns (uint256) {
        return uint40(checkpoints >> CHECKPOINT_TIME_SHIFT) + CHECKPOINT_INTERVAL;
    }

    function withEarlierEvent(uint256 header, uint256 time) internal pure returns (uint256) {
        if (time >= uint40(header >> HEADER_NEXT_EVENT_SHIFT)) return header;
        return (header & ~(MASK40 << HEADER_NEXT_EVENT_SHIFT)) | (time << HEADER_NEXT_EVENT_SHIFT);
    }

    function longStart(uint256 start, uint256 end) internal pure returns (uint256) {
        return end - start > LONG_WINDOW ? end - LONG_WINDOW : start;
    }

    function cumulativeAt(uint256 header, int256 tick, uint256 t) internal pure returns (uint256) {
        unchecked {
            int256 cumulative = int56(uint56(header >> HEADER_CUMULATIVE_SHIFT));
            return uint56(uint256(cumulative + tick * (int256(t) - int256(uint256(uint40(header))))));
        }
    }

    function validWindows(uint256 horizon, uint256 markWindow) internal pure returns (bool) {
        return horizon >= MIN_HORIZON && horizon <= MAX_HORIZON && markWindow <= horizon / 4
            && (markWindow >= MIN_MARK_WINDOW || markWindow >= horizon / 4);
    }

    function positionsWord(uint256 ticks, uint256 salts, uint256 liquidity) internal pure returns (uint256) {
        return ticks | (salts << POSITIONS_SALTS_SHIFT) | (liquidityHash(liquidity) << POSITIONS_HASH_SHIFT);
    }

    function liquidityHash(uint256 liquidity) internal pure returns (uint256) {
        return uint64(uint256(keccak256(abi.encode(liquidity))));
    }
}
