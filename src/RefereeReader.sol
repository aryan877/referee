// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickBitmap} from "@uniswap/v4-core/src/libraries/TickBitmap.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {IRefereeSource} from "./interfaces/IRefereeSource.sol";
import {IRefereeAdapter} from "./interfaces/IRefereeAdapter.sol";
import {RangeMath as M} from "./libraries/RangeMath.sol";
import {IRefereeHook} from "./interfaces/IRefereeHook.sol";
import {Layout as L} from "./libraries/Layout.sol";
import {Snap} from "./types/RefereeTypes.sol";

contract RefereeReader {
    using StateLibrary for IPoolManager;

    error Refused();
    error NoPool();
    error AlreadySeated();
    error SeatsFull();

    IPoolManager public immutable poolManager;

    constructor(IPoolManager pm) {
        poolManager = pm;
    }

    /// @notice The owner's positions, liquidity, uncollected fees, idle and kept share, read through `source`, whose
    ///         positions must be held in the PoolManager by `pmOwner`.
    function snapshot(PoolId id, address source, address owner, address pmOwner)
        external
        view
        returns (Snap memory sn)
    {
        return _snapshot(id, source, owner, pmOwner);
    }

    /// @notice A holding's liquidity, wherever its ranges sit, in pips of the active liquidity at the block's opening tick
    ///         (the current tick when no swap has opened the block), rebuilt across at most eight initialized ticks.
    function sizeAt(PoolId id, uint256 header, uint256 ring, int24 spacing, uint256 live)
        external
        view
        returns (uint256)
    {
        (, uint256 active) = _openActive(id, header, ring, spacing);
        return active == 0 ? 0 : M.sum(live) * 1e6 / active;
    }

    /// @notice The writes that watch `owner` through `source` in slot 1 or 2 of the referee's
    ///         pool, displacing the smallest race-free outside owner if `owner` holds over twice its share, both
    ///         measured at the block's opening tick (active liquidity there rebuilt across at most eight initialized
    ///         ticks); reverts on any refusal. With `viaPm` the owner's positions are held by `posm`, the PositionManager.
    function planEnrol(address hook, PoolId id, address source, address owner, address posm, bool viaPm)
        external
        view
        returns (uint256 seat, address out, uint256[] memory kv)
    {
        Plan memory p = Plan(L.base(PoolId.unwrap(id)), id, 0, address(0), owner, posm, viaPm);
        EnrolRead memory e = _read(hook, p.base, owner);
        if (e.header == 0) revert NoPool();
        if (e.seatIndex != 0) revert AlreadySeated();
        if (!IRefereeAdapter(source).accepts(owner)) revert Refused();
        Snap memory sn = _snapshot(id, source, owner, viaPm ? posm : owner);
        if (sn.n == 0 || uint128(sn.live) == 0 || (sn.n > 1 && sn.live >> 128 == 0)) revert Refused();
        _pick(p, e, _share(id, e, sn));
        return (p.seat, p.out, _enrolWrites(p, sn, e));
    }

    function _share(PoolId id, EnrolRead memory e, Snap memory sn) private view returns (uint256 share) {
        (e.openTick, e.active) = _openActive(id, e.header, e.ring, int24(uint24(e.config >> L.CFG_SPACING)));
        share = e.active == 0 ? 0 : M.inRange(sn.ticks, sn.live, sn.n, e.openTick) * 1e6 / e.active;
        if (share < L.MIN_SHARE) revert Refused();
    }

    function _openActive(PoolId id, uint256 header, uint256 ring, int24 sp)
        private
        view
        returns (int24 openTick, uint256 active)
    {
        (, int24 tick,,) = poolManager.getSlot0(id);
        active = poolManager.getLiquidity(id);
        openTick = uint40(ring) == block.number ? int24(uint24(header >> L.H_OBSTICK)) : tick;
        if (openTick != tick) active = _liqAt(id, tick, openTick, active, sp);
    }

    struct TickWalk {
        int256 first;
        int256 last;
        int256 liquidity;
        uint256 seen;
    }

    function _liqAt(PoolId id, int24 from, int24 to, uint256 liq, int24 sp) private view returns (uint256) {
        bool up = to > from;
        TickWalk memory w = TickWalk(
            int256(TickBitmap.compress(up ? from : to, sp)) + 1, TickBitmap.compress(up ? to : from, sp), int256(liq), 0
        );
        if ((w.last >> 8) - (w.first >> 8) >= 4) revert Refused();
        for (int256 wp = w.first >> 8; wp <= w.last >> 8; wp++) {
            _scan(id, wp, w, sp, up);
        }
        return w.liquidity < 0 ? 0 : uint256(w.liquidity);
    }

    function _scan(PoolId id, int256 wp, TickWalk memory w, int24 sp, bool up) private view {
        uint256 word = poolManager.getTickBitmap(id, int16(wp));
        for (uint256 b; b < 256 && word != 0; b++) {
            int256 c = wp * 256 + int256(b);
            if ((word >> b) & 1 == 0 || c < w.first || c > w.last) continue;
            if (++w.seen > 8) revert Refused();
            (, int128 net) = poolManager.getTickLiquidity(id, int24(c * sp));
            w.liquidity += up ? int256(net) : -int256(net);
        }
    }

    /// @notice Liquidity of an owner's positions as its source reports them, else of its watched positions.
    function watched(PoolId id, address source, address owner, address pmOwner, uint256 s0, uint256 s1)
        external
        view
        returns (uint256 live)
    {
        try this.snapshot(id, source, owner, pmOwner) returns (Snap memory sn) {
            return sn.live;
        } catch {}
        return _liveOf(id, pmOwner, s0, s1);
    }

    function _liveOf(PoolId id, address pmOwner, uint256 s0, uint256 s1) private view returns (uint256 live) {
        for (uint256 k; k < uint8(s0 >> L.S0_POSITIONS); k++) {
            (uint128 l,,) = poolManager.getPositionInfo(
                id, pmOwner, M.lo(s1, k), M.hi(s1, k), bytes32(uint256(uint48(s1 >> (96 + 48 * k))))
            );
            live |= uint256(l) << (128 * k);
        }
    }

    function _read(address hook, uint256 base, address owner) private view returns (EnrolRead memory e) {
        bytes32[] memory s = new bytes32[](9);
        s[0] = bytes32(base);
        s[1] = bytes32(L.index(owner));
        s[2] = bytes32(L.series(owner));
        s[3] = bytes32(L.card(owner));
        s[4] = bytes32(L.seat(base, 1));
        s[5] = bytes32(L.seat(base, 1) + L.S_SNAP);
        s[6] = bytes32(L.seat(base, 2));
        s[7] = bytes32(L.seat(base, 2) + L.S_SNAP);
        s[8] = bytes32(L.race(base, 1));
        bytes32[] memory v = IRefereeHook(hook).extsload(s);
        s = new bytes32[](3);
        s[0] = bytes32(base + L.O_RING + uint8(uint256(v[0]) >> L.H_RING));
        s[1] = bytes32(L.race(base, 2));
        s[2] = bytes32(base + L.O_CFG);
        bytes32[] memory u = IRefereeHook(hook).extsload(s);
        (e.header, e.seatIndex, e.series, e.card) = (uint256(v[0]), uint256(v[1]), uint256(v[2]), uint256(v[3]));
        e.seats = [uint256(v[4]), uint256(v[6])];
        e.snaps = [uint256(v[5]), uint256(v[7])];
        e.races = [uint256(v[8]), uint256(u[1])];
        (e.ring, e.config) = (uint256(u[0]), uint256(u[2]));
    }

    function _pick(Plan memory p, EnrolRead memory e, uint256 share) private view {
        uint256 low = type(uint256).max;
        for (uint256 i = 1; i < L.K; i++) {
            uint256 s0 = e.seats[i - 1];
            if (s0 == 0) {
                p.seat = i;
                return;
            }
            if ((e.races[i - 1] >> L.R_FLAGS) & L.F_OPEN != 0) continue;
            uint256 sh = _held(p, s0, e.snaps[i - 1], e.openTick) * 1e6 / e.active;
            if (sh < low) (p.seat, low) = (i, sh);
        }
        if (p.seat == 0 || share <= 2 * low) revert SeatsFull();
        p.out = address(uint160(e.seats[p.seat - 1]));
    }

    function _held(Plan memory p, uint256 s0, uint256 s1, int24 tick) private view returns (uint256) {
        address pmOwner = (s0 >> L.S0_POSM) & 1 != 0 ? p.posm : address(uint160(s0));
        return M.inRange(s1, _liveOf(p.id, pmOwner, s0, s1), uint8(s0 >> L.S0_POSITIONS), tick);
    }

    struct EnrolRead {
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

    struct Plan {
        uint256 base;
        PoolId id;
        uint256 seat;
        address out;
        address owner;
        address posm;
        bool viaPm;
    }

    function _enrolWrites(Plan memory p, Snap memory sn, EnrolRead memory e)
        private
        view
        returns (uint256[] memory kv)
    {
        uint256 writes = 6 + (p.out != address(0) ? 1 : 0) + (e.series == 0 ? 1 : 0) + (e.card == 0 ? 1 : 0);
        kv = new uint256[](2 * writes);
        uint256 n;
        uint256 sb = L.seat(p.base, p.seat);
        if (p.out != address(0)) n = _put(kv, n, L.index(p.out), 0);
        n = _put(kv, n, L.index(p.owner), uint256(PoolId.unwrap(p.id)));
        uint256 s0 = uint256(uint160(p.owner)) | ((p.viaPm ? uint256(1) : 0) << L.S0_POSM) | (sn.n << L.S0_POSITIONS)
            | (sn.kept << L.S0_KEPT) | (uint256(uint40(block.number)) << L.S0_ENROL);
        n = _put(kv, n, sb, s0);
        n = _put(
            kv,
            n,
            sb + L.S_SEASON,
            L.ALLOC | (L.M40 << L.SEASON_SINCE) | (uint256(uint40(block.number)) << L.SEASON_TOUCH)
        );
        n = _put(kv, n, sb + L.S_SNAP, L.positionsWord(sn.ticks, sn.salts, sn.live));
        n = _put(kv, n, sb + L.S_IDLE, M.packIdle(sn.i0 + sn.f0 * sn.kept / 1e6, sn.i1 + sn.f1 * sn.kept / 1e6));
        n = _put(kv, n, sb + L.S_LIVE, sn.live);
        if (e.series == 0) n = _put(kv, n, L.series(p.owner), L.ALLOC);
        if (e.card == 0) _put(kv, n, L.card(p.owner), L.ALLOC);
    }

    function _put(uint256[] memory kv, uint256 n, uint256 k, uint256 v) private pure returns (uint256) {
        kv[n] = k;
        kv[n + 1] = v;
        return n + 2;
    }

    function _snapshot(PoolId id, address source, address owner, address pmOwner)
        private
        view
        returns (Snap memory sn)
    {
        IRefereeSource src = IRefereeSource(source);
        (address heldBy, IRefereeSource.PositionRef[] memory refs) = src.positions(owner);
        uint256 n = refs.length;
        if (heldBy != pmOwner || n > 2) revert Refused();
        if (
            n == 2 && refs[0].tickLower == refs[1].tickLower && refs[0].tickUpper == refs[1].tickUpper
                && refs[0].salt == refs[1].salt
        ) revert Refused();
        (sn.i0, sn.i1) = src.idle(owner);
        if (sn.i0 > type(uint128).max || sn.i1 > type(uint128).max) revert Refused();
        sn.kept = src.keptPips(owner);
        if (sn.kept > 1e6) revert Refused();
        sn.n = n;
        for (uint256 k; k < n; k++) {
            _addPosition(id, pmOwner, refs[k], k, sn);
        }
        if (sn.f0 > type(uint128).max || sn.f1 > type(uint128).max) revert Refused();
    }

    function _addPosition(PoolId id, address pmOwner, IRefereeSource.PositionRef memory r, uint256 k, Snap memory sn)
        private
        view
    {
        if (uint256(r.salt) > type(uint48).max || r.tickLower >= r.tickUpper) revert Refused();
        sn.ticks |= (uint256(uint24(r.tickLower)) | (uint256(uint24(r.tickUpper)) << 24)) << (48 * k);
        sn.salts |= uint256(r.salt) << (48 * k);
        (uint128 lk, uint256 fg0, uint256 fg1) =
            poolManager.getPositionInfo(id, pmOwner, r.tickLower, r.tickUpper, r.salt);
        sn.live |= uint256(lk) << (128 * k);
        if (lk == 0) return;
        (uint256 g0, uint256 g1) = poolManager.getFeeGrowthInside(id, r.tickLower, r.tickUpper);
        unchecked {
            sn.f0 += FullMath.mulDiv(g0 - fg0, lk, L.Q128);
            sn.f1 += FullMath.mulDiv(g1 - fg1, lk, L.Q128);
        }
    }
}
