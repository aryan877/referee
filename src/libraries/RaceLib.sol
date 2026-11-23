// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Layout as L} from "./Layout.sol";
import {RangeMath as M} from "./RangeMath.sol";
import {ScoreLib} from "./ScoreLib.sol";
import {RefereeReader} from "../RefereeReader.sol";
import {IRefereeAdapter} from "../interfaces/IRefereeAdapter.sol";
import {Snap, CloseIn, CloseOut} from "../types/RefereeTypes.sol";

library RaceLib {
    using StateLibrary for IPoolManager;

    error NotVault();
    error RaceOpen();
    error Armed();
    error AnchorFar();
    error AnchorYoung();
    error Refused();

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

    uint256 internal constant SAME = 0;
    uint256 internal constant MOVE = 1;
    uint256 internal constant FIRST = 2;

    struct Ctx {
        IPoolManager pm;
        RefereeReader rd;
        address adapter;
        address positionAdapter;
        address positionManager;
    }

    struct Touch {
        Ctx x;
        uint160 ref;
        uint256 vPre;
        PoolId id;
        uint256 base;
        uint256 i;
        uint256 sb;
        uint256 rb;
        uint256 h;
        uint256 s0;
        uint256 s1;
        uint256 s5;
        uint256 lNow;
        uint160 sqrtNow;
        int24 tickNow;
    }

    struct OpenRace {
        uint256 cfg;
        uint256 ticks;
        uint256 ls;
        uint256 nT;
        uint256 fl;
        uint256 realV;
        uint256 f0;
        uint256 f1;
        uint256 tl;
        uint256 end;
        uint256 ms;
        uint256 start;
        uint160 price;
        uint256 gap;
        int24 centre;
    }

    /// @notice An owner's touch: closes a race past its horizon, then opens a race on a move. A running race keeps its
    ///         snapshot: an outside owner's move goes BLIND there, and the vault cannot move in one. `ref` is the vault's move
    ///         price; a touch without it on the vault only closes. An outside owner's race opens only if its adapter accepts
    ///         it and its new holding's liquidity is at least 2% of the active liquidity at the block's opening tick.
    function touch(Ctx memory x, address owner, uint160 ref, uint256 vPre) external {
        Touch memory t;
        (t.x, t.ref, t.vPre) = (x, ref, vPre);
        (t.id, t.base, t.i, t.s0) = L.locate(owner);
        if (ref != 0 && t.i != 0) revert NotVault();
        t.sb = L.seat(t.base, t.i);
        t.rb = L.race(t.base, t.i);
        uint256 r0 = L.load(t.rb);
        if ((r0 >> L.R_FLAGS) & L.F_OPEN != 0 && block.timestamp >= uint40(r0 >> L.R_END)) {
            _close(x, t.base, t.id, t.i, t.s0, r0);
            r0 = L.load(t.rb);
        }
        if (ref == 0 && t.i == 0) return;
        bool open = (r0 >> L.R_FLAGS) & L.F_OPEN != 0;
        if (open && ref != 0) revert RaceOpen();
        bool posm = (t.s0 >> L.S0_POSM) & 1 != 0;
        address src = t.i == 0 ? owner : posm ? x.positionAdapter : x.adapter;
        Snap memory sn = x.rd.snapshot(t.id, src, owner, posm ? x.positionManager : owner);
        t.s1 = L.load(t.sb + L.S_SNAP);
        t.s5 = L.load(t.sb + L.S_LIVE);
        uint256 kind = ref != 0 ? (t.s1 == 0 ? FIRST : MOVE) : _classify(t.s0, t.s1, t.s5, sn);
        if (open) {
            if (kind == MOVE) L.flag(t.rb, L.F_BLIND);
            return;
        }
        t.h = L.load(t.base);
        if (ref != 0) t.h &= ~(uint256(1) << L.H_ARM);
        (t.sqrtNow, t.tickNow,,) = x.pm.getSlot0(t.id);
        t.lNow = x.pm.getLiquidity(t.id);
        if (kind == MOVE) {
            if (t.i != 0) _floor(t, src, owner, sn);
            _open(t, sn);
        }
        uint256 s0n = _seatWord(t.s0, sn);
        if (s0n != t.s0) L.store(t.sb, s0n);
        _writeSnap(t.sb, sn, kind);
        L.store(t.base, t.h);
    }

    function _floor(Touch memory t, address src, address owner, Snap memory sn) internal view {
        uint256 ring = L.load(t.base + L.O_RING + uint8(t.h >> L.H_RING));
        int24 sp = int24(uint24(L.load(t.base + L.O_CFG) >> L.CFG_SPACING));
        if (!IRefereeAdapter(src).accepts(owner) || t.x.rd.sizeAt(t.id, t.h, ring, sp, sn.live) < L.MIN_SHARE) {
            revert Refused();
        }
    }

    function _extras(Snap memory sn) internal pure returns (uint256 e0, uint256 e1) {
        e0 = sn.i0 + sn.f0 * sn.kept / 1e6;
        e1 = sn.i1 + sn.f1 * sn.kept / 1e6;
    }

    function _seatWord(uint256 s0, Snap memory sn) internal pure returns (uint256) {
        return (s0 & ~(uint256(0xff) << L.S0_POSITIONS) & ~(uint256(0xffffff) << L.S0_KEPT)) | (sn.n << L.S0_POSITIONS)
            | (sn.kept << L.S0_KEPT);
    }

    function _writeSnap(uint256 sb, Snap memory sn, uint256 kind) internal {
        (uint256 e0, uint256 e1) = _extras(sn);
        L.store(sb + L.S_SNAP, sn.ticks | (sn.salts << L.SNAP_SALTS) | (L.hashLive(sn.live) << L.SNAP_HASH));
        L.store(sb + L.S_IDLE, M.packIdle(e0, e1));
        L.store(sb + L.S_LIVE, sn.live);
        uint256 s4 = L.load(sb + L.S_SEASON);
        if (kind != SAME) {
            s4 = (s4 & ~(L.M40 << L.SEASON_SINCE))
                | ((kind == MOVE ? uint256(uint40(block.timestamp)) : L.M40) << L.SEASON_SINCE);
        }
        L.store(sb + L.S_SEASON, (s4 & ~(L.M40 << L.SEASON_TOUCH)) | (uint256(uint40(block.number)) << L.SEASON_TOUCH));
    }

    function _classify(uint256 s0, uint256 s1, uint256 s5, Snap memory sn) internal pure returns (uint256) {
        uint256 n0 = uint8(s0 >> L.S0_POSITIONS);
        if (n0 == 0) return sn.n != 0 ? FIRST : SAME;
        if (sn.n != n0 || uint96(s1) != sn.ticks || uint96(s1 >> L.SNAP_SALTS) != sn.salts) return MOVE;
        if (sn.live == s5) return SAME;
        return M.proportional(s5, sn.live, n0) ? SAME : MOVE;
    }

    function _open(Touch memory t, Snap memory sn) internal {
        OpenRace memory o;
        o.cfg = L.load(t.base + L.O_CFG);
        o.start = block.timestamp;
        _twinSet(t, uint32(o.cfg), o);
        o.price = _openPrice(t);
        o.centre = TickMath.getTickAtSqrtPrice(o.price);
        if (t.i != 0) o.fl |= L.F_UNPAID;
        (uint256 e0, uint256 e1) = _extras(sn);
        if (t.vPre == 0) {
            _match(o, [sn.ticks, sn.live, sn.n, e0, e1]);
        } else {
            uint256 v = M.valueAt(o.price, sn.ticks, sn.live, sn.n, e0, e1);
            _match(o, [0, 0, 0, 0, v > t.vPre ? v : t.vPre]);
        }
        _write(t, o, sn.ticks, sn.live, sn.n);
    }

    function _match(OpenRace memory o, uint256[5] memory h) internal pure {
        o.realV = M.valueAt(o.price, h[0], h[1], h[2], h[3], h[4]);
        uint256 unitV = M.valueAt(o.price, o.ticks, o.ls, o.nT, 0, 0);
        bool capped = unitV == 0;
        if (!capped) {
            bool c0;
            bool c1;
            (o.f0, c0) = _scaleL(uint128(o.ls), o.realV, unitV);
            (o.f1, c1) = _scaleL(o.ls >> 128, o.realV, unitV);
            capped = c0 || c1;
        }
        if (capped || o.realV == 0) o.fl |= L.F_UNSEASONED;
    }

    function _scaleL(uint256 l, uint256 num, uint256 den) private pure returns (uint256, bool) {
        if (l == 0) return (0, false);
        if (num / den >= type(uint128).max / l) return (M.enc(type(uint128).max), true);
        return (M.enc(FullMath.mulDiv(l, num, den)), false);
    }

    function _write(Touch memory t, OpenRace memory o, uint256 myTicks, uint256 myLive, uint256 myN) internal {
        uint256 hz = uint32(o.cfg);
        o.tl = M.dec(o.f0) | (M.dec(o.f1) << 128);
        o.end = o.start + hz;
        o.ms = o.end - uint32(o.cfg >> L.CFG_MARK);
        o.fl |= L.F_OPEN | (hz > L.LONG_WINDOW ? 0 : L.F_LL);
        L.store(
            t.rb,
            L.ALLOC | o.start | (o.end << L.R_END) | (o.ms << L.R_MARK_START) | (o.fl << L.R_FLAGS)
                | (o.nT << L.R_TWIN_COUNT) | (o.ticks << L.R_TWIN_TICKS)
        );
        L.store(t.rb + L.R_HOT, o.ticks | (o.f0 << L.HOT_L0) | (o.f1 << L.HOT_L1));
        for (uint256 k; k < 4; k++) {
            L.store(t.rb + L.R_TG + k, 1);
        }
        L.store(t.rb + L.R_CR, 1);
        L.store(t.rb + L.R_CR + 1, 1);
        L.store(t.rb + L.R_LATCH, L.ALLOC | (uint256(uint24(o.centre)) << L.R_CENTRE));
        L.store(t.rb + L.R_OPEN, _ropen(t, o, M.inRange(myTicks, myLive, myN, t.tickNow)));
        _race(t);
        emit RaceOpened(t.id, address(uint160(t.s0)), t.i, o.fl, o.end, uint128(o.tl), o.tl >> 128, o.realV);
    }

    function _ropen(Touch memory t, OpenRace memory o, uint256 mine) internal view returns (uint256 ro) {
        uint256 tIn = M.inRange(o.ticks, o.tl, o.nT, t.tickNow);
        uint256 tot = (t.lNow > mine ? t.lNow - mine : 0) + tIn;
        ro = L.ALLOC | (o.realV > type(uint128).max ? type(uint128).max : o.realV)
            | ((tot == 0 ? 0 : tIn * 1e6 / tot) << L.OPEN_SHARE) | ((o.gap > 0x7fffff ? 0x7fffff : o.gap) << L.OPEN_GAP);
        if (o.fl & L.F_LL == 0) return ro;
        ro |= _cumNow(t.h, t.tickNow) << L.OPEN_LONG_CUM;
    }

    function _cumNow(uint256 h, int24 tick) internal view returns (uint256) {
        unchecked {
            return uint56(
                uint256(
                    int256(int56(uint56(h >> L.H_CUM)))
                        + int256(tick) * (int256(block.timestamp) - int256(uint256(uint40(h))))
                )
            );
        }
    }

    function _race(Touch memory t) internal view {
        uint256 h = t.h | (uint256(1) << (L.H_RACING + t.i)) | (uint256(1) << (L.H_OPEN + t.i));
        uint256 first = L.pending(L.load(t.rb));
        if (first < uint40(h >> L.H_NEXT)) h = (h & ~(L.M40 << L.H_NEXT)) | (first << L.H_NEXT);
        t.h = h;
    }

    function _twinSet(Touch memory t, uint256 hz, OpenRace memory o) internal view {
        uint256 n0 = uint8(t.s0 >> L.S0_POSITIONS);
        (o.ticks, o.ls, o.nT) = (uint96(t.s1), t.s5, n0);
        if (n0 == 0 || block.timestamp < uint256(uint40(L.load(t.sb + L.S_SEASON) >> L.SEASON_SINCE)) + hz) {
            o.fl = L.F_UNSEASONED;
        }
    }

    /// @notice The vault's commit: arms the lapse race of the committed offsets from `lapseBlock` on.
    function arm(Ctx memory x, address owner, int24 lo, int24 hi, bool full, uint256 lapseBlock) external {
        (PoolId id, uint256 base, uint256 i,) = L.locate(owner);
        if (i != 0) revert NotVault();
        uint256 h = L.load(base);
        if ((h >> L.H_ARM) & 1 != 0) revert Armed();
        if ((L.load(L.race(base, 0)) >> L.R_FLAGS) & L.F_OPEN != 0) revert RaceOpen();
        uint256 e = L.load(base + L.O_RING + uint8(h >> L.H_RING));
        int24 ct;
        if (uint40(e) == block.number) ct = int24(uint24(e >> L.RING_TICK));
        else (, ct,,) = x.pm.getSlot0(id);
        _anchor(base, h, ct);
        L.store(
            L.seat(base, 0) + L.S_ARM,
            L.ALLOC | uint256(uint24(lo)) | (uint256(uint24(hi)) << L.ARM_UPPER)
                | ((full ? uint256(1) : 0) << L.ARM_FULL) | (uint256(uint24(ct)) << L.ARM_TICK)
        );
        L.store(base, (h & ~(L.M32 << L.H_LB)) | (uint256(1) << L.H_ARM) | (uint256(uint32(lapseBlock)) << L.H_LB));
    }

    function _anchor(uint256 base, uint256 h, int24 ct) internal view {
        (int24 mean, uint256 age) = _mean(base, h, ct);
        if (age < L.ANCHOR_STEP) revert AnchorYoung();
        int256 d = int256(ct) - mean;
        if (d > L.COMMIT_BAND_TICKS || d < -L.COMMIT_BAND_TICKS) revert AnchorFar();
    }

    function _mean(uint256 base, uint256 h, int24 tick) internal view returns (int24 mean, uint256 age) {
        uint256 older = uint96(L.load(base + L.O_ANCHOR) >> L.ANCHOR_OLDER);
        age = block.timestamp - uint40(older >> L.ANCHOR_TIME);
        mean = ScoreLib.meanTick(uint56(older), _cumNow(h, tick), age);
    }

    /// @notice The vault's call: opens its armed lapse race now when it is due and no swap came first.
    function lapse(Ctx memory x, address owner) external {
        (PoolId id, uint256 base, uint256 i,) = L.locate(owner);
        if (i != 0) revert NotVault();
        uint256 h = L.load(base);
        if ((h >> L.H_ARM) & 1 != 0 && uint32(block.number) >= uint32(h >> L.H_LB)) _openLapse(x, base, id);
    }

    /// @notice The vault's re-draw: moves its armed lapse block later, to `lapseBlock`, while the armed one is not due.
    function rearm(address owner, uint256 lapseBlock) external {
        (, uint256 base, uint256 i,) = L.locate(owner);
        if (i != 0) revert NotVault();
        uint256 h = L.load(base);
        uint256 lb = uint32(h >> L.H_LB);
        if ((h >> L.H_ARM) & 1 == 0 || block.number >= lb || lapseBlock <= lb) revert Refused();
        L.store(base, (h & ~(L.M32 << L.H_LB)) | (uint256(uint32(lapseBlock)) << L.H_LB));
    }

    /// @notice The first swap at or after the lapse block: opens the armed lapse race.
    function openDueLapse(Ctx memory x, PoolId id, uint256 base) external {
        _openLapse(x, base, id);
    }

    function _openLapse(Ctx memory x, uint256 base, PoolId id) internal {
        Touch memory t;
        (t.x, t.id, t.base, t.sb, t.rb) = (x, id, base, L.seat(base, 0), L.race(base, 0));
        t.s0 = L.load(t.sb);
        t.s1 = L.load(t.sb + L.S_SNAP);
        t.h = L.load(base);
        (t.sqrtNow, t.tickNow,,) = x.pm.getSlot0(id);
        t.lNow = x.pm.getLiquidity(id);
        uint256 live = L.load(t.sb + L.S_LIVE);
        OpenRace memory o;
        o.cfg = L.load(base + L.O_CFG);
        o.start = block.timestamp;
        (o.centre,) = _mean(base, t.h, t.tickNow);
        o.price = TickMath.getSqrtPriceAtTick(o.centre);
        o.ticks = _lapseRange(o.centre, L.load(t.sb + L.S_ARM), int24(uint24(o.cfg >> L.CFG_SPACING)));
        (o.ls, o.nT) = (1e18, 1);
        o.fl = L.F_LAPSE;
        unchecked {
            o.gap = uint32(uint32(block.number) - uint32(t.h >> L.H_LB));
        }
        uint256 e = L.load(t.sb + L.S_IDLE);
        uint256 n = uint8(t.s0 >> L.S0_POSITIONS);
        _match(o, [uint256(uint96(t.s1)), live, n, uint128(e), e >> 128]);
        t.h &= ~(uint256(1) << L.H_ARM);
        _write(t, o, uint96(t.s1), live, n);
        L.store(base, t.h);
    }

    function _lapseRange(int24 tick, uint256 a, int24 sp) internal pure returns (uint256) {
        int256 minU = TickMath.minUsableTick(sp);
        int256 maxU = TickMath.maxUsableTick(sp);
        int256 x = minU;
        int256 y = maxU;
        if ((a >> L.ARM_FULL) & 1 == 0) {
            int256 c = M.floorTick(tick, sp);
            x = c + int24(uint24(a));
            y = c + int24(uint24(a >> L.ARM_UPPER));
            if (x < minU) x = minU;
            if (y > maxU) y = maxU;
            if (x >= y) (x, y) = y <= minU + sp ? (minU, minU + sp) : (maxU - sp, maxU);
        }
        return uint256(uint24(int24(x))) | (uint256(uint24(int24(y))) << L.ARM_UPPER);
    }

    function _openPrice(Touch memory t) internal view returns (uint160) {
        return t.ref != 0 ? t.ref : _openAt(t.base, t.h, t.sqrtNow);
    }

    function _openAt(uint256 base, uint256 h, uint160 spot) internal view returns (uint160) {
        uint256 e = L.load(base + L.O_RING + uint8(h >> L.H_RING));
        return uint40(e) == block.number ? uint160(e >> L.RING_SQRT) : spot;
    }

    /// @notice Closes an owner's race past its horizon and writes its scorecard entry and series.
    function close(Ctx memory x, uint256 base, PoolId id, uint256 i, uint256 s0, uint256 r0) external {
        _close(x, base, id, i, s0, r0);
    }

    function _close(Ctx memory x, uint256 base, PoolId id, uint256 i, uint256 s0, uint256 r0) internal {
        uint256 rb = L.race(base, i);
        CloseIn memory c = _closeIn(rb, L.seat(base, i), s0);
        c.latch = L.load(rb + L.R_LATCH);
        c.h = L.load(base);
        uint256 cfg = L.load(base + L.O_CFG);
        c.mw = uint32(cfg >> L.CFG_MARK);
        (, c.tickNow,,) = x.pm.getSlot0(id);
        CloseOut memory o = ScoreLib.close(c);
        address owner = address(uint160(s0));
        _series(owner, o.delta);
        _card(owner, r0, cfg, c.ropen, o, i);
        L.store(rb, (r0 & ~(uint256(0xffffff) << L.R_FLAGS)) | (((o.flags & ~L.F_OPEN) | L.F_CLOSED) << L.R_FLAGS));
        L.store(base, _nextOf(base, c.h & ~(uint256(1) << (L.H_RACING + i)) & ~(uint256(1) << (L.H_OPEN + i))));
        emit RaceClosed(id, owner, i, o.verdict, o.flags, o.trade, o.cons, o.delta);
    }

    function _closeIn(uint256 rb, uint256 sb, uint256 s0) internal view returns (CloseIn memory c) {
        c.r0 = L.load(rb);
        c.rh = L.load(rb + L.R_HOT);
        for (uint256 k; k < 4; k++) {
            c.tg[k] = L.load(rb + L.R_TG + k);
        }
        c.cr0 = L.load(rb + L.R_CR);
        c.cr1 = L.load(rb + L.R_CR + 1);
        c.realL = L.load(sb + L.S_LIVE);
        if ((c.r0 >> L.R_FLAGS) & L.F_LEFT_OUT != 0) {
            (c.thin, c.xf) = (L.load(rb + L.R_LEFT_CREDIT), L.load(rb + L.R_EXCLUDED));
        }
        c.ropen = L.load(rb + L.R_OPEN);
        c.s0 = s0;
        c.s1 = L.load(sb + L.S_SNAP);
        c.s2 = L.load(sb + L.S_IDLE);
    }

    function _card(address owner, uint256 r0, uint256 cfg, uint256 ropen, CloseOut memory o, uint256 i) internal {
        uint256 cb = L.card(owner);
        uint256 n = uint64(L.load(cb));
        uint256 at = cb + 1 + 3 * n;
        uint256 a = uint256(uint40(r0)) | (uint256(uint40(r0 >> L.R_END)) << L.CARD_END)
            | (uint256(uint32(cfg)) << L.CARD_HORIZON);
        a |= (o.verdict << L.CARD_VERDICT) | ((o.flags & 0xffffff) << L.CARD_FLAGS)
            | (uint256(uint24(ropen >> L.OPEN_SHARE)) << L.CARD_SHARE);
        a |= (uint256(uint24(int24(o.markTick))) << L.CARD_MARK_TICK)
            | (uint256(uint24(int24(o.tickAtH))) << L.CARD_TICK_H) | (i << L.CARD_SEAT)
            | (((ropen >> L.OPEN_GAP) & 0x7fffff) << L.CARD_GAP);
        L.store(at, a);
        L.store(at + 1, uint256(uint128(int128(o.trade))) | (uint256(uint128(int128(o.cons))) << 128));
        L.store(at + 2, o.realV);
        L.store(cb, L.ALLOC | (n + 1));
    }

    function _series(address who, int256 d) internal {
        uint256 s = L.series(who);
        uint256 v = L.load(s);
        int256 cum = int256(int120(uint120(v))) + d;
        int256 mk = int256(int120(uint120(v >> 120)));
        if (cum > mk) mk = cum;
        L.store(s, L.ALLOC | uint256(uint120(int120(cum))) | (uint256(uint120(int120(mk))) << 120));
    }

    function _nextOf(uint256 base, uint256 h) internal view returns (uint256) {
        uint256 open = uint8(h >> L.H_OPEN);
        uint256 next = L.M40;
        for (uint256 i; i < L.K; i++) {
            if ((open >> i) & 1 == 0) continue;
            uint256 e = L.pending(L.load(L.race(base, i)));
            if (e < next) next = e;
        }
        return (h & ~(L.M40 << L.H_NEXT)) | (next << L.H_NEXT);
    }
}
