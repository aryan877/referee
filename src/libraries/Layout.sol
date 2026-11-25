// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {StorageSlot} from "@openzeppelin/contracts/utils/StorageSlot.sol";

library Layout {
    error NotSeated();

    uint256 internal constant POOL_NS = 0x726566657265652e706f6f6c;
    uint256 internal constant SERIES_NS = 0x726566657265652e736572696573;
    uint256 internal constant CARD_NS = 0x726566657265652e63617264;
    uint256 internal constant INDEX_NS = 0x726566657265652e696e646578;

    uint256 internal constant K = 3;
    uint256 internal constant Q128 = 1 << 128;
    // ALLOC and the lanes' starting value of 1 keep a slot non-zero between races, so the swap's first write costs 2,900 gas rather than 20,000.
    uint256 internal constant ALLOC = 1 << 255;
    uint256 internal constant M32 = type(uint32).max;
    uint256 internal constant M40 = type(uint40).max;
    uint256 internal constant M128 = type(uint128).max;
    uint256 internal constant LONG_WINDOW = 4 hours;
    uint256 internal constant MIN_HORIZON = 600;
    uint256 internal constant MAX_HORIZON = 30 days;
    uint256 internal constant MIN_MARK_WINDOW = 5 minutes;
    uint256 internal constant MIN_SHORT_WINDOW = 1 minutes;
    uint256 internal constant MIN_SHARE = 20_000;

    uint256 internal constant O_CFG = 1;
    uint256 internal constant O_RING = 2;
    uint256 internal constant O_ANCHOR = 34;
    uint256 internal constant O_SEAT = 40;
    uint256 internal constant O_RACE = 100;
    uint256 internal constant STRIDE = 16;
    uint256 internal constant RING = 32;
    uint256 internal constant ANCHOR_STEP = 15 minutes;
    int256 internal constant COMMIT_BAND_TICKS = 60;
    int256 internal constant EXECUTE_BAND_TICKS = 120;

    uint256 internal constant H_CUM = 40;
    uint256 internal constant H_OBSTICK = 96;
    uint256 internal constant H_NEXT = 120;
    uint256 internal constant H_RACING = 160;
    uint256 internal constant H_RING = 168;
    uint256 internal constant H_OPEN = 176;
    uint256 internal constant H_ARM = 184;
    uint256 internal constant H_OBSB = 192;
    uint256 internal constant H_LB = 224;

    uint256 internal constant S_SNAP = 1;
    uint256 internal constant S_IDLE = 2;
    uint256 internal constant S_SEASON = 3;
    uint256 internal constant S_LIVE = 4;
    uint256 internal constant S_ARM = 8;

    uint256 internal constant R_EXCLUDED = 1;
    uint256 internal constant R_TG = 2;
    uint256 internal constant R_CR = 6;
    uint256 internal constant R_LATCH = 8;
    uint256 internal constant R_LEFT_CREDIT = 9;
    uint256 internal constant R_OPEN = 10;
    uint256 internal constant R_HOT = 11;
    uint256 internal constant R_SLOTS = 12;

    uint256 internal constant R_FLAGS = 120;
    uint256 internal constant R_CENTRE = 112;

    uint256 internal constant R_END = 40;
    uint256 internal constant R_MARK_START = 80;
    uint256 internal constant R_TWIN_COUNT = 144;
    uint256 internal constant R_TWIN_TICKS = 152;
    uint256 internal constant HOT_L0 = 96;
    uint256 internal constant HOT_L1 = 176;
    uint256 internal constant OPEN_TICK_H = 128;
    uint256 internal constant OPEN_SHARE = 152;
    uint256 internal constant OPEN_LONG_CUM = 176;
    uint256 internal constant OPEN_GAP = 232;
    uint256 internal constant LATCH_END = 56;
    uint256 internal constant LATCH_H = 136;
    uint256 internal constant S0_POSITIONS = 168;
    uint256 internal constant S0_KEPT = 176;
    uint256 internal constant S0_ENROL = 200;
    uint256 internal constant S0_POSM = 160;
    uint256 internal constant SNAP_SALTS = 96;
    uint256 internal constant SNAP_HASH = 192;
    uint256 internal constant SEASON_SINCE = 104;
    uint256 internal constant SEASON_TOUCH = 144;
    uint256 internal constant ARM_UPPER = 24;
    uint256 internal constant ARM_FULL = 48;
    uint256 internal constant ARM_TICK = 56;
    uint256 internal constant CFG_MARK = 32;
    uint256 internal constant CFG_VAULT = 64;
    uint256 internal constant CFG_SPACING = 224;
    uint256 internal constant RING_SQRT = 40;
    uint256 internal constant RING_TIME = 200;
    uint256 internal constant RING_TICK = 232;
    uint256 internal constant ANCHOR_TIME = 56;
    uint256 internal constant ANCHOR_OLDER = 96;
    uint256 internal constant PRE_FEE = 184;
    uint256 internal constant PRE_PROTOCOL = 208;
    uint256 internal constant PRE_RACING = 224;
    uint256 internal constant PRE_TWIN_OFF = 232;
    uint256 internal constant PRE_SCALED = 240;
    uint256 internal constant CARD_END = 40;
    uint256 internal constant CARD_HORIZON = 80;
    uint256 internal constant CARD_VERDICT = 112;
    uint256 internal constant CARD_FLAGS = 120;
    uint256 internal constant CARD_SHARE = 144;
    uint256 internal constant CARD_MARK_TICK = 168;
    uint256 internal constant CARD_TICK_H = 192;
    uint256 internal constant CARD_SEAT = 216;
    uint256 internal constant CARD_GAP = 224;

    uint256 internal constant F_OPEN = 1;
    uint256 internal constant F_FROZEN = 2;
    uint256 internal constant F_LS = 4;
    uint256 internal constant F_CLOSED = 16;
    uint256 internal constant F_THIN = 32;
    uint256 internal constant F_CLIPPED = 64;
    uint256 internal constant F_APPROX = 128;
    uint256 internal constant F_BLIND = 256;
    uint256 internal constant F_SELF = 512;
    uint256 internal constant F_MARK = 1024;
    uint256 internal constant F_UNSEASONED = 2048;
    uint256 internal constant F_LH = 4096;
    uint256 internal constant F_UNPAID = 8192;
    uint256 internal constant F_LAPSE = 32768;
    uint256 internal constant F_LL = 65536;
    uint256 internal constant F_LEFT_OUT = 524288;
    uint256 internal constant F_HELD = 1 << 22;
    uint256 internal constant F_VOID = 1 << 23;

    uint256 internal constant GAIN_BLOCK = F_BLIND | F_SELF | F_MARK | F_UNSEASONED | F_LAPSE | F_HELD;

    uint256 internal constant WIN = 1;
    uint256 internal constant LOSS = 2;
    uint256 internal constant NO_CALL = 3;

    function load(uint256 s) internal view returns (uint256) {
        return StorageSlot.getUint256Slot(bytes32(s)).value;
    }

    function store(uint256 s, uint256 v) internal {
        StorageSlot.getUint256Slot(bytes32(s)).value = v;
    }

    function hashLive(uint256 live) internal pure returns (uint256) {
        return uint64(uint256(keccak256(abi.encode(live))));
    }

    /// @dev The slot of `key` in a mapping at `slot`, hashed in scratch space: this runs several times in every swap.
    function mapSlot(bytes32 key, uint256 slot) internal pure returns (uint256 s) {
        assembly ("memory-safe") {
            mstore(0, key)
            mstore(0x20, slot)
            s := keccak256(0, 0x40)
        }
    }

    function flag(uint256 rb, uint256 f) internal {
        uint256 r0 = load(rb);
        if ((r0 >> R_FLAGS) & f != f) store(rb, r0 | (f << R_FLAGS));
    }

    function pending(uint256 r0) internal pure returns (uint256 e) {
        uint256 fl = uint24(r0 >> R_FLAGS);
        e = uint40(r0 >> R_END);
        uint256 ms = uint40(r0 >> R_MARK_START);
        uint256 lt = longStart(uint40(r0), e);
        if (fl & F_LH == 0) e -= shortWindow(e - ms);
        if (fl & F_LS == 0 && ms < e) e = ms;
        if (fl & F_LL == 0 && lt < e) e = lt;
    }

    /// @dev Start of the 4-hour window that ends a race, or the race's start when it is shorter.
    function longStart(uint256 start, uint256 end) internal pure returns (uint256) {
        return end - start > LONG_WINDOW ? end - LONG_WINDOW : start;
    }

    /// @dev The header's tick cumulative (mod 2^56) carried at `tick` from the header's observation time to `t`.
    function cumulativeAt(uint256 h, int256 tick, uint256 t) internal pure returns (uint256) {
        unchecked {
            return uint56(uint256(int256(int56(uint56(h >> H_CUM))) + tick * (int256(t) - int256(uint256(uint40(h))))));
        }
    }

    /// @dev Whether a horizon and mark window are ones a pool may race on.
    function validWindows(uint256 horizon, uint256 markWindow) internal pure returns (bool) {
        return horizon >= MIN_HORIZON && horizon <= MAX_HORIZON && markWindow <= horizon / 4
            && (markWindow >= MIN_MARK_WINDOW || markWindow >= horizon / 4);
    }

    /// @dev Positions word of a snapshot: packed ticks and salts, and a hash of the liquidity.
    function positionsWord(uint256 ticks, uint256 salts, uint256 live) internal pure returns (uint256) {
        return ticks | (salts << SNAP_SALTS) | (hashLive(live) << SNAP_HASH);
    }

    function shortWindow(uint256 mw) internal pure returns (uint256 sw) {
        sw = mw / 6;
        if (sw < MIN_SHORT_WINDOW) sw = MIN_SHORT_WINDOW;
        if (sw > mw) sw = mw;
    }

    function locate(address owner) internal view returns (PoolId id, uint256 b, uint256 i, uint256 s0) {
        id = PoolId.wrap(bytes32(load(index(owner))));
        if (PoolId.unwrap(id) == 0) revert NotSeated();
        b = base(PoolId.unwrap(id));
        for (; i < K; i++) {
            s0 = load(seat(b, i));
            if (address(uint160(s0)) == owner) return (id, b, i, s0);
        }
        revert NotSeated();
    }

    /// @dev A tick's slot in the PoolManager's pool state at `stateSlot` (`StateLibrary` layout).
    function tickSlot(uint256 stateSlot, int24 tick) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(int256(tick))), stateSlot + StateLibrary.TICKS_OFFSET);
    }

    /// @dev A tick-bitmap word's slot in the PoolManager's pool state at `stateSlot`.
    function bitmapSlot(uint256 stateSlot, int16 wordPos) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(int256(wordPos))), stateSlot + StateLibrary.TICK_BITMAP_OFFSET);
    }

    function base(bytes32 id) internal pure returns (uint256) {
        return mapSlot(id, POOL_NS);
    }

    function seat(uint256 b, uint256 i) internal pure returns (uint256) {
        unchecked {
            return b + O_SEAT + i * STRIDE;
        }
    }

    function race(uint256 b, uint256 i) internal pure returns (uint256) {
        unchecked {
            return b + O_RACE + i * STRIDE;
        }
    }

    function series(address who) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(uint160(who))), SERIES_NS);
    }

    function card(address who) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(uint160(who))), CARD_NS);
    }

    function index(address who) internal pure returns (uint256) {
        return mapSlot(bytes32(uint256(uint160(who))), INDEX_NS);
    }
}
