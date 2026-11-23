// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IRefereeHook} from "./interfaces/IRefereeHook.sol";
import {DrawLib as D} from "./libraries/DrawLib.sol";
import {Layout as L} from "./libraries/Layout.sol";
import {RangeMath as M} from "./libraries/RangeMath.sol";

interface IVaultView {
    struct Pos {
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
    }

    struct Commit {
        uint40 at;
        uint32 nonce;
        int24 lowerOffset;
        int24 upperOffset;
        uint8 state;
        bool full;
    }

    function poolId() external view returns (PoolId);
    function poolKey() external view returns (PoolKey memory);
    function hook() external view returns (address);
    function commitment() external view returns (Commit memory);
    function idle0() external view returns (uint128);
    function idle1() external view returns (uint128);
    function position(uint256 k) external view returns (Pos memory);
    function maxStep() external view returns (int24);
    function spanLo() external view returns (int24);
    function spanHi() external view returns (int24);
}

contract VaultPlanner {
    using StateLibrary for IPoolManager;

    struct Move {
        uint256 nStar;
        uint160 sRef;
        uint256 vPre;
        bool ok;
        bool bid;
        int24 refTick;
        int24 tickLower;
        int24 tickUpper;
    }

    struct Held {
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
        bytes32 salt;
    }

    uint256 internal constant PIPS = 1e6;
    uint256 internal constant SIDE_DUST = 1e6;
    uint256 internal constant MAX_GUARD_PIPS = 6000;

    IPoolManager public immutable poolManager;

    constructor(IPoolManager pm) {
        poolManager = pm;
    }

    /// @notice A one-sided range beside the price for the larger remainder by value at spot: token0 above the higher of
    ///         spot and the reference, token1 below the lower, half the base range's width; empty when the remainder is dust.
    function side(
        int24 spacing,
        int24 tick,
        int24 ref,
        int24 tickLower,
        int24 tickUpper,
        uint256 r0,
        uint256 r1,
        uint128 lBase
    ) external pure returns (int24 lo, int24 hi, uint128 l) {
        int24 w = M.floorTick((tickUpper - tickLower) / 2, spacing);
        if (w < spacing) w = spacing;
        if (r0 > SIDE_DUST && (r1 <= SIDE_DUST || M.value1(r0, 0, TickMath.getSqrtPriceAtTick(tick)) >= r1)) {
            lo = M.floorTick(tick > ref ? tick : ref, spacing) + spacing;
            int24 cap = TickMath.maxUsableTick(spacing);
            hi = lo + w > cap ? cap : lo + w;
            if (lo >= hi) return (0, 0, 0);
            l = LiquidityAmounts.getLiquidityForAmount0(
                TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), r0
            );
        } else if (r1 > SIDE_DUST) {
            hi = M.floorTick(tick < ref ? tick : ref, spacing);
            int24 floor_ = TickMath.minUsableTick(spacing);
            lo = hi - w < floor_ ? floor_ : hi - w;
            if (lo >= hi) return (0, 0, 0);
            l = LiquidityAmounts.getLiquidityForAmount1(
                TickMath.getSqrtPriceAtTick(lo), TickMath.getSqrtPriceAtTick(hi), r1
            );
        }
        if (uint256(l) * PIPS <= lBase) return (0, 0, 0);
    }

    function _range(uint160 sqrtP, int24 lo, int24 hi, bool full, int24 sp) internal pure returns (int24, int24) {
        int24 minU = TickMath.minUsableTick(sp);
        int24 maxU = TickMath.maxUsableTick(sp);
        if (full) return (minU, maxU);
        int256 c = M.floorTick(TickMath.getTickAtSqrtPrice(sqrtP), sp);
        return _clamp(c + lo, c + hi, minU, maxU, sp);
    }

    function _clamp(int256 x, int256 y, int24 minU, int24 maxU, int24 sp) internal pure returns (int24, int24) {
        if (x < minU) x = minU;
        if (y > maxU) y = maxU;
        if (x >= y) {
            if (y <= minU + sp) (x, y) = (minU, minU + sp);
            else (x, y) = (maxU - sp, maxU);
        }
        return (int24(x), int24(y));
    }

    /// @notice Whether `vault` has a commit, whether its window is open, its drawn block and the block from which it
    ///         lapses.
    function window(address vault) public view returns (bool pending, bool open, uint256 nStar, uint256 lapseBlock) {
        IVaultView v = IVaultView(vault);
        IVaultView.Commit memory c = v.commitment();
        if (c.state == 0) return (false, false, 0, 0);
        pending = true;
        lapseBlock = uint256(c.at) + D.LAPSE;
        if (block.number >= lapseBlock) return (pending, false, 0, lapseBlock);
        nStar = D.draw(c.at, D.commitId(vault, c.nonce, c.at), block.number);
        open = nStar != 0 && block.number <= nStar + D.WINDOW;
    }

    /// @notice A move's drawn block, reference price, the vault's value before the move there, the range it mints and
    ///         whether it may run: spot inside the guard from the window's raw opening price and inside a quarter of the guard from
    ///         this block's open, and that price within 120 ticks of the commit tick. With spot past `maxStep` from the span
    ///         of the last holding the move only bids: the committed width ending that step from the span, referenced there; a
    ///         full-range commit is refused. No range and `ok` false when the window is not open.
    function plan(address vault) external view returns (Move memory m) {
        bool open;
        (, open, m.nStar,) = window(vault);
        if (!open) return m;
        IVaultView v = IVaultView(vault);
        address hook = v.hook();
        PoolId id = v.poolId();
        m.sRef = _openPrice(hook, id, m.nStar);
        (uint160 s, int24 t,,) = poolManager.getSlot0(id);
        PoolKey memory k = v.poolKey();
        m.refTick = TickMath.getTickAtSqrtPrice(m.sRef);
        m.ok = guard(s, _openPrice(hook, id, block.number), k.fee / 4) && guard(s, m.sRef, k.fee)
            && !_far(m.refTick, _commitTick(hook, id));
        _place(m, v, t, k.tickSpacing);
        m.vPre = _vaultValue(vault, m.sRef);
    }

    function _place(Move memory m, IVaultView v, int24 t, int24 sp) internal view {
        IVaultView.Commit memory c = v.commitment();
        int256 hi = int256(v.spanHi()) + v.maxStep();
        int256 lo = int256(v.spanLo()) - v.maxStep();
        if (t <= hi && t >= lo) {
            (m.tickLower, m.tickUpper) = _range(m.sRef, c.lowerOffset, c.upperOffset, c.full, sp);
            return;
        }
        m.bid = true;
        if (c.full) m.ok = false;
        int256 width = int256(c.upperOffset) - c.lowerOffset;
        int256 edge = t > hi ? M.floorTick(int24(hi), sp) : -int256(M.floorTick(int24(-lo), sp));
        (m.tickLower, m.tickUpper) = _clamp(
            t > hi ? edge - width : edge,
            t > hi ? edge : edge + width,
            TickMath.minUsableTick(sp),
            TickMath.maxUsableTick(sp),
            sp
        );
        m.sRef = TickMath.getSqrtPriceAtTick(int24(edge));
    }

    /// @notice Liquidity `amount0` and `amount1` mint on [tickLower, tickUpper) at `sqrtP`.
    function liquidityAt(uint160 sqrtP, int24 tickLower, int24 tickUpper, uint256 amount0, uint256 amount1)
        external
        pure
        returns (uint128)
    {
        return LiquidityAmounts.getLiquidityForAmounts(
            sqrtP, TickMath.getSqrtPriceAtTick(tickLower), TickMath.getSqrtPriceAtTick(tickUpper), amount0, amount1
        );
    }

    /// @notice Whether spot `s` is within a factor 1 + min(fee, 0.6%) / 2 in square-root price of `sOpen`, a log distance of at
    ///         most the fee.
    function guard(uint160 s, uint160 sOpen, uint24 fee) public pure returns (bool) {
        uint256 f = fee < MAX_GUARD_PIPS ? fee : MAX_GUARD_PIPS;
        return uint256(s) * (2 * PIPS) <= uint256(sOpen) * (2 * PIPS + f)
            && uint256(sOpen) * (2 * PIPS) <= uint256(s) * (2 * PIPS + f);
    }

    function _far(int24 a, int24 b) internal pure returns (bool) {
        int256 d = int256(a) - int256(b);
        return d > L.EXECUTE_BAND_TICKS || d < -L.EXECUTE_BAND_TICKS;
    }

    function _commitTick(address hook, PoolId id) internal view returns (int24) {
        bytes32[] memory s = new bytes32[](1);
        s[0] = bytes32(L.seat(L.base(PoolId.unwrap(id)), 0) + L.S_ARM);
        return int24(uint24(uint256(IRefereeHook(hook).sloads(s)[0]) >> L.ARM_TICK));
    }

    /// @notice A commit queues a fresh draw instead of lapsing only when, from the last block of its drawn window until
    ///         its lapse block, the referee's ring of block-open prices shows its reference within 120 ticks of the
    ///         commit tick and every block of the window after the drawn one opening too far from that reference for
    ///         the execute guards to pass at any price in that block; any other commit lapses exactly as today. True
    ///         when `vault`'s commit may; false also when the ring no longer reaches back to the drawn block.
    function refused(address vault) external view returns (bool) {
        (,, uint256 n,) = window(vault);
        if (n == 0 || block.number < n + D.WINDOW) return false;
        IVaultView v = IVaultView(vault);
        address hook = v.hook();
        PoolId id = v.poolId();
        (bool covered, uint160 ref, uint160[] memory opens) = _windowOpens(hook, id, n);
        if (!covered || _far(TickMath.getTickAtSqrtPrice(ref), _commitTick(hook, id))) return false;
        uint24 fee = v.poolKey().fee;
        for (uint256 k; k < opens.length; k++) {
            if (reachable(opens[k], ref, fee)) return false;
        }
        return true;
    }

    /// @notice Whether some price within a factor 1 + min(fee / 4, 0.6%) / 2 of a block's opening price `sOpen` is also
    ///         within 1 + min(fee, 0.6%) / 2 of the reference `sRef`: whether both execute guards can pass in that block.
    function reachable(uint160 sOpen, uint160 sRef, uint24 fee) public pure returns (bool) {
        uint24 q = fee / 4;
        uint256 a = (2 * PIPS + (fee < MAX_GUARD_PIPS ? fee : MAX_GUARD_PIPS))
            * (2 * PIPS + (q < MAX_GUARD_PIPS ? q : MAX_GUARD_PIPS));
        uint256 d = 4 * PIPS * PIPS;
        return uint256(sOpen) * d <= uint256(sRef) * a && uint256(sRef) * d <= uint256(sOpen) * a;
    }

    function _windowOpens(address hook, PoolId id, uint256 n)
        internal
        view
        returns (bool covered, uint160 ref, uint160[] memory opens)
    {
        uint256 base = L.base(PoolId.unwrap(id));
        bytes32[] memory s = new bytes32[](1);
        s[0] = bytes32(base);
        uint256 idx = uint8(uint256(IRefereeHook(hook).sloads(s)[0]) >> L.H_RING);
        s = new bytes32[](L.RING);
        for (uint256 k; k < L.RING; k++) {
            s[k] = bytes32(base + L.O_RING + ((idx + L.RING - k) & (L.RING - 1)));
        }
        bytes32[] memory e = IRefereeHook(hook).sloads(s);
        (uint160 next,,,) = poolManager.getSlot0(id);
        opens = new uint160[](D.WINDOW + 1);
        uint256 m;
        bool inside;
        for (uint256 k; k < L.RING; k++) {
            uint256 b = uint40(uint256(e[k]));
            uint160 p = uint160(uint256(e[k]) >> L.RING_SQRT);
            if (b > n + D.WINDOW) {
                next = p;
                continue;
            }
            if (b > n) {
                if (!inside && b < n + D.WINDOW) opens[m++] = next;
                inside = true;
                opens[m++] = p;
                next = p;
                continue;
            }
            if (b == n) {
                if (!inside) opens[m++] = next;
                (ref, covered) = (p, true);
            }
            break;
        }
        assembly ("memory-safe") {
            mstore(opens, m)
        }
    }

    /// @notice The opening price of block `fromBlock` from the referee's ring: the first block-open price recorded at
    ///         or after it, or spot when no swap has run since.
    function openPrice(address hook, PoolId id, uint256 fromBlock) external view returns (uint160) {
        return _openPrice(hook, id, fromBlock);
    }

    function _openPrice(address hook, PoolId id, uint256 fromBlock) internal view returns (uint160 p) {
        uint256 base = L.base(PoolId.unwrap(id));
        bytes32[] memory s = new bytes32[](1);
        s[0] = bytes32(base);
        uint256 idx = uint8(uint256(IRefereeHook(hook).sloads(s)[0]) >> L.H_RING);
        uint256 m = block.number - fromBlock + 2;
        if (m > L.RING) m = L.RING;
        s = new bytes32[](m);
        for (uint256 k; k < m; k++) {
            s[k] = bytes32(base + L.O_RING + ((idx + L.RING - k) & (L.RING - 1)));
        }
        bytes32[] memory v = IRefereeHook(hook).sloads(s);
        for (uint256 k; k < m; k++) {
            uint256 e = uint256(v[k]);
            if (uint40(e) < fromBlock) break;
            p = uint160(e >> L.RING_SQRT);
        }
        if (p == 0) (p,,,) = poolManager.getSlot0(id);
    }

    /// @notice The horizon of the first race a reference vault closed after its first `seen` cards, or now if none
    ///         ended earlier: claw-back releases vesting only up to it. Also the number of cards.
    function clawUntil(address hook, address vault, uint256 seen) external view returns (uint256 until, uint256 n) {
        until = block.timestamp;
        bytes32[] memory s = new bytes32[](1);
        s[0] = bytes32(L.card(vault));
        n = uint64(uint256(IRefereeHook(hook).sloads(s)[0]));
        if (n <= seen) return (until, n);
        s[0] = bytes32(L.card(vault) + 3 * seen + 1);
        uint256 end = uint40(uint256(IRefereeHook(hook).sloads(s)[0]) >> L.CARD_END);
        if (end < until) until = end;
    }

    /// @notice Pay tranches after linear vesting up to `until`: each vests from its last release to 13 weeks after
    ///         its week ends (shares; meta packs the pay fraction 128 bits, last release 32, week 16) and the shares vested.
    function vest(uint256[14] calldata sh, uint256[14] calldata meta, uint256 until)
        external
        pure
        returns (uint256[14] memory s2, uint256[14] memory m2, uint256 total)
    {
        for (uint256 i; i < 14; i++) {
            (s2[i], m2[i]) = (sh[i], meta[i]);
            uint256 rem = sh[i];
            uint256 last = uint32(meta[i] >> 128);
            if (rem == 0 || until <= last) continue;
            uint256 wk = uint16(meta[i] >> 160);
            uint256 end = (wk + 14) * 1 weeks;
            uint256 t = until < end ? until : end;
            uint256 amt = rem * (t - last) / (end - last);
            if (amt == 0) continue;
            uint256 tv = uint128(meta[i]);
            s2[i] = rem - amt;
            m2[i] = (tv - tv * amt / rem) | (t << 128) | (wk << 160);
            total += amt;
        }
    }

    /// @notice Pay tranches after clawing back the fraction `want` from what was unvested at `until`, newest week first:
    ///         from each tranche at most what it paid, burning that fraction of its own shares, rounded up against the
    ///         curator. The supply plays no part.
    function claw(uint256[14] calldata sh, uint256[14] calldata meta, uint256 want, uint256 until)
        external
        pure
        returns (uint256[14] memory s2, uint256[14] memory m2, uint256 got, uint256 burned)
    {
        uint256 w = until / 1 weeks;
        for (uint256 i; i < 14; i++) {
            (s2[i], m2[i]) = (sh[i], meta[i]);
        }
        for (uint256 j; j < 14 && want != 0 && j <= w; j++) {
            uint256 i = (w - j) % 14;
            if (uint16(m2[i] >> 160) != w - j || s2[i] == 0) continue;
            uint256 tv = uint128(m2[i]);
            uint256 c = want < tv ? want : tv;
            uint256 b = c == tv ? s2[i] : FullMath.mulDivRoundingUp(s2[i], c, tv);
            s2[i] -= b;
            m2[i] -= c;
            want -= c;
            got += c;
            burned += b;
        }
    }

    /// @notice Value in token1 at `sqrtP` of a reference vault's positions, their uncollected fees and its claims.
    function vaultValue(address vault, uint160 sqrtP) external view returns (uint256) {
        return _vaultValue(vault, sqrtP);
    }

    function _vaultValue(address vault, uint160 sqrtP) internal view returns (uint256) {
        IVaultView v = IVaultView(vault);
        PoolId id = v.poolId();
        uint256 a0 = v.idle0();
        uint256 a1 = v.idle1();
        for (uint256 k; k < 2; k++) {
            IVaultView.Pos memory p = v.position(k);
            if (p.liquidity == 0) continue;
            (uint256 q0, uint256 q1) = _held(id, vault, sqrtP, Held(p.tickLower, p.tickUpper, p.liquidity, bytes32(k)));
            a0 += q0;
            a1 += q1;
        }
        return M.value1(a0, a1, sqrtP);
    }

    function _held(PoolId id, address owner, uint160 sqrtP, Held memory p)
        internal
        view
        returns (uint256 q0, uint256 q1)
    {
        (q0, q1) = M.amounts(sqrtP, p.tickLower, p.tickUpper, p.liquidity);
        (, uint256 g0, uint256 g1) = poolManager.getPositionInfo(id, owner, p.tickLower, p.tickUpper, p.salt);
        (uint256 i0, uint256 i1) = poolManager.getFeeGrowthInside(id, p.tickLower, p.tickUpper);
        unchecked {
            q0 += FullMath.mulDiv(i0 - g0, p.liquidity, L.Q128);
            q1 += FullMath.mulDiv(i1 - g1, p.liquidity, L.Q128);
        }
    }
}
