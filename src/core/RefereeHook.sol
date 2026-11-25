// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Slot0, Slot0Library} from "@uniswap/v4-core/src/types/Slot0.sol";
import {Extsload} from "@uniswap/v4-core/src/Extsload.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {ProtocolFeeLibrary} from "@uniswap/v4-core/src/libraries/ProtocolFeeLibrary.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IRefereeVault} from "../interfaces/IRefereeVault.sol";
import {IVaultFactory} from "../interfaces/IVaultFactory.sol";
import {IPositionAdapter, IOperatorApproval} from "../interfaces/IPositionAdapter.sol";
import {Layout} from "./libraries/Layout.sol";
import {Transient} from "./libraries/Transient.sol";
import {RangeMath} from "./libraries/RangeMath.sol";
import {CreditMath} from "./libraries/CreditMath.sol";
import {RaceLib} from "./libraries/RaceLib.sol";
import {RefereeReplay} from "./RefereeReplay.sol";
import {RefereeReader} from "./RefereeReader.sol";
import {Step, StepCredit, ReplayIn, ReplayOut, SeatCredit} from "./types/RefereeTypes.sol";

contract RefereeHook is BaseHook, Extsload {
    using PoolIdLibrary for PoolKey;
    using Slot0Library for Slot0;
    using TransientStateLibrary for IPoolManager;
    using ProtocolFeeLibrary for uint24;
    using ProtocolFeeLibrary for uint16;
    using LPFeeLibrary for uint24;

    error DonationRefused();
    error InvalidConfig();
    error NoPool();
    error AlreadySeated();
    error BadAdapter();
    error Refused();
    error SeatsFull();
    error RaceOpen();
    error NotDue();
    error NotVault();
    error NotSmall();
    error Unlocked();
    error Armed();
    error AnchorFar();
    error AnchorYoung();
    error NotApproved();

    /// @notice An owner took seat `seat` of pool `id` in block `enrolBlock`.
    event Seated(PoolId indexed id, uint256 indexed seat, address indexed owner, uint256 enrolBlock);
    /// @notice An owner left its seat: `reason` 1 when a larger outside owner displaced it, 2 when it was evicted.
    event Unseated(PoolId indexed id, uint256 indexed seat, address indexed owner, uint256 reason);
    /// @notice A race opened for `owner`: its flags, its end time, the twin's liquidity in each range and the
    ///         real arm's value at the move.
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
    /// @notice A race closed: its verdict (1 win, 2 loss, 3 no call), its flags, the result against the twin's
    ///         trade and conservative credits, and the delta added to the owner's series, each a fraction of
    ///         the larger arm (1e18).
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

    uint256 internal constant TS_PRESWAP = 0x7e01;
    uint256 internal constant TS_LIQUIDITY = 0x7e02;
    uint256 internal constant TS_FEE_GROWTH = 0x7e03;
    uint256 internal constant TS_POOL = 0x7e04;
    uint256 internal constant TS_STATE_SLOT = 0x7e05;
    uint256 internal constant TS_SEAT_LIQUIDITY = 0x7e10;
    uint256 internal constant TS_GROWTH_INSIDE = 0x7e20;
    bytes4 internal constant EXTSLOAD_SLOTS = bytes4(keccak256("extsload(bytes32[])"));

    /// @notice Replays a swap that crosses ticks; read-only, called inside `try`.
    RefereeReplay public immutable replay;
    /// @notice Reads an owner's positions through its source and plans an enrol.
    RefereeReader public immutable reader;
    /// @notice The Arrakis adapter that `enrol` reads outside owners through.
    address public immutable adapter;
    /// @notice The PositionManager subscriber that `enrolPositions` reads an owner's NFTs through.
    address public immutable positionAdapter;
    /// @notice The PositionManager behind `positionAdapter`, zero without one.
    address public immutable positionManager;
    /// @notice The only factory whose vaults may initialize a Referee pool.
    IVaultFactory public immutable factory;

    constructor(
        IPoolManager manager,
        RefereeReplay replay_,
        RefereeReader reader_,
        address adapter_,
        address positionAdapter_,
        IVaultFactory factory_
    ) BaseHook(manager) {
        replay = replay_;
        reader = reader_;
        adapter = adapter_;
        positionAdapter = positionAdapter_;
        positionManager =
            positionAdapter_ == address(0) ? address(0) : IPositionAdapter(positionAdapter_).positionManager();
        factory = factory_;
    }

    /// @notice The four callbacks the referee uses: pool initialize, each swap's before and after, and a donate refusal.
    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: true,
            beforeAddLiquidity: false,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: true,
            beforeDonate: true,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    function _positionSlot(uint256 stateSlot, address owner, uint256 positionsWord, uint256 k)
        internal
        pure
        returns (uint256 slot)
    {
        bytes32 key = Position.calculatePositionKey(
            owner,
            RangeMath.lowerTick(positionsWord, k),
            RangeMath.upperTick(positionsWord, k),
            bytes32(uint256(uint48(positionsWord >> (96 + 48 * k))))
        );
        slot = Layout.mapSlot(key, stateSlot + StateLibrary.POSITIONS_OFFSET);
    }

    /// @dev One `extsload(bytes32[])` that reads the slots in `words` into `words`: reusing that memory for the call
    ///      and the result saves the ABI copies on the batched reads of every racing swap.
    function _readManagerSlots(uint256[] memory words) internal view {
        address manager = address(poolManager);
        bytes4 selector = EXTSLOAD_SLOTS;
        assembly ("memory-safe") {
            let n := mload(words)
            let ptr := mload(0x40)
            mstore(ptr, selector)
            mstore(add(ptr, 0x04), 0x20)
            let len := shl(5, add(n, 1))
            mcopy(add(ptr, 0x24), words, len)
            if iszero(staticcall(gas(), manager, ptr, add(0x24, len), ptr, add(0x40, shl(5, n)))) { revert(0, 0) }
            mcopy(add(words, 0x20), add(ptr, 0x40), shl(5, n))
        }
    }

    function _requireLocked() internal view {
        if (poolManager.isUnlocked()) revert Unlocked();
    }

    function _afterInitialize(address sender, PoolKey calldata key, uint160 sqrtPriceX96, int24 tick)
        internal
        override
        returns (bytes4)
    {
        if (key.fee.isDynamicFee()) revert InvalidConfig();
        if (!factory.isVault(sender)) revert NotVault();
        (address curator, uint32 horizon, uint32 markWindow) = IRefereeVault(sender).refereeConfig();
        if (curator == address(0) || !Layout.validWindows(horizon, markWindow)) revert InvalidConfig();
        PoolId id = key.toId();
        uint256 pool = Layout.poolSlot(PoolId.unwrap(id));
        _indexOwner(sender, id);
        Layout.store(
            pool + Layout.CONFIG_WORD,
            uint256(horizon) | (uint256(markWindow) << Layout.CONFIG_MARK_WINDOW_SHIFT)
                | (uint256(uint160(sender)) << Layout.CONFIG_VAULT_SHIFT)
                | (uint256(uint24(key.tickSpacing)) << Layout.CONFIG_SPACING_SHIFT)
        );
        _initRecords(sender);
        Layout.store(
            pool + Layout.RING_WORD,
            uint256(uint40(block.number)) | (uint256(sqrtPriceX96) << Layout.RING_SQRT_PRICE_SHIFT)
                | (uint256(uint32(block.timestamp)) << Layout.RING_TIME_SHIFT)
                | (uint256(uint24(tick)) << Layout.RING_TICK_SHIFT)
        );
        for (uint256 k = 1; k < Layout.RING_SIZE; k++) {
            Layout.store(pool + Layout.RING_WORD + k, Layout.KEEP_WARM);
        }
        Layout.store(
            pool + Layout.CHECKPOINT_WORD,
            (uint256(uint40(block.timestamp)) << Layout.CHECKPOINT_TIME_SHIFT)
                | (uint256(uint40(block.timestamp)) << (Layout.CHECKPOINT_OLDER_SHIFT + Layout.CHECKPOINT_TIME_SHIFT))
        );
        for (uint256 i; i < Layout.SEATS; i++) {
            uint256 race = Layout.raceSlot(pool, i);
            for (uint256 word; word < Layout.RACE_WORDS; word++) {
                Layout.store(
                    race + word,
                    (word >= Layout.RACE_TWIN_GROWTH_WORD && word < Layout.RACE_LATCH_WORD) ? 1 : Layout.KEEP_WARM
                );
            }
        }
        uint256 seat = Layout.seatSlot(pool, 0);
        Layout.store(
            seat,
            uint256(uint160(sender)) | (uint256(1e6) << Layout.SEAT_KEPT_PIPS_SHIFT)
                | (uint256(uint40(block.number)) << Layout.SEAT_ENROL_BLOCK_SHIFT)
        );
        Layout.store(
            seat + Layout.SEAT_SEASON_WORD,
            Layout.KEEP_WARM | (uint256(uint40(block.timestamp)) << Layout.SEASON_HELD_SINCE_SHIFT)
        );
        Layout.store(seat + Layout.SEAT_COMMIT_WORD, Layout.KEEP_WARM);
        Layout.store(
            pool,
            uint256(uint40(block.timestamp)) | (uint256(uint24(tick)) << Layout.HEADER_BLOCK_OPEN_TICK_SHIFT)
                | ((block.timestamp + Layout.CHECKPOINT_INTERVAL) << Layout.HEADER_NEXT_EVENT_SHIFT)
                | (uint256(uint32(block.number)) << Layout.HEADER_BLOCK_SHIFT)
        );
        emit Seated(id, 0, sender, block.number);
        return this.afterInitialize.selector;
    }

    function _beforeDonate(address, PoolKey calldata, uint256, uint256, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert DonationRefused();
    }

    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        PoolId id = key.toId();
        uint256 pool = Layout.poolSlot(PoolId.unwrap(id));
        uint256 header = Layout.load(pool);
        bool newBlock = uint32(header >> Layout.HEADER_BLOCK_SHIFT) != uint32(block.number);
        if (
            newBlock && (header >> Layout.HEADER_LAPSE_ARMED_SHIFT) & 1 != 0
                && uint32(block.number) >= uint32(header >> Layout.HEADER_LAPSE_BLOCK_SHIFT)
        ) {
            RaceLib.openDueLapse(_raceContext(), id, pool);
            header = Layout.load(pool);
        }
        if (uint8(header >> Layout.HEADER_RACING_SHIFT) != 0) {
            _beforeRacingSwap(pool, header, id, sender, params.zeroForOne, newBlock);
        } else if (newBlock) {
            uint256 slot0Word = Layout.readManager(address(poolManager), uint256(StateLibrary._getPoolStateSlot(id)));
            bool due = block.timestamp >= uint40(header >> Layout.HEADER_NEXT_EVENT_SHIFT);
            if (due) header = _runDueEvents(pool, header, slot0Word);
            Layout.store(pool, _recordBlockOpen(pool, header, slot0Word, due));
        }
        return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function _afterSwap(address, PoolKey calldata key, SwapParams calldata params, BalanceDelta, bytes calldata)
        internal
        override
        returns (bytes4, int128)
    {
        uint256 packed = Transient.load(TS_PRESWAP);
        if (packed != 0) {
            Transient.store(TS_PRESWAP, 0);
            _afterRacingSwap(key, params, packed);
        }
        return (this.afterSwap.selector, 0);
    }

    struct PreSwap {
        uint256 pool;
        uint256 header;
        uint256 racing;
        uint256 twinOff;
        uint256 rescaled;
        address sender;
        uint256 racingAtStart;
        uint256[3] seatWord;
        uint256[3] positionsWord;
    }

    function _beforeRacingSwap(uint256 pool, uint256 header, PoolId id, address sender, bool zeroForOne, bool newBlock)
        internal
    {
        PreSwap memory pre;
        (pre.pool, pre.header, pre.racing, pre.sender) =
            (pool, header, uint8(header >> Layout.HEADER_RACING_SHIFT), sender);
        uint256 stateSlot = uint256(StateLibrary._getPoolStateSlot(id));
        uint256[] memory words = _slotsToRead(pre, stateSlot, zeroForOne);
        _readManagerSlots(words);
        uint256 slot0Word = words[0];
        pre.racingAtStart = pre.racing;
        if (newBlock) {
            bool due = block.timestamp >= uint40(pre.header >> Layout.HEADER_NEXT_EVENT_SHIFT);
            if (due) {
                pre.header = _runDueEvents(pool, pre.header, slot0Word);
                pre.racing = uint8(pre.header >> Layout.HEADER_RACING_SHIFT);
            }
            pre.header = _recordBlockOpen(pool, pre.header, slot0Word, due);
        }
        _checkSeats(pre, words);
        if (pre.racing != 0) _stashPreSwap(pre, slot0Word, zeroForOne, words[1], words[2], stateSlot);
        if (newBlock || pre.header != header) Layout.store(pool, pre.header);
    }

    function _checkSeats(PreSwap memory pre, uint256[] memory words) internal {
        uint256 liquidityAt = 3;
        uint256 ticksAt = words.length;
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((pre.racingAtStart >> i) & 1 != 0) {
                ticksAt -= 2 * uint8(pre.seatWord[i] >> Layout.SEAT_POSITION_COUNT_SHIFT);
            }
        }
        int24 tick = Slot0.wrap(bytes32(words[0])).tick();
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((pre.racingAtStart >> i) & 1 == 0) continue;
            uint256 count = uint8(pre.seatWord[i] >> Layout.SEAT_POSITION_COUNT_SHIFT);
            if ((pre.racing >> i) & 1 != 0) {
                _checkSeat(pre, i, _packedLiquidity(words, liquidityAt, count), count);
                uint256 positionsWord = pre.positionsWord[i];
                for (uint256 k; k < count; k++) {
                    uint256 growthInside = CreditMath.growthInside(
                        tick,
                        RangeMath.lowerTick(positionsWord, k),
                        RangeMath.upperTick(positionsWord, k),
                        words[ticksAt + 2 * k],
                        words[ticksAt + 2 * k + 1],
                        words[1]
                    );
                    Transient.store(TS_GROWTH_INSIDE + 2 * i + k, growthInside);
                }
            }
            liquidityAt += count;
            ticksAt += 2 * count;
        }
    }

    function _packedLiquidity(uint256[] memory words, uint256 at, uint256 count)
        internal
        pure
        returns (uint256 liquidity)
    {
        if (count > 0) liquidity = uint128(words[at]);
        if (count > 1) liquidity |= uint256(uint128(words[at + 1])) << 128;
    }

    function _slotsToRead(PreSwap memory pre, uint256 stateSlot, bool zeroForOne)
        internal
        view
        returns (uint256[] memory slots)
    {
        uint256 count = 3;
        unchecked {
            for (uint256 i; i < Layout.SEATS; i++) {
                if ((pre.racing >> i) & 1 == 0) continue;
                uint256 seat = Layout.seatSlot(pre.pool, i);
                uint256 seatWord = Layout.load(seat);
                pre.seatWord[i] = seatWord;
                pre.positionsWord[i] = Layout.load(seat + Layout.SEAT_POSITIONS_WORD);
                count += 3 * uint8(seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT);
            }
            slots = new uint256[](count);
            slots[0] = stateSlot;
            slots[1] = _feeGrowthSlot(stateSlot, zeroForOne);
            slots[2] = stateSlot + StateLibrary.LIQUIDITY_OFFSET;
            uint256 at = 3;
            for (uint256 i; i < Layout.SEATS; i++) {
                if ((pre.racing >> i) & 1 == 0) continue;
                uint256 seatWord = pre.seatWord[i];
                uint256 positions = uint8(seatWord >> Layout.SEAT_POSITION_COUNT_SHIFT);
                for (uint256 k; k < positions; k++) {
                    slots[at++] = _positionSlot(stateSlot, _positionOwner(seatWord), pre.positionsWord[i], k);
                }
            }
            uint256 side = zeroForOne ? 1 : 2;
            for (uint256 i; i < Layout.SEATS; i++) {
                if ((pre.racing >> i) & 1 == 0) continue;
                uint256 positionsWord = pre.positionsWord[i];
                for (uint256 k; k < uint8(pre.seatWord[i] >> Layout.SEAT_POSITION_COUNT_SHIFT); k++) {
                    slots[at++] = Layout.managerTickSlot(stateSlot, RangeMath.lowerTick(positionsWord, k)) + side;
                    slots[at++] = Layout.managerTickSlot(stateSlot, RangeMath.upperTick(positionsWord, k)) + side;
                }
            }
        }
    }

    function _positionOwner(uint256 seatWord) internal view returns (address) {
        return
            (seatWord >> Layout.SEAT_VIA_POSITION_MANAGER_SHIFT) & 1 != 0 ? positionManager : address(uint160(seatWord));
    }

    function _checkSeat(PreSwap memory pre, uint256 i, uint256 liquidity, uint256 count) internal {
        uint256 seatWord = pre.seatWord[i];
        uint256 positionsWord = pre.positionsWord[i];
        uint256 race = Layout.raceSlot(pre.pool, i);
        uint256 bit = uint256(1) << i;
        if (Layout.liquidityHash(liquidity) != positionsWord >> Layout.POSITIONS_HASH_SHIFT) {
            uint256 atMove = Layout.load(Layout.seatSlot(pre.pool, i) + Layout.SEAT_LIQUIDITY_WORD);
            bool dead = RangeMath.total(liquidity) == 0 || RangeMath.total(atMove) == 0;
            pre.rescaled |= bit;
            if (dead || (i != 0 && !RangeMath.isProportional(atMove, liquidity, count))) {
                pre.twinOff |= bit;
                Layout.setRaceFlag(race, Layout.F_HELD);
            }
            if (i != 0 && RangeMath.underHalf(liquidity, atMove)) {
                Layout.setRaceFlag(race, Layout.F_ABSENT | Layout.F_HELD);
                pre.header &= ~(bit << Layout.HEADER_RACING_SHIFT);
                dead = true;
            }
            if (dead) pre.racing &= ~bit;
        }
        if (pre.sender == address(uint160(seatWord))) {
            pre.twinOff |= bit;
            Layout.setRaceFlag(race, Layout.F_SELF);
        }
        Transient.store(TS_SEAT_LIQUIDITY + i, liquidity);
    }

    function _swapFees(uint256 slot0Word, bool zeroForOne) internal pure returns (uint24 swapFee, uint16 protocolFee) {
        Slot0 slot0 = Slot0.wrap(bytes32(slot0Word));
        protocolFee = zeroForOne ? slot0.protocolFee().getZeroForOneFee() : slot0.protocolFee().getOneForZeroFee();
        swapFee = protocolFee == 0 ? slot0.lpFee() : protocolFee.calculateSwapFee(slot0.lpFee());
    }

    function _stashPreSwap(
        PreSwap memory pre,
        uint256 slot0Word,
        bool zeroForOne,
        uint256 feeGrowth,
        uint256 liquidity,
        uint256 stateSlot
    ) internal {
        (uint24 swapFee, uint16 protocolFee) = _swapFees(slot0Word, zeroForOne);
        uint256 masks = pre.racing | (pre.twinOff << 8) | (pre.rescaled << 16);
        Transient.store(
            TS_PRESWAP,
            (slot0Word & ((uint256(1) << Layout.PRESWAP_FEE_SHIFT) - 1))
                | (uint256(swapFee) << Layout.PRESWAP_FEE_SHIFT)
                | (uint256(protocolFee) << Layout.PRESWAP_PROTOCOL_FEE_SHIFT) | (masks << Layout.PRESWAP_RACING_SHIFT)
                | Layout.KEEP_WARM
        );
        Transient.store(TS_LIQUIDITY, liquidity);
        Transient.store(TS_FEE_GROWTH, feeGrowth);
        Transient.store(TS_POOL, pre.pool);
        Transient.store(TS_STATE_SLOT, stateSlot);
    }

    function _recordBlockOpen(uint256 pool, uint256 header, uint256 slot0Word, bool due) internal returns (uint256) {
        int256 tick = Slot0.wrap(bytes32(slot0Word)).tick();
        uint256 cumulative = Layout.cumulativeAt(header, tick, block.timestamp);
        if (due) header = _rollCheckpoint(pool, header, cumulative);
        uint256 ringIndex = (uint256(uint8(header >> Layout.HEADER_RING_INDEX_SHIFT)) + 1) & (Layout.RING_SIZE - 1);
        Layout.store(
            pool + Layout.RING_WORD + ringIndex,
            uint256(uint40(block.number)) | (uint256(uint160(slot0Word)) << Layout.RING_SQRT_PRICE_SHIFT)
                | (uint256(uint32(block.timestamp)) << Layout.RING_TIME_SHIFT)
                | (uint256(uint24(int24(tick))) << Layout.RING_TICK_SHIFT)
        );
        return (
            header & ~((uint256(1) << 120) - 1) & ~(uint256(0xff) << Layout.HEADER_RING_INDEX_SHIFT)
                & ~(Layout.MASK32 << Layout.HEADER_BLOCK_SHIFT)
        ) | uint256(uint40(block.timestamp)) | (cumulative << Layout.HEADER_CUMULATIVE_SHIFT)
            | (uint256(uint24(int24(tick))) << Layout.HEADER_BLOCK_OPEN_TICK_SHIFT)
            | (ringIndex << Layout.HEADER_RING_INDEX_SHIFT) | (uint256(uint32(block.number)) << Layout.HEADER_BLOCK_SHIFT);
    }

    function _rollCheckpoint(uint256 pool, uint256 header, uint256 cumulative) internal returns (uint256) {
        uint256 checkpoints = Layout.load(pool + Layout.CHECKPOINT_WORD);
        if (block.timestamp >= Layout.checkpointDue(checkpoints)) {
            checkpoints = (uint256(uint96(checkpoints)) << Layout.CHECKPOINT_OLDER_SHIFT) | cumulative
                | (block.timestamp << Layout.CHECKPOINT_TIME_SHIFT);
            Layout.store(pool + Layout.CHECKPOINT_WORD, checkpoints);
        }
        return Layout.withEarlierEvent(header, Layout.checkpointDue(checkpoints));
    }

    struct EventScan {
        uint256 pool;
        uint256 header;
        int256 tick;
        uint256 open;
        uint256 racing;
        uint256 next;
    }

    function _runDueEvents(uint256 pool, uint256 header, uint256 slot0Word) internal returns (uint256) {
        EventScan memory scan = EventScan(
            pool,
            header,
            Slot0.wrap(bytes32(slot0Word)).tick(),
            uint8(header >> Layout.HEADER_OPEN_RACES_SHIFT),
            uint8(header >> Layout.HEADER_RACING_SHIFT),
            Layout.MASK40
        );
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((scan.open >> i) & 1 != 0) _advanceRace(scan, i);
        }
        return (
            header & ~(Layout.MASK40 << Layout.HEADER_NEXT_EVENT_SHIFT) & ~(uint256(0xff) << Layout.HEADER_RACING_SHIFT)
                & ~(uint256(0xff) << Layout.HEADER_OPEN_RACES_SHIFT)
        ) | (scan.next << Layout.HEADER_NEXT_EVENT_SHIFT) | (scan.racing << Layout.HEADER_RACING_SHIFT)
            | (scan.open << Layout.HEADER_OPEN_RACES_SHIFT);
    }

    function _advanceRace(EventScan memory scan, uint256 i) internal {
        uint256 race = Layout.raceSlot(scan.pool, i);
        uint256 raceWord = Layout.load(race);
        uint256 flags = uint24(raceWord >> Layout.RACE_FLAGS_SHIFT);
        uint256 end = uint40(raceWord >> Layout.RACE_END_SHIFT);
        uint256 markStart = uint40(raceWord >> Layout.RACE_MARK_START_SHIFT);
        uint256 longStart = Layout.longStart(uint40(raceWord), end);
        if (flags & Layout.F_LONG_START_LATCHED == 0 && block.timestamp >= longStart) {
            uint256 openWord = Layout.load(race + Layout.RACE_OPEN_WORD);
            Layout.store(
                race + Layout.RACE_OPEN_WORD,
                (openWord & ~(uint256(type(uint56).max) << Layout.OPEN_LONG_CUMULATIVE_SHIFT))
                    | (Layout.cumulativeAt(scan.header, scan.tick, longStart) << Layout.OPEN_LONG_CUMULATIVE_SHIFT)
            );
            flags |= Layout.F_LONG_START_LATCHED;
        }
        if (flags & Layout.F_MARK_START_LATCHED == 0 && block.timestamp >= markStart) {
            _writeLatch(race, 0, Layout.cumulativeAt(scan.header, scan.tick, markStart));
            flags |= Layout.F_MARK_START_LATCHED;
        }
        uint256 shortStart = end - Layout.shortWindow(end - markStart);
        if (flags & Layout.F_SHORT_START_LATCHED == 0 && block.timestamp >= shortStart) {
            _writeLatch(race, Layout.LATCH_SHORT_SHIFT, Layout.cumulativeAt(scan.header, scan.tick, shortStart));
            flags |= Layout.F_SHORT_START_LATCHED;
        }
        if (block.timestamp >= end) {
            _writeLatch(race, Layout.LATCH_END_SHIFT, Layout.cumulativeAt(scan.header, scan.tick, end));
            _freezeRace(scan, race);
            flags |= Layout.F_FROZEN;
            scan.open &= ~(uint256(1) << i);
            scan.racing &= ~(uint256(1) << i);
        }
        uint256 newRaceWord =
            (raceWord & ~(uint256(0xffffff) << Layout.RACE_FLAGS_SHIFT)) | (flags << Layout.RACE_FLAGS_SHIFT);
        if (flags & Layout.F_FROZEN == 0) {
            uint256 nextEvent = Layout.nextRaceEvent(newRaceWord);
            if (nextEvent < scan.next) scan.next = nextEvent;
        }
        if (newRaceWord != raceWord) Layout.store(race, newRaceWord);
    }

    function _writeLatch(uint256 race, uint256 shift, uint256 cumulative) internal {
        uint256 latchWord = Layout.load(race + Layout.RACE_LATCH_WORD);
        Layout.store(
            race + Layout.RACE_LATCH_WORD, (latchWord & ~(uint256(type(uint56).max) << shift)) | (cumulative << shift)
        );
    }

    function _freezeRace(EventScan memory scan, uint256 race) internal {
        uint256 openWord = Layout.load(race + Layout.RACE_OPEN_WORD);
        Layout.store(
            race + Layout.RACE_OPEN_WORD,
            (openWord & ~(uint256(0xffffff) << Layout.OPEN_TICK_AT_END_SHIFT))
                | (uint256(uint24(int24(scan.tick))) << Layout.OPEN_TICK_AT_END_SHIFT)
        );
    }

    function _afterRacingSwap(PoolKey calldata key, SwapParams calldata params, uint256 preSwap) internal {
        uint256 pool = Transient.load(TS_POOL);
        uint256 stateSlot = Transient.load(TS_STATE_SLOT);
        uint256 liquidity = Transient.load(TS_LIQUIDITY);
        uint256 feeGrowthBefore = Transient.load(TS_FEE_GROWTH);
        bool zeroForOne = params.zeroForOne;
        uint256[] memory words = new uint256[](3);
        words[0] = stateSlot;
        words[1] = _feeGrowthSlot(stateSlot, zeroForOne);
        words[2] = Layout.managerBitmapSlot(
            stateSlot, CreditMath.bitmapWordOf(Slot0.wrap(bytes32(preSwap)).tick(), zeroForOne, key.tickSpacing)
        );
        _readManagerSlots(words);
        if (words[1] == feeGrowthBefore) return;
        _creditSwap(key, params, preSwap, words, liquidity, feeGrowthBefore, pool);
    }

    function _creditSwap(
        PoolKey calldata key,
        SwapParams calldata params,
        uint256 preSwap,
        uint256[] memory words,
        uint256 liquidity,
        uint256 feeGrowthBefore,
        uint256 pool
    ) internal {
        bool zeroForOne = params.zeroForOne;
        int24 tick = Slot0.wrap(bytes32(preSwap)).tick();
        int24 tickPost = Slot0.wrap(bytes32(words[0])).tick();
        (int24 nextTick,) = CreditMath.nextInitialized(tick, zeroForOne, words[2], key.tickSpacing);
        if (zeroForOne ? tickPost >= nextTick : tickPost < nextTick) {
            uint256 feeGrowthDelta;
            unchecked {
                feeGrowthDelta = words[1] - feeGrowthBefore;
            }
            Step memory step = Step(
                uint160(preSwap),
                uint160(words[0]),
                tick,
                tickPost,
                uint128(liquidity),
                FullMath.mulDivRoundingUp(feeGrowthDelta, liquidity, Layout.Q128),
                feeGrowthDelta
            );
            _creditStep(pool, step, zeroForOne, preSwap);
        } else {
            _creditByReplay(key, params, preSwap, words, liquidity, feeGrowthBefore, pool);
        }
    }

    function _feeGrowthSlot(uint256 stateSlot, bool zeroForOne) internal pure returns (uint256) {
        return stateSlot + StateLibrary.FEE_GROWTH_GLOBAL0_OFFSET + (zeroForOne ? 0 : 1);
    }

    function _creditStep(uint256 pool, Step memory step, bool zeroForOne, uint256 preSwap) internal {
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((preSwap >> (Layout.PRESWAP_RACING_SHIFT + i)) & 1 != 0) {
                _creditSeatStep(pool, i, step, zeroForOne, preSwap);
            }
        }
    }

    function _creditSeatStep(uint256 pool, uint256 i, Step memory step, bool zeroForOne, uint256 preSwap) internal {
        uint256 race = Layout.raceSlot(pool, i);
        (StepCredit memory credit, uint256 real) =
            _seatStepCredit(pool, i, step, zeroForOne, (preSwap >> (Layout.PRESWAP_RESCALED_SHIFT + i)) & 1 != 0);
        uint256 token = zeroForOne ? 0 : 1;
        bool twinOn = (preSwap >> (Layout.PRESWAP_TWIN_OFF_SHIFT + i)) & 1 == 0;
        if (!twinOn || credit.thin) {
            _addCredits(race, token, credit.capped > real ? credit.capped - real : 0, real);
            _recordLeftOut(race, token, credit.trade, real, twinOn ? Layout.F_THIN : 0);
            return;
        }
        unchecked {
            if (credit.growth[0] != 0) _addGrowth(race + Layout.RACE_TWIN_GROWTH_WORD + 2 * token, credit.growth[0]);
            if (credit.growth[1] != 0) {
                _addGrowth(race + Layout.RACE_TWIN_GROWTH_WORD + 2 * token + 1, credit.growth[1]);
            }
        }
        _addCredits(race, token, credit.cons, real);
        if (credit.excess != 0) _recordLeftOut(race, token, 0, credit.excess, Layout.F_CLIPPED);
    }

    struct SeatStep {
        uint256 realLiquidity;
        uint256 twinWord;
        uint256 liquidityNow;
        uint256 liquidityAtMove;
    }

    function _seatStepCredit(uint256 pool, uint256 i, Step memory step, bool zeroForOne, bool rescaled)
        internal
        view
        returns (StepCredit memory credit, uint256 real)
    {
        SeatStep memory seat = _loadSeatStep(pool, i, step.tickStart, rescaled);
        uint256 liquidity = seat.realLiquidity;
        if (seat.liquidityNow != seat.liquidityAtMove) {
            liquidity = FullMath.mulDiv(seat.realLiquidity, seat.liquidityAtMove, seat.liquidityNow);
            step = CreditMath.atMoveSize(step, seat.realLiquidity, liquidity);
        }
        CreditMath.creditTwin(step, CreditMath.twinRanges(seat.twinWord), liquidity, zeroForOne, credit);
        real = FullMath.mulDiv(step.feeGrowth, liquidity, Layout.Q128);
        if (credit.excess > real) credit.excess = real;
        if (step.liquidity <= liquidity && credit.cons < real - credit.excess) credit.cons = real - credit.excess;
    }

    function _loadSeatStep(uint256 pool, uint256 i, int24 tick, bool rescaled)
        internal
        view
        returns (SeatStep memory seat)
    {
        uint256 seatBlock = Layout.seatSlot(pool, i);
        uint256 liquidity = Transient.load(TS_SEAT_LIQUIDITY + i);
        seat.realLiquidity = RangeMath.liquidityInRange(
            Layout.load(seatBlock + Layout.SEAT_POSITIONS_WORD),
            liquidity,
            uint8(Layout.load(seatBlock) >> Layout.SEAT_POSITION_COUNT_SHIFT),
            tick
        );
        seat.twinWord = Layout.load(Layout.raceSlot(pool, i) + Layout.RACE_TWIN_WORD);
        (seat.liquidityNow, seat.liquidityAtMove) = rescaled
            ? (RangeMath.total(liquidity), RangeMath.total(Layout.load(seatBlock + Layout.SEAT_LIQUIDITY_WORD)))
            : (1, 1);
    }

    function _addGrowth(uint256 slot, uint256 growth) internal {
        unchecked {
            Layout.store(slot, Layout.load(slot) + growth);
        }
    }

    function _addCredits(uint256 race, uint256 token, uint256 cons, uint256 real) internal {
        uint256 slot = race + Layout.RACE_CREDIT_WORD + token;
        uint256 credits = Layout.load(slot);
        uint256 newCons = uint128(credits) + cons;
        uint256 newReal = (credits >> 128) + real;
        Layout.store(
            slot,
            ((newReal > Layout.MASK128 ? Layout.MASK128 : newReal) << 128)
                | (newCons > Layout.MASK128 ? Layout.MASK128 : newCons)
        );
        if (newCons > Layout.MASK128 || newReal > Layout.MASK128) Layout.setRaceFlag(race, Layout.F_VOID);
    }

    function _creditByReplay(
        PoolKey calldata key,
        SwapParams calldata params,
        uint256 preSwap,
        uint256[] memory words,
        uint256 liquidity,
        uint256 feeGrowthBefore,
        uint256 pool
    ) internal {
        ReplayIn memory input;
        input.stateSlot = Transient.load(TS_STATE_SLOT);
        input.preSwap = preSwap;
        input.slot0Post = words[0];
        input.liquidityBefore = liquidity;
        unchecked {
            input.feeGrowthDelta = words[1] - feeGrowthBefore;
        }
        input.amountSpecified = params.amountSpecified;
        input.sqrtPriceLimit = params.sqrtPriceLimitX96;
        input.tickSpacing = uint24(key.tickSpacing);
        input.zeroForOne = params.zeroForOne;
        input.feeGrowthAfter = words[1];
        uint256 racing = uint8(preSwap >> Layout.PRESWAP_RACING_SHIFT);
        for (uint256 i; i < Layout.SEATS; i++) {
            if ((racing >> i) & 1 == 0) continue;
            uint256 seat = Layout.seatSlot(pool, i);
            uint256 seatLiquidity = Transient.load(TS_SEAT_LIQUIDITY + i);
            input.seats[i].ticks = Layout.load(seat + Layout.SEAT_POSITIONS_WORD);
            input.seats[i].count = uint8(Layout.load(seat) >> Layout.SEAT_POSITION_COUNT_SHIFT);
            input.seats[i].liquidity = seatLiquidity;
            input.seats[i].twinWord = Layout.load(Layout.raceSlot(pool, i) + Layout.RACE_TWIN_WORD);
            if ((preSwap >> (Layout.PRESWAP_RESCALED_SHIFT + i)) & 1 != 0) {
                input.seats[i].liquidityAtMove = RangeMath.total(Layout.load(seat + Layout.SEAT_LIQUIDITY_WORD));
            }
            input.seats[i].growthInsideBefore =
                [Transient.load(TS_GROWTH_INSIDE + 2 * i), Transient.load(TS_GROWTH_INSIDE + 2 * i + 1)];
        }
        _applyReplay(input, pool, params.zeroForOne ? 0 : 1);
    }

    function _applyReplay(ReplayIn memory input, uint256 pool, uint256 token) internal {
        uint256 preSwap = input.preSwap;
        try replay.replayCredit(input) returns (ReplayOut memory output) {
            for (uint256 i; i < Layout.SEATS; i++) {
                if ((preSwap >> (Layout.PRESWAP_RACING_SHIFT + i)) & 1 != 0) {
                    _writeReplayCredit(
                        Layout.raceSlot(pool, i),
                        output,
                        i,
                        token,
                        (preSwap >> (Layout.PRESWAP_TWIN_OFF_SHIFT + i)) & 1 == 0
                    );
                }
            }
        } catch {
            for (uint256 i; i < Layout.SEATS; i++) {
                if ((preSwap >> (Layout.PRESWAP_RACING_SHIFT + i)) & 1 != 0) {
                    Layout.setRaceFlag(Layout.raceSlot(pool, i), Layout.F_APPROX);
                }
            }
        }
    }

    function _writeReplayCredit(uint256 race, ReplayOut memory output, uint256 i, uint256 token, bool twinOn)
        internal
    {
        SeatCredit memory credit = output.seats[i];
        unchecked {
            if (credit.growth[0] != 0) _addGrowth(race + Layout.RACE_TWIN_GROWTH_WORD + 2 * token, credit.growth[0]);
            if (credit.growth[1] != 0) {
                _addGrowth(race + Layout.RACE_TWIN_GROWTH_WORD + 2 * token + 1, credit.growth[1]);
            }
        }
        _addCredits(race, token, credit.cons, credit.real + credit.excluded);
        uint256 flags = ((output.thinSeats >> i) & 1 != 0 && twinOn ? Layout.F_THIN : 0)
            | ((output.clippedSeats >> i) & 1 != 0 ? Layout.F_CLIPPED : 0) | (output.exact ? 0 : Layout.F_APPROX);
        if (credit.leftOutTrade != 0 || credit.excluded != 0 || flags != 0) {
            _recordLeftOut(race, token, credit.leftOutTrade, credit.excluded, flags);
        }
    }

    function _addCapped120(uint256 word, uint256 half, uint256 amount) internal pure returns (uint256) {
        uint256 max = type(uint120).max;
        uint256 sum = uint120(word >> (120 * half));
        sum = amount > max - sum ? max : sum + amount;
        return (word & ~(max << (120 * half))) | (sum << (120 * half));
    }

    function _recordLeftOut(uint256 race, uint256 token, uint256 leftOutTrade, uint256 excluded, uint256 newFlags)
        internal
    {
        uint256 raceWord = Layout.load(race);
        uint256 flags = uint24(raceWord >> Layout.RACE_FLAGS_SHIFT);
        bool hadLeftOut = flags & Layout.F_LEFT_OUT != 0;
        uint256 leftOutWord = hadLeftOut ? Layout.load(race + Layout.RACE_LEFT_OUT_WORD) : Layout.KEEP_WARM;
        uint256 excludedWord = hadLeftOut ? Layout.load(race + Layout.RACE_EXCLUDED_WORD) : Layout.KEEP_WARM;
        if (leftOutTrade != 0 || !hadLeftOut) {
            Layout.store(race + Layout.RACE_LEFT_OUT_WORD, _addCapped120(leftOutWord, token, leftOutTrade));
        }
        if (excluded != 0 || !hadLeftOut) {
            Layout.store(race + Layout.RACE_EXCLUDED_WORD, _addCapped120(excludedWord, token, excluded));
        }
        flags |= newFlags | Layout.F_LEFT_OUT;
        if (excluded > type(uint120).max - uint120(excludedWord >> (120 * token))) flags |= Layout.F_VOID;
        if (flags != uint24(raceWord >> Layout.RACE_FLAGS_SHIFT)) {
            Layout.store(
                race, (raceWord & ~(uint256(0xffffff) << Layout.RACE_FLAGS_SHIFT)) | (flags << Layout.RACE_FLAGS_SHIFT)
            );
        }
    }

    function _indexOwner(address owner, PoolId id) internal {
        uint256 slot = Layout.indexSlot(owner);
        if (Layout.load(slot) != 0) revert AlreadySeated();
        Layout.store(slot, uint256(PoolId.unwrap(id)));
    }

    /// @notice Watches the Arrakis module `owner` in slot 1 or 2 through the adapter, which must accept it, displacing
    ///         the smallest race-free outside owner if it holds over twice that owner's share at the block's opening tick.
    ///         Refuses owners without liquidity, with over two positions or under 2% of active.
    function enrol(PoolKey calldata key, address owner) external returns (uint256 seat) {
        return _enrol(key, owner, adapter, false);
    }

    /// @notice Watches `owner`'s PositionManager positions subscribed to the position adapter, on the same terms as
    ///         `enrol`. Only the owner or an operator it approved for all its positions may call.
    function enrolPositions(PoolKey calldata key, address owner) external returns (uint256 seat) {
        if (positionAdapter == address(0)) revert BadAdapter();
        if (msg.sender != owner && !IOperatorApproval(positionManager).isApprovedForAll(owner, msg.sender)) {
            revert NotApproved();
        }
        return _enrol(key, owner, positionAdapter, true);
    }

    function _enrol(PoolKey calldata key, address owner, address source, bool viaPositionManager)
        internal
        returns (uint256 seat)
    {
        _requireLocked();
        if (source == address(0)) revert BadAdapter();
        PoolId id = key.toId();
        address displaced;
        uint256[] memory writes;
        (seat, displaced, writes) =
            reader.planEnrol(address(this), id, source, owner, positionManager, viaPositionManager);
        for (uint256 k; k < writes.length; k += 2) {
            Layout.store(writes[k], writes[k + 1]);
        }
        if (displaced != address(0)) emit Unseated(id, seat, displaced, 1);
        emit Seated(id, seat, owner, block.number);
    }

    function _unseat(uint256 pool, PoolId id, uint256 seat, uint256 reason) internal {
        uint256 seatBlock = Layout.seatSlot(pool, seat);
        address owner = address(uint160(Layout.load(seatBlock)));
        Layout.store(Layout.indexSlot(owner), 0);
        Layout.store(seatBlock, 0);
        emit Unseated(id, seat, owner, reason);
    }

    /// @notice Removes an outside owner whose watched liquidity is zero, closing its race first if that race has ended.
    function evict(address owner) external {
        _requireLocked();
        (PoolId id, uint256 pool, uint256 i, uint256 seatWord) = Layout.seatOf(owner);
        if (i == 0) revert Refused();
        uint256 raceWord = Layout.load(Layout.raceSlot(pool, i));
        if ((raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_OPEN != 0) {
            if (block.timestamp < uint40(raceWord >> Layout.RACE_END_SHIFT)) revert RaceOpen();
            RaceLib.close(_raceContext(), pool, id, i, seatWord, raceWord);
        }
        bool viaPositionManager = (seatWord >> Layout.SEAT_VIA_POSITION_MANAGER_SHIFT) & 1 != 0;
        if (
            reader.watched(
                id,
                viaPositionManager ? positionAdapter : adapter,
                owner,
                _positionOwner(seatWord),
                seatWord,
                Layout.load(Layout.seatSlot(pool, i) + Layout.SEAT_POSITIONS_WORD)
            ) != 0
        ) revert NotSmall();
        _unseat(pool, id, i, 2);
    }

    function _raceContext() internal view returns (RaceLib.Context memory) {
        return RaceLib.Context(poolManager, reader, adapter, positionAdapter, positionManager);
    }

    /// @notice The vault's call after a drawn move, valued at `sqrtRef`: opens a race matched to `valueBefore` (the value
    ///         before the move at that price); its first call only records the holding. Reverts while a race runs.
    function recordMove(uint160 sqrtRef, uint256 valueBefore) external {
        if (sqrtRef == 0) revert Refused();
        _requireLocked();
        RaceLib.syncOwner(_raceContext(), msg.sender, sqrtRef, valueBefore);
    }

    /// @notice Anyone's call after an outside owner moved: closes a race past its horizon and opens a race on the move, or
    ///         blinds the running one. For the vault it only closes: its moves are its own `recordMove`.
    function sync(address owner) external {
        _requireLocked();
        RaceLib.syncOwner(_raceContext(), owner, 0, 0);
    }

    /// @notice The vault's commit, refused while its race runs, while the older checkpoint is under 15 minutes old, or with
    ///         the block's opening tick over 60 ticks from the mean since it: arms the lapse race that the first swap at
    ///         or after `lapseBlock` opens against the committed offsets, centred on that mean.
    function arm(int24 lowerOffset, int24 upperOffset, bool full, uint256 lapseBlock) external {
        if (lapseBlock <= block.number) revert Refused();
        _requireLocked();
        RaceLib.arm(_raceContext(), msg.sender, lowerOffset, upperOffset, full, lapseBlock);
    }

    /// @notice The vault's call from its lapse block: opens the armed lapse race now if no swap opened it first.
    function lapse() external {
        _requireLocked();
        RaceLib.lapse(_raceContext(), msg.sender);
    }

    /// @notice The vault's re-draw: moves its armed lapse block later, to `lapseBlock`, before the armed one is due.
    function rearm(uint256 lapseBlock) external {
        _requireLocked();
        RaceLib.rearm(msg.sender, lapseBlock);
    }

    /// @notice Closes an owner's race after its horizon and writes its scorecard entry.
    function settle(address owner) external {
        _requireLocked();
        (PoolId id, uint256 pool, uint256 i, uint256 seatWord) = Layout.seatOf(owner);
        uint256 raceWord = Layout.load(Layout.raceSlot(pool, i));
        if (
            (raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_OPEN == 0
                || block.timestamp < uint40(raceWord >> Layout.RACE_END_SHIFT)
        ) revert NotDue();
        RaceLib.close(_raceContext(), pool, id, i, seatWord, raceWord);
    }

    function _initRecords(address owner) internal {
        uint256 slot = Layout.seriesSlot(owner);
        if (Layout.load(slot) == 0) Layout.store(slot, Layout.KEEP_WARM);
        slot = Layout.cardSlot(owner);
        if (Layout.load(slot) == 0) Layout.store(slot, Layout.KEEP_WARM);
    }
}
