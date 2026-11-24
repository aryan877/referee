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
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {Lock} from "@uniswap/v4-core/src/libraries/Lock.sol";
import {ProtocolFeeLibrary} from "@uniswap/v4-core/src/libraries/ProtocolFeeLibrary.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IRefereeVault} from "./interfaces/IRefereeVault.sol";
import {IVaultFactory} from "./interfaces/IVaultFactory.sol";
import {IPositionAdapter, IOperatorApproval} from "./interfaces/IPositionAdapter.sol";
import {Layout as L} from "./libraries/Layout.sol";
import {RangeMath as M} from "./libraries/RangeMath.sol";
import {CreditMath} from "./libraries/CreditMath.sol";
import {RaceLib} from "./libraries/RaceLib.sol";
import {RefereeReplay} from "./RefereeReplay.sol";
import {RefereeReader} from "./RefereeReader.sol";
import {Step, StepCredit, ReplayIn, ReplayOut, SeatCredit} from "./types/RefereeTypes.sol";

contract RefereeHook is BaseHook {
    using PoolIdLibrary for PoolKey;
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

    event Seated(PoolId indexed id, uint256 indexed seat, address indexed owner, uint256 enrolBlock);
    event Unseated(PoolId indexed id, uint256 indexed seat, address indexed owner, uint256 reason);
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

    uint256 internal constant T_PRE = 0x7e01;
    uint256 internal constant T_L = 0x7e02;
    uint256 internal constant T_G = 0x7e03;
    uint256 internal constant T_B = 0x7e04;
    uint256 internal constant T_SS = 0x7e05;
    uint256 internal constant T_SEAT = 0x7e10;
    uint256 internal constant T_IN = 0x7e20;

    RefereeReplay public immutable replay;
    RefereeReader public immutable reader;
    address public immutable adapter;
    address public immutable positionAdapter;
    address public immutable positionManager;
    IVaultFactory public immutable factory;

    constructor(IPoolManager pm, RefereeReplay rep, RefereeReader rd, address a, address pa, IVaultFactory f)
        BaseHook(pm)
    {
        replay = rep;
        reader = rd;
        adapter = a;
        positionAdapter = pa;
        positionManager = pa == address(0) ? address(0) : IPositionAdapter(pa).positionManager();
        factory = f;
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

    function _posSlot(uint256 ss, address o, uint256 s1, uint256 k) internal pure returns (uint256 s) {
        bytes32 key =
            Position.calculatePositionKey(o, M.lo(s1, k), M.hi(s1, k), bytes32(uint256(uint48(s1 >> (96 + 48 * k)))));
        uint256 positions = ss + StateLibrary.POSITIONS_OFFSET;
        assembly ("memory-safe") {
            mstore(0, key)
            mstore(0x20, positions)
            s := keccak256(0, 0x40)
        }
    }

    function _extsloadBatch(uint256[] memory v) internal view {
        address pm = address(poolManager);
        bytes4 sel = L.EXTSLOAD_MANY;
        assembly ("memory-safe") {
            let n := mload(v)
            let ptr := mload(0x40)
            mstore(ptr, sel)
            mstore(add(ptr, 0x04), 0x20)
            let len := shl(5, add(n, 1))
            mcopy(add(ptr, 0x24), v, len)
            if iszero(staticcall(gas(), pm, ptr, add(0x24, len), ptr, add(0x40, shl(5, n)))) { revert(0, 0) }
            mcopy(add(v, 0x20), add(ptr, 0x40), shl(5, n))
        }
    }

    function _extsloadOne(uint256 slot) internal view returns (uint256 v) {
        address pm = address(poolManager);
        bytes4 sel = L.EXTSLOAD_ONE;
        assembly ("memory-safe") {
            mstore(0, sel)
            mstore(4, slot)
            if iszero(staticcall(gas(), pm, 0, 0x24, 0, 0x20)) { revert(0, 0) }
            v := mload(0)
        }
    }

    function _noLock() internal view {
        address pm = address(poolManager);
        bytes32 slot = Lock.IS_UNLOCKED_SLOT;
        bytes4 sel = L.EXTTLOAD_ONE;
        bytes4 err = Unlocked.selector;
        assembly ("memory-safe") {
            mstore(0, sel)
            mstore(4, slot)
            if iszero(staticcall(gas(), pm, 0, 0x24, 0, 0x20)) { revert(0, 0) }
            if mload(0) {
                mstore(0, err)
                revert(0, 4)
            }
        }
    }

    function _afterInitialize(address sender, PoolKey calldata key, uint160 sqrtPriceX96, int24 tick)
        internal
        override
        returns (bytes4)
    {
        if (key.fee.isDynamicFee()) revert InvalidConfig();
        if (!factory.isVault(sender)) revert NotVault();
        (address curator, uint32 hz, uint32 mw) = IRefereeVault(sender).refereeConfig();
        if (
            curator == address(0) || hz < L.MIN_HORIZON || hz > L.MAX_HORIZON || mw > hz / 4
                || (mw < L.MIN_MARK_WINDOW && mw < hz / 4)
        ) {
            revert InvalidConfig();
        }
        PoolId id = key.toId();
        uint256 base = L.base(PoolId.unwrap(id));
        _index(sender, id);
        L.store(
            base + L.O_CFG,
            uint256(hz) | (uint256(mw) << L.CFG_MARK) | (uint256(uint160(sender)) << L.CFG_VAULT)
                | (uint256(uint24(key.tickSpacing)) << L.CFG_SPACING)
        );
        _prime(sender);
        L.store(
            base + L.O_RING,
            uint256(uint40(block.number)) | (uint256(sqrtPriceX96) << L.RING_SQRT)
                | (uint256(uint32(block.timestamp)) << L.RING_TIME) | (uint256(uint24(tick)) << L.RING_TICK)
        );
        for (uint256 k = 1; k < L.RING; k++) {
            L.store(base + L.O_RING + k, L.ALLOC);
        }
        L.store(
            base + L.O_ANCHOR,
            (uint256(uint40(block.timestamp)) << L.ANCHOR_TIME)
                | (uint256(uint40(block.timestamp)) << (L.ANCHOR_OLDER + L.ANCHOR_TIME))
        );
        for (uint256 i; i < L.K; i++) {
            uint256 rb = L.race(base, i);
            for (uint256 o; o < L.R_SLOTS; o++) {
                L.store(rb + o, (o >= L.R_TG && o < L.R_LATCH) ? 1 : L.ALLOC);
            }
        }
        uint256 sb = L.seat(base, 0);
        L.store(
            sb, uint256(uint160(sender)) | (uint256(1e6) << L.S0_KEPT) | (uint256(uint40(block.number)) << L.S0_ENROL)
        );
        L.store(sb + L.S_SEASON, L.ALLOC | (uint256(uint40(block.timestamp)) << L.SEASON_SINCE));
        L.store(sb + L.S_ARM, L.ALLOC);
        L.store(
            base,
            uint256(uint40(block.timestamp)) | (uint256(uint24(tick)) << L.H_OBSTICK) | (L.M40 << L.H_NEXT)
                | (uint256(uint32(block.number)) << L.H_OBSB)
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
        uint256 base = L.base(PoolId.unwrap(id));
        uint256 h = L.load(base);
        bool nb = uint32(h >> L.H_OBSB) != uint32(block.number);
        if (nb && (h >> L.H_ARM) & 1 != 0 && uint32(block.number) >= uint32(h >> L.H_LB)) {
            RaceLib.openDueLapse(_ctx(), id, base);
            h = L.load(base);
        }
        if (uint8(h >> L.H_RACING) != 0) {
            _pre(base, h, id, sender, params.zeroForOne, nb);
        } else if (nb) {
            uint256 s0w = _extsloadOne(uint256(StateLibrary._getPoolStateSlot(id)));
            if (block.timestamp >= uint40(h >> L.H_NEXT)) h = _events(base, h, s0w);
            L.store(base, _observe(base, h, s0w));
        }
        return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    function _afterSwap(address, PoolKey calldata key, SwapParams calldata params, BalanceDelta, bytes calldata)
        internal
        override
        returns (bytes4, int128)
    {
        uint256 packed;
        assembly ("memory-safe") {
            packed := tload(T_PRE)
        }
        if (packed != 0) {
            assembly ("memory-safe") {
                tstore(T_PRE, 0)
            }
            _post(key, params, packed);
        }
        return (this.afterSwap.selector, 0);
    }

    struct PreSwap {
        uint256 base;
        uint256 h;
        uint256 racing;
        uint256 twinOff;
        uint256 scaled;
        address sender;
        uint256 orig;
    }

    function _pre(uint256 base, uint256 h, PoolId id, address sender, bool zfo, bool nb) internal {
        PreSwap memory g;
        (g.base, g.h, g.racing, g.sender) = (base, h, uint8(h >> L.H_RACING), sender);
        uint256 ss = uint256(StateLibrary._getPoolStateSlot(id));
        uint256[] memory sd = new uint256[](2 * L.K);
        uint256[] memory v = _gather(g, sd, ss, zfo);
        _extsloadBatch(v);
        uint256 s0w = v[0];
        g.orig = g.racing;
        if (nb) {
            if (block.timestamp >= uint40(g.h >> L.H_NEXT)) {
                g.h = _events(base, g.h, s0w);
                g.racing = uint8(g.h >> L.H_RACING);
            }
            g.h = _observe(base, g.h, s0w);
        }
        _seats(g, sd, v);
        if (g.racing != 0) _save(g, s0w, zfo, v[1], v[2], ss);
        if (nb || g.h != h) L.store(base, g.h);
    }

    function _seats(PreSwap memory g, uint256[] memory sd, uint256[] memory v) internal {
        uint256 idx = 3;
        uint256 out = v.length;
        for (uint256 i; i < L.K; i++) {
            if ((g.orig >> i) & 1 != 0) out -= 2 * uint8(sd[2 * i] >> L.S0_POSITIONS);
        }
        int24 tick = int24(uint24(v[0] >> L.SLOT0_TICK));
        for (uint256 i; i < L.K; i++) {
            if ((g.orig >> i) & 1 == 0) continue;
            uint256 np = uint8(sd[2 * i] >> L.S0_POSITIONS);
            if ((g.racing >> i) & 1 != 0) {
                _seatPre(g, i, sd, _livePacked(v, idx, np), np);
                for (uint256 k; k < np; k++) {
                    uint256 gi = CreditMath.growthInside(
                        tick, M.lo(sd[2 * i + 1], k), M.hi(sd[2 * i + 1], k), v[out + 2 * k], v[out + 2 * k + 1], v[1]
                    );
                    assembly ("memory-safe") {
                        tstore(add(T_IN, add(shl(1, i), k)), gi)
                    }
                }
            }
            idx += np;
            out += 2 * np;
        }
    }

    function _livePacked(uint256[] memory v, uint256 at, uint256 np) internal pure returns (uint256 live) {
        if (np > 0) live = uint128(v[at]);
        if (np > 1) live |= uint256(uint128(v[at + 1])) << 128;
    }

    function _gather(PreSwap memory g, uint256[] memory sd, uint256 ss, bool zfo)
        internal
        view
        returns (uint256[] memory v)
    {
        uint256 n = 3;
        unchecked {
            for (uint256 i; i < L.K; i++) {
                if ((g.racing >> i) & 1 == 0) continue;
                uint256 sb = L.seat(g.base, i);
                uint256 a = L.load(sb);
                sd[2 * i] = a;
                sd[2 * i + 1] = L.load(sb + L.S_SNAP);
                n += 3 * uint8(a >> L.S0_POSITIONS);
            }
            v = new uint256[](n);
            v[0] = ss;
            v[1] = _feeGrowthSlot(ss, zfo);
            v[2] = ss + StateLibrary.LIQUIDITY_OFFSET;
            uint256 idx = 3;
            for (uint256 i; i < L.K; i++) {
                if ((g.racing >> i) & 1 == 0) continue;
                uint256 s0 = sd[2 * i];
                uint256 np = uint8(s0 >> L.S0_POSITIONS);
                for (uint256 k; k < np; k++) {
                    v[idx++] = _posSlot(ss, _heldBy(s0), sd[2 * i + 1], k);
                }
            }
            uint256 side = zfo ? 1 : 2;
            for (uint256 i; i < L.K; i++) {
                if ((g.racing >> i) & 1 == 0) continue;
                uint256 s1 = sd[2 * i + 1];
                for (uint256 k; k < uint8(sd[2 * i] >> L.S0_POSITIONS); k++) {
                    v[idx++] = _tickSlot(ss, M.lo(s1, k)) + side;
                    v[idx++] = _tickSlot(ss, M.hi(s1, k)) + side;
                }
            }
        }
    }

    function _tickSlot(uint256 ss, int24 tick) internal pure returns (uint256 s) {
        uint256 ticks = ss + StateLibrary.TICKS_OFFSET;
        assembly ("memory-safe") {
            mstore(0, signextend(2, tick))
            mstore(0x20, ticks)
            s := keccak256(0, 0x40)
        }
    }

    function _heldBy(uint256 s0) internal view returns (address) {
        return (s0 >> L.S0_POSM) & 1 != 0 ? positionManager : address(uint160(s0));
    }

    function _seatPre(PreSwap memory g, uint256 i, uint256[] memory sd, uint256 live, uint256 np) internal {
        uint256 s0 = sd[2 * i];
        uint256 s1 = sd[2 * i + 1];
        uint256 rb = L.race(g.base, i);
        uint256 bit = uint256(1) << i;
        if (L.hashLive(live) != s1 >> L.SNAP_HASH) {
            uint256 snap = L.load(L.seat(g.base, i) + L.S_LIVE);
            bool dead = M.sum(live) == 0 || M.sum(snap) == 0;
            g.scaled |= bit;
            if (dead || (i != 0 && !M.proportional(snap, live, np))) {
                g.twinOff |= bit;
                L.flag(rb, L.F_HELD);
            }
            if (dead) g.racing &= ~bit;
        }
        if (g.sender == address(uint160(s0))) {
            g.twinOff |= bit;
            L.flag(rb, L.F_SELF);
        }
        assembly ("memory-safe") {
            tstore(add(T_SEAT, i), live)
        }
    }

    function _save(PreSwap memory g, uint256 s0w, bool zfo, uint256 gIn, uint256 lq, uint256 ss) internal {
        uint24 protocolFee = uint24(s0w >> L.SLOT0_PROTOCOL);
        uint24 lpFee = uint24(s0w >> L.SLOT0_LP);
        uint16 pf = zfo ? protocolFee.getZeroForOneFee() : protocolFee.getOneForZeroFee();
        uint24 swapFee = pf == 0 ? lpFee : pf.calculateSwapFee(lpFee);
        uint256 masks = g.racing | (g.twinOff << 8) | (g.scaled << 16);
        uint256 packed = (s0w & ((uint256(1) << L.PRE_FEE) - 1)) | (uint256(swapFee) << L.PRE_FEE)
            | (uint256(pf) << L.PRE_PROTOCOL) | (masks << L.PRE_RACING) | L.ALLOC;
        uint256 b = g.base;
        assembly ("memory-safe") {
            tstore(T_PRE, packed)
            tstore(T_L, lq)
            tstore(T_G, gIn)
            tstore(T_B, b)
            tstore(T_SS, ss)
        }
    }

    function _observe(uint256 base, uint256 h, uint256 s0w) internal returns (uint256) {
        int256 tickPre = int24(uint24(s0w >> L.SLOT0_TICK));
        uint256 c56;
        unchecked {
            c56 = uint56(
                uint256(
                    int256(int56(uint56(h >> L.H_CUM)))
                        + tickPre * (int256(block.timestamp) - int256(uint256(uint40(h))))
                )
            );
        }
        _checkpoint(base, c56);
        uint256 idx = (uint256(uint8(h >> L.H_RING)) + 1) & (L.RING - 1);
        L.store(
            base + L.O_RING + idx,
            uint256(uint40(block.number)) | (uint256(uint160(s0w)) << L.RING_SQRT)
                | (uint256(uint32(block.timestamp)) << L.RING_TIME) | (uint256(uint24(int24(tickPre))) << L.RING_TICK)
        );
        return (h & ~((uint256(1) << 120) - 1) & ~(uint256(0xff) << L.H_RING) & ~(L.M32 << L.H_OBSB))
            | uint256(uint40(block.timestamp)) | (c56 << L.H_CUM) | (uint256(uint24(int24(tickPre))) << L.H_OBSTICK)
            | (idx << L.H_RING) | (uint256(uint32(block.number)) << L.H_OBSB);
    }

    function _checkpoint(uint256 base, uint256 c56) internal {
        uint256 a = L.load(base + L.O_ANCHOR);
        if (block.timestamp < uint40(a >> L.ANCHOR_TIME) + L.ANCHOR_STEP) return;
        L.store(base + L.O_ANCHOR, (uint256(uint96(a)) << L.ANCHOR_OLDER) | c56 | (block.timestamp << L.ANCHOR_TIME));
    }

    struct EventScan {
        uint256 base;
        int256 tickPre;
        int256 obsT;
        int256 cum;
        uint256 open;
        uint256 racing;
        uint256 next;
    }

    function _events(uint256 base, uint256 h, uint256 s0w) internal returns (uint256) {
        EventScan memory ev = EventScan(
            base,
            int24(uint24(s0w >> L.SLOT0_TICK)),
            int256(uint256(uint40(h))),
            int56(uint56(h >> L.H_CUM)),
            uint8(h >> L.H_OPEN),
            uint8(h >> L.H_RACING),
            L.M40
        );
        for (uint256 i; i < L.K; i++) {
            if ((ev.open >> i) & 1 != 0) _advanceDue(ev, i);
        }
        return (h & ~(L.M40 << L.H_NEXT) & ~(uint256(0xff) << L.H_RACING) & ~(uint256(0xff) << L.H_OPEN))
            | (ev.next << L.H_NEXT) | (ev.racing << L.H_RACING) | (ev.open << L.H_OPEN);
    }

    function _cumAt(EventScan memory ev, uint256 t) internal pure returns (uint256) {
        unchecked {
            return uint56(uint256(ev.cum + ev.tickPre * (int256(t) - ev.obsT)));
        }
    }

    function _advanceDue(EventScan memory ev, uint256 i) internal {
        uint256 rb = L.race(ev.base, i);
        uint256 r0 = L.load(rb);
        uint256 fl = uint24(r0 >> L.R_FLAGS);
        uint256 start = uint40(r0);
        uint256 end = uint40(r0 >> L.R_END);
        uint256 ms = uint40(r0 >> L.R_MARK_START);
        uint256 lt = end - start > L.LONG_WINDOW ? end - L.LONG_WINDOW : start;
        if (fl & L.F_LL == 0 && block.timestamp >= lt) {
            uint256 ro = L.load(rb + L.R_OPEN);
            L.store(
                rb + L.R_OPEN,
                (ro & ~(uint256(type(uint56).max) << L.OPEN_LONG_CUM)) | (_cumAt(ev, lt) << L.OPEN_LONG_CUM)
            );
            fl |= L.F_LL;
        }
        if (fl & L.F_LS == 0 && block.timestamp >= ms) {
            _latch(rb, 0, _cumAt(ev, ms));
            fl |= L.F_LS;
        }
        uint256 sh = end - L.shortWindow(end - ms);
        if (fl & L.F_LH == 0 && block.timestamp >= sh) {
            _latch(rb, L.LATCH_H, _cumAt(ev, sh));
            fl |= L.F_LH;
        }
        if (block.timestamp >= end) {
            _latch(rb, L.LATCH_END, _cumAt(ev, end));
            _freeze(ev, rb);
            fl |= L.F_FROZEN;
            ev.open &= ~(uint256(1) << i);
            ev.racing &= ~(uint256(1) << i);
        }
        uint256 r0n = (r0 & ~(uint256(0xffffff) << L.R_FLAGS)) | (fl << L.R_FLAGS);
        if (fl & L.F_FROZEN == 0) {
            uint256 e = L.pending(r0n);
            if (e < ev.next) ev.next = e;
        }
        if (r0n != r0) L.store(rb, r0n);
    }

    function _latch(uint256 rb, uint256 off, uint256 v) internal {
        uint256 r4 = L.load(rb + L.R_LATCH);
        L.store(rb + L.R_LATCH, (r4 & ~(uint256(type(uint56).max) << off)) | (v << off));
    }

    function _freeze(EventScan memory ev, uint256 rb) internal {
        uint256 ro = L.load(rb + L.R_OPEN);
        L.store(
            rb + L.R_OPEN,
            (ro & ~(uint256(0xffffff) << L.OPEN_TICK_H)) | (uint256(uint24(int24(ev.tickPre))) << L.OPEN_TICK_H)
        );
    }

    function _post(PoolKey calldata key, SwapParams calldata p, uint256 packed) internal {
        uint256 base;
        uint256 ss;
        uint256 lq;
        uint256 g0;
        assembly ("memory-safe") {
            base := tload(T_B)
            ss := tload(T_SS)
            lq := tload(T_L)
            g0 := tload(T_G)
        }
        bool zfo = p.zeroForOne;
        uint256[] memory v = new uint256[](3);
        v[0] = ss;
        v[1] = _feeGrowthSlot(ss, zfo);
        v[2] = _wordSlot(int24(uint24(packed >> L.SLOT0_TICK)), zfo, key.tickSpacing, ss);
        _extsloadBatch(v);
        if (v[1] == g0) return;
        _dispatch(key, p, packed, v, lq, g0, base);
    }

    function _dispatch(
        PoolKey calldata key,
        SwapParams calldata p,
        uint256 packed,
        uint256[] memory v,
        uint256 lq,
        uint256 g0,
        uint256 base
    ) internal {
        bool zfo = p.zeroForOne;
        int24 tick = int24(uint24(packed >> L.SLOT0_TICK));
        int24 tickPost = int24(uint24(v[0] >> L.SLOT0_TICK));
        (int24 tn,) = CreditMath.nextInitialized(tick, zfo, v[2], key.tickSpacing);
        if (zfo ? tickPost >= tn : tickPost < tn) {
            uint256 dG;
            unchecked {
                dG = v[1] - g0;
            }
            Step memory st = Step(
                uint160(packed),
                uint160(v[0]),
                tick,
                tickPost,
                uint128(lq),
                FullMath.mulDivRoundingUp(dG, lq, L.Q128),
                dG
            );
            _creditAll(base, st, zfo, packed);
        } else {
            _slow(key, p, packed, v, lq, g0, base);
        }
    }

    function _feeGrowthSlot(uint256 ss, bool zfo) internal pure returns (uint256) {
        return ss + StateLibrary.FEE_GROWTH_GLOBAL0_OFFSET + (zfo ? 0 : 1);
    }

    function _creditAll(uint256 base, Step memory st, bool zfo, uint256 packed) internal {
        for (uint256 i; i < L.K; i++) {
            if ((packed >> (L.PRE_RACING + i)) & 1 != 0) _creditOne(base, i, st, zfo, packed);
        }
    }

    function _wordSlot(int24 tick, bool zfo, int24 sp, uint256 ss) internal pure returns (uint256 s) {
        int16 wordPos = CreditMath.wordOf(tick, zfo, sp);
        uint256 bitmap = ss + StateLibrary.TICK_BITMAP_OFFSET;
        assembly ("memory-safe") {
            mstore(0, signextend(1, wordPos))
            mstore(0x20, bitmap)
            s := keccak256(0, 0x40)
        }
    }

    function _creditOne(uint256 base, uint256 i, Step memory st, bool zfo, uint256 packed) internal {
        uint256 rb = L.race(base, i);
        (StepCredit memory c, uint256 real) = _shares(base, i, st, zfo, (packed >> (L.PRE_SCALED + i)) & 1 != 0);
        uint256 j = zfo ? 0 : 1;
        bool twinOn = (packed >> (L.PRE_TWIN_OFF + i)) & 1 == 0;
        if (!twinOn || c.thin) {
            _addStep(rb, j, c.capped > real ? c.capped - real : 0, real);
            _leftOut(rb, j, c.trade, real, twinOn ? L.F_THIN : 0);
            return;
        }
        unchecked {
            if (c.growth[0] != 0) _addCr(rb + L.R_TG + 2 * j, c.growth[0]);
            if (c.growth[1] != 0) _addCr(rb + L.R_TG + 2 * j + 1, c.growth[1]);
        }
        _addStep(rb, j, c.cons, real);
        if (c.excess != 0) _leftOut(rb, j, 0, c.excess, L.F_CLIPPED);
    }

    struct SeatRead {
        uint256 lr;
        uint256 hot;
        uint256 num;
        uint256 den;
    }

    function _shares(uint256 base, uint256 i, Step memory st, bool zfo, bool scaled)
        internal
        view
        returns (StepCredit memory c, uint256 real)
    {
        SeatRead memory f = _seatRead(base, i, st.tA, scaled);
        uint256 lr = f.lr;
        if (f.num != f.den) {
            lr = FullMath.mulDiv(f.lr, f.den, f.num);
            st = CreditMath.atOpening(st, f.lr, lr);
        }
        CreditMath.twinStep(st, CreditMath.ranges(f.hot), lr, zfo, c);
        real = FullMath.mulDiv(st.g, lr, L.Q128);
        if (c.excess > real) c.excess = real;
        if (st.liq <= lr && c.cons < real - c.excess) c.cons = real - c.excess;
    }

    function _seatRead(uint256 base, uint256 i, int24 tick, bool scaled) internal view returns (SeatRead memory f) {
        uint256 sb = L.seat(base, i);
        uint256 live;
        assembly ("memory-safe") {
            live := tload(add(T_SEAT, i))
        }
        f.lr = M.inRange(L.load(sb + L.S_SNAP), live, uint8(L.load(sb) >> L.S0_POSITIONS), tick);
        f.hot = L.load(L.race(base, i) + L.R_HOT);
        (f.num, f.den) = scaled ? (M.sum(live), M.sum(L.load(sb + L.S_LIVE))) : (1, 1);
    }

    function _addCr(uint256 x, uint256 d) internal {
        unchecked {
            L.store(x, L.load(x) + d);
        }
    }

    function _addStep(uint256 rb, uint256 j, uint256 cons, uint256 real) internal {
        uint256 x = rb + L.R_CR + j;
        uint256 w = L.load(x);
        uint256 c = uint128(w) + cons;
        uint256 r = (w >> 128) + real;
        L.store(x, ((r > L.M128 ? L.M128 : r) << 128) | (c > L.M128 ? L.M128 : c));
        if (c > L.M128 || r > L.M128) L.flag(rb, L.F_VOID);
    }

    function _slow(
        PoolKey calldata key,
        SwapParams calldata p,
        uint256 packed,
        uint256[] memory v,
        uint256 lq,
        uint256 g0,
        uint256 base
    ) internal {
        ReplayIn memory w;
        uint256 ss;
        assembly ("memory-safe") {
            ss := tload(T_SS)
        }
        w.stateSlot = ss;
        w.packed = packed;
        w.slot0Post = v[0];
        w.liquidityPre = lq;
        unchecked {
            w.feeGrowthDelta = v[1] - g0;
        }
        w.amountSpecified = p.amountSpecified;
        w.sqrtPriceLimit = p.sqrtPriceLimitX96;
        w.tickSpacing = uint24(key.tickSpacing);
        w.zeroForOne = p.zeroForOne;
        w.feeGrowthGlobal = v[1];
        uint256 credit = uint8(packed >> L.PRE_RACING);
        for (uint256 i; i < L.K; i++) {
            if ((credit >> i) & 1 == 0) continue;
            uint256 sb = L.seat(base, i);
            uint256 live;
            assembly ("memory-safe") {
                live := tload(add(T_SEAT, i))
            }
            w.seats[i].ticks = L.load(sb + L.S_SNAP);
            w.seats[i].positions = uint8(L.load(sb) >> L.S0_POSITIONS);
            w.seats[i].live = live;
            w.seats[i].hot = L.load(L.race(base, i) + L.R_HOT);
            if ((packed >> (L.PRE_SCALED + i)) & 1 != 0) w.seats[i].scaleDen = M.sum(L.load(sb + L.S_LIVE));
            uint256 in0;
            uint256 in1;
            assembly ("memory-safe") {
                in0 := tload(add(T_IN, shl(1, i)))
                in1 := tload(add(T_IN, add(shl(1, i), 1)))
            }
            w.seats[i].insidePre = [in0, in1];
        }
        _apply(w, base, p.zeroForOne ? 0 : 1);
    }

    function _apply(ReplayIn memory w, uint256 base, uint256 j) internal {
        uint256 packed = w.packed;
        try replay.replayCredit(w) returns (ReplayOut memory out) {
            for (uint256 i; i < L.K; i++) {
                if ((packed >> (L.PRE_RACING + i)) & 1 != 0) {
                    _writeSeat(L.race(base, i), out, i, j, (packed >> (L.PRE_TWIN_OFF + i)) & 1 == 0);
                }
            }
        } catch {
            for (uint256 i; i < L.K; i++) {
                if ((packed >> (L.PRE_RACING + i)) & 1 != 0) L.flag(L.race(base, i), L.F_APPROX);
            }
        }
    }

    function _writeSeat(uint256 rb, ReplayOut memory o, uint256 i, uint256 j, bool twinOn) internal {
        SeatCredit memory s = o.seats[i];
        unchecked {
            if (s.growth[0] != 0) _addCr(rb + L.R_TG + 2 * j, s.growth[0]);
            if (s.growth[1] != 0) _addCr(rb + L.R_TG + 2 * j + 1, s.growth[1]);
        }
        _addStep(rb, j, s.cons, s.real + s.excluded);
        uint256 f = ((o.thinSeats >> i) & 1 != 0 && twinOn ? L.F_THIN : 0)
            | ((o.clippedSeats >> i) & 1 != 0 ? L.F_CLIPPED : 0) | (o.exact ? 0 : L.F_APPROX);
        if (s.leftOutTrade != 0 || s.excluded != 0 || f != 0) _leftOut(rb, j, s.leftOutTrade, s.excluded, f);
    }

    function _add120(uint256 w, uint256 j, uint256 v) internal pure returns (uint256) {
        uint256 m = type(uint120).max;
        uint256 x = uint120(w >> (120 * j));
        x = v > m - x ? m : x + v;
        return (w & ~(m << (120 * j))) | (x << (120 * j));
    }

    function _leftOut(uint256 rb, uint256 j, uint256 tw, uint256 xf, uint256 f) internal {
        uint256 r0 = L.load(rb);
        uint256 fl = uint24(r0 >> L.R_FLAGS);
        bool had = fl & L.F_LEFT_OUT != 0;
        uint256 r6 = had ? L.load(rb + L.R_LEFT_CREDIT) : L.ALLOC;
        uint256 r1 = had ? L.load(rb + L.R_EXCLUDED) : L.ALLOC;
        if (tw != 0 || !had) L.store(rb + L.R_LEFT_CREDIT, _add120(r6, j, tw));
        if (xf != 0 || !had) L.store(rb + L.R_EXCLUDED, _add120(r1, j, xf));
        fl |= f | L.F_LEFT_OUT;
        if (xf > type(uint120).max - uint120(r1 >> (120 * j))) fl |= L.F_VOID;
        if (fl != uint24(r0 >> L.R_FLAGS)) L.store(rb, (r0 & ~(uint256(0xffffff) << L.R_FLAGS)) | (fl << L.R_FLAGS));
    }

    /// @notice Raw storage words, for the lens.
    function sloads(bytes32[] calldata slots) external view returns (bytes32[] memory v) {
        v = new bytes32[](slots.length);
        for (uint256 k; k < slots.length; k++) {
            bytes32 s = slots[k];
            bytes32 x;
            assembly ("memory-safe") {
                x := sload(s)
            }
            v[k] = x;
        }
    }

    function _index(address owner, PoolId id) internal {
        uint256 s = L.index(owner);
        if (L.load(s) != 0) revert AlreadySeated();
        L.store(s, uint256(PoolId.unwrap(id)));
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

    function _enrol(PoolKey calldata key, address owner, address source, bool viaPm) internal returns (uint256 seat) {
        _noLock();
        if (source == address(0)) revert BadAdapter();
        PoolId id = key.toId();
        address out;
        uint256[] memory kv;
        (seat, out, kv) = reader.planEnrol(address(this), id, source, owner, positionManager, viaPm);
        for (uint256 k; k < kv.length; k += 2) {
            L.store(kv[k], kv[k + 1]);
        }
        if (out != address(0)) emit Unseated(id, seat, out, 1);
        emit Seated(id, seat, owner, block.number);
    }

    function _unseat(uint256 base, PoolId id, uint256 i, uint256 reason) internal {
        uint256 sb = L.seat(base, i);
        address o = address(uint160(L.load(sb)));
        L.store(L.index(o), 0);
        L.store(sb, 0);
        emit Unseated(id, i, o, reason);
    }

    /// @notice Removes an outside owner whose watched liquidity is zero, closing its race first if that race has ended.
    function evict(address owner) external {
        _noLock();
        (PoolId id, uint256 base, uint256 i, uint256 s0) = L.locate(owner);
        if (i == 0) revert Refused();
        uint256 r0 = L.load(L.race(base, i));
        if ((r0 >> L.R_FLAGS) & L.F_OPEN != 0) {
            if (block.timestamp < uint40(r0 >> L.R_END)) revert RaceOpen();
            RaceLib.close(_ctx(), base, id, i, s0, r0);
        }
        bool viaPm = (s0 >> L.S0_POSM) & 1 != 0;
        if (
            reader.watched(
                id, viaPm ? positionAdapter : adapter, owner, _heldBy(s0), s0, L.load(L.seat(base, i) + L.S_SNAP)
            ) != 0
        ) revert NotSmall();
        _unseat(base, id, i, 2);
    }

    function _ctx() internal view returns (RaceLib.Ctx memory) {
        return RaceLib.Ctx(poolManager, reader, adapter, positionAdapter, positionManager);
    }

    /// @notice The vault's call after a drawn move, valued at `sqrtRef`: opens a race matched to `valueBefore` (the value
    ///         before the move at that price); its first call only records the holding. Reverts while a race runs.
    function recordMove(uint160 sqrtRef, uint256 valueBefore) external {
        if (sqrtRef == 0) revert Refused();
        _noLock();
        RaceLib.touch(_ctx(), msg.sender, sqrtRef, valueBefore);
    }

    /// @notice Anyone's call after an outside owner moved: closes a race past its horizon and opens a race on the move, or
    ///         blinds the running one. For the vault it only closes: its moves are its own `recordMove`.
    function sync(address owner) external {
        _noLock();
        RaceLib.touch(_ctx(), owner, 0, 0);
    }

    /// @notice The vault's commit, refused while its race runs, while the older checkpoint is under 15 minutes old, or with
    ///         the block's opening tick over 60 ticks from the mean since it: arms the lapse race that the first swap at
    ///         or after `lapseBlock` opens against the committed offsets, centred on that mean.
    function arm(int24 lowerOffset, int24 upperOffset, bool full, uint256 lapseBlock) external {
        if (lapseBlock <= block.number) revert Refused();
        _noLock();
        RaceLib.arm(_ctx(), msg.sender, lowerOffset, upperOffset, full, lapseBlock);
    }

    /// @notice The vault's call from its lapse block: opens the armed lapse race now if no swap opened it first.
    function lapse() external {
        _noLock();
        RaceLib.lapse(_ctx(), msg.sender);
    }

    /// @notice The vault's re-draw: moves its armed lapse block later, to `lapseBlock`, before the armed one is due.
    function rearm(uint256 lapseBlock) external {
        _noLock();
        RaceLib.rearm(msg.sender, lapseBlock);
    }

    /// @notice Closes an owner's race after its horizon and writes its scorecard entry.
    function settle(address owner) external {
        _noLock();
        (PoolId id, uint256 base, uint256 i, uint256 s0) = L.locate(owner);
        uint256 r0 = L.load(L.race(base, i));
        if ((r0 >> L.R_FLAGS) & L.F_OPEN == 0 || block.timestamp < uint40(r0 >> L.R_END)) revert NotDue();
        RaceLib.close(_ctx(), base, id, i, s0, r0);
    }

    function _prime(address who) internal {
        uint256 s = L.series(who);
        if (L.load(s) == 0) L.store(s, L.ALLOC);
        s = L.card(who);
        if (L.load(s) == 0) L.store(s, L.ALLOC);
    }
}
