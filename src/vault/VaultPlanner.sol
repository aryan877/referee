// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IRefereeHook} from "../interfaces/IRefereeHook.sol";
import {IScoredVault} from "../interfaces/IScoredVault.sol";
import {DrawLib} from "./libraries/DrawLib.sol";
import {Layout} from "../core/libraries/Layout.sol";
import {RangeMath} from "../core/libraries/RangeMath.sol";

contract VaultPlanner {
    using StateLibrary for IPoolManager;

    struct Move {
        uint256 drawnBlock;
        uint160 sqrtRef;
        uint256 valueBefore;
        bool ok;
        bool bidOnly;
        int24 refTick;
        int24 tickLower;
        int24 tickUpper;
    }

    struct HeldRange {
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
        bytes32 salt;
    }

    uint256 internal constant PIPS = 1e6;
    uint256 internal constant SIDE_DUST = 1e6;
    uint256 internal constant MAX_GUARD_PIPS = 6000;
    uint256 internal constant LOSS_PER_RACE = 1e16;

    /// @notice The PoolManager whose prices and positions the planner reads.
    IPoolManager public immutable poolManager;

    constructor(IPoolManager manager) {
        poolManager = manager;
    }

    /// @notice A one-sided range beside the price for the larger remainder by value at spot: token0 above the higher of
    ///         spot and the reference, token1 below the lower, half the base range's width; empty when the remainder is dust.
    function side(
        int24 spacing,
        int24 tick,
        int24 ref,
        int24 tickLower,
        int24 tickUpper,
        uint256 rest0,
        uint256 rest1,
        uint128 baseLiquidity
    ) external pure returns (int24 lower, int24 upper, uint128 liquidity) {
        int24 halfWidth = RangeMath.floorTick((tickUpper - tickLower) / 2, spacing);
        if (halfWidth < spacing) halfWidth = spacing;
        if (
            rest0 > SIDE_DUST
                && (rest1 <= SIDE_DUST || RangeMath.valueInToken1(rest0, 0, TickMath.getSqrtPriceAtTick(tick)) >= rest1)
        ) {
            lower = RangeMath.floorTick(tick > ref ? tick : ref, spacing) + spacing;
            int24 cap = TickMath.maxUsableTick(spacing);
            upper = lower + halfWidth > cap ? cap : lower + halfWidth;
            if (lower >= upper) return (0, 0, 0);
            liquidity = LiquidityAmounts.getLiquidityForAmount0(
                TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), rest0
            );
        } else if (rest1 > SIDE_DUST) {
            upper = RangeMath.floorTick(tick < ref ? tick : ref, spacing);
            int24 floor = TickMath.minUsableTick(spacing);
            lower = upper - halfWidth < floor ? floor : upper - halfWidth;
            if (lower >= upper) return (0, 0, 0);
            liquidity = LiquidityAmounts.getLiquidityForAmount1(
                TickMath.getSqrtPriceAtTick(lower), TickMath.getSqrtPriceAtTick(upper), rest1
            );
        }
        if (uint256(liquidity) * PIPS <= baseLiquidity) return (0, 0, 0);
    }

    /// @notice Whether `vault` has a commit, whether its window is open, its drawn block and the block from which it
    ///         lapses.
    function window(address vault)
        public
        view
        returns (bool pending, bool open, uint256 drawnBlock, uint256 lapseBlock)
    {
        IScoredVault vaultView = IScoredVault(vault);
        IScoredVault.Commit memory committed = vaultView.commitment();
        if (committed.state == 0) return (false, false, 0, 0);
        pending = true;
        lapseBlock = uint256(committed.at) + DrawLib.LAPSE;
        if (block.number >= lapseBlock) return (pending, false, 0, lapseBlock);
        drawnBlock = DrawLib.draw(committed.at, DrawLib.commitId(vault, committed.nonce, committed.at), block.number);
        open = drawnBlock != 0 && block.number <= drawnBlock + DrawLib.WINDOW;
    }

    /// @notice A move's drawn block, reference price, the vault's value before the move there, the range it mints and
    ///         whether it may run: spot inside the guard from the window's raw opening price and inside a quarter of the guard from
    ///         this block's open, and that price within 120 ticks of the commit tick. With spot past `maxStep` from the span
    ///         of the last holding the move only bids: the committed width ending that step from the span, referenced there; a
    ///         full-range commit is refused. No range and `ok` false when the window is not open.
    function plan(address vault) external view returns (Move memory move) {
        bool open;
        (, open, move.drawnBlock,) = window(vault);
        if (!open) return move;
        IScoredVault vaultView = IScoredVault(vault);
        address hook = vaultView.hook();
        PoolId id = vaultView.poolId();
        move.sqrtRef = _openPrice(hook, id, move.drawnBlock);
        (uint160 sqrtPrice, int24 tick,,) = poolManager.getSlot0(id);
        PoolKey memory key = vaultView.poolKey();
        move.refTick = TickMath.getTickAtSqrtPrice(move.sqrtRef);
        move.ok = guard(sqrtPrice, _openPrice(hook, id, block.number), key.fee / 4)
            && guard(sqrtPrice, move.sqrtRef, key.fee)
            && !RangeMath.beyond(move.refTick, _commitTick(hook, id), Layout.EXECUTE_BAND_TICKS);
        _place(move, vaultView, tick, key.tickSpacing);
        move.valueBefore = _vaultValue(vault, move.sqrtRef);
    }

    function _place(Move memory move, IScoredVault vaultView, int24 tick, int24 spacing) internal view {
        IScoredVault.Commit memory committed = vaultView.commitment();
        int256 upperEdge = int256(vaultView.spanHi()) + vaultView.maxStep();
        int256 lowerEdge = int256(vaultView.spanLo()) - vaultView.maxStep();
        if (tick <= upperEdge && tick >= lowerEdge) {
            (move.tickLower, move.tickUpper) = RangeMath.rangeAround(
                TickMath.getTickAtSqrtPrice(move.sqrtRef),
                committed.lowerOffset,
                committed.upperOffset,
                committed.full,
                spacing
            );
            return;
        }
        move.bidOnly = true;
        if (committed.full) move.ok = false;
        int256 width = int256(committed.upperOffset) - committed.lowerOffset;
        int256 edge = tick > upperEdge
            ? RangeMath.floorTick(int24(upperEdge), spacing)
            : -int256(RangeMath.floorTick(int24(-lowerEdge), spacing));
        (move.tickLower, move.tickUpper) = RangeMath.clampToUsable(
            tick > upperEdge ? edge - width : edge, tick > upperEdge ? edge : edge + width, spacing
        );
        move.sqrtRef = TickMath.getSqrtPriceAtTick(int24(edge));
    }

    /// @notice Liquidity `amount0` and `amount1` mint on [tickLower, tickUpper) at `sqrtPrice`.
    function liquidityAt(uint160 sqrtPrice, int24 tickLower, int24 tickUpper, uint256 amount0, uint256 amount1)
        external
        pure
        returns (uint128)
    {
        return LiquidityAmounts.getLiquidityForAmounts(
            sqrtPrice, TickMath.getSqrtPriceAtTick(tickLower), TickMath.getSqrtPriceAtTick(tickUpper), amount0, amount1
        );
    }

    /// @notice Whether spot `sqrtPrice` is within a factor 1 + min(fee, 0.6%) / 2 in square-root price of `sqrtOpen`, a log distance of at
    ///         most the fee.
    function guard(uint160 sqrtPrice, uint160 sqrtOpen, uint24 fee) public pure returns (bool) {
        uint256 band = fee < MAX_GUARD_PIPS ? fee : MAX_GUARD_PIPS;
        return uint256(sqrtPrice) * (2 * PIPS) <= uint256(sqrtOpen) * (2 * PIPS + band)
            && uint256(sqrtOpen) * (2 * PIPS) <= uint256(sqrtPrice) * (2 * PIPS + band);
    }

    function _commitTick(address hook, PoolId id) internal view returns (int24) {
        return int24(
            uint24(
                _hookWord(hook, Layout.seatSlot(Layout.poolSlot(PoolId.unwrap(id)), 0) + Layout.SEAT_COMMIT_WORD)
                    >> Layout.COMMIT_TICK_SHIFT
            )
        );
    }

    function _hookWord(address hook, uint256 slot) internal view returns (uint256) {
        return uint256(IRefereeHook(hook).extsload(bytes32(slot)));
    }

    /// @notice A commit queues a fresh draw instead of lapsing only when, from the last block of its drawn window until
    ///         its lapse block, the referee's ring of block-open prices shows its reference within 120 ticks of the
    ///         commit tick and every block of the window after the drawn one opening too far from that reference for
    ///         the execute guards to pass at any price in that block; any other commit lapses exactly as today. True
    ///         when `vault`'s commit may; false also when the ring no longer reaches back to the drawn block.
    function refused(address vault) external view returns (bool) {
        (,, uint256 drawnBlock,) = window(vault);
        if (drawnBlock == 0 || block.number < drawnBlock + DrawLib.WINDOW) return false;
        IScoredVault vaultView = IScoredVault(vault);
        address hook = vaultView.hook();
        PoolId id = vaultView.poolId();
        (bool covered, uint160 ref, uint160[] memory opens, uint256 count) = _windowOpens(hook, id, drawnBlock);
        if (
            !covered
                || RangeMath.beyond(TickMath.getTickAtSqrtPrice(ref), _commitTick(hook, id), Layout.EXECUTE_BAND_TICKS)
        ) {
            return false;
        }
        uint24 fee = vaultView.poolKey().fee;
        for (uint256 k; k < count; k++) {
            if (reachable(opens[k], ref, fee)) return false;
        }
        return true;
    }

    /// @notice Whether some price within a factor 1 + min(fee / 4, 0.6%) / 2 of a block's opening price `sqrtOpen` is also
    ///         within 1 + min(fee, 0.6%) / 2 of the reference `sqrtRef`: whether both execute guards can pass in that block.
    function reachable(uint160 sqrtOpen, uint160 sqrtRef, uint24 fee) public pure returns (bool) {
        uint24 quarterFee = fee / 4;
        uint256 bound = (2 * PIPS + (fee < MAX_GUARD_PIPS ? fee : MAX_GUARD_PIPS))
            * (2 * PIPS + (quarterFee < MAX_GUARD_PIPS ? quarterFee : MAX_GUARD_PIPS));
        uint256 scale = 4 * PIPS * PIPS;
        return uint256(sqrtOpen) * scale <= uint256(sqrtRef) * bound
            && uint256(sqrtRef) * scale <= uint256(sqrtOpen) * bound;
    }

    function _windowOpens(address hook, PoolId id, uint256 drawnBlock)
        internal
        view
        returns (bool covered, uint160 ref, uint160[] memory opens, uint256 count)
    {
        uint256 pool = Layout.poolSlot(PoolId.unwrap(id));
        uint256 ringIndex = uint8(_hookWord(hook, pool) >> Layout.HEADER_RING_INDEX_SHIFT);
        bytes32[] memory slots = new bytes32[](Layout.RING_SIZE);
        for (uint256 k; k < Layout.RING_SIZE; k++) {
            slots[k] = bytes32(pool + Layout.RING_WORD + ((ringIndex + Layout.RING_SIZE - k) & (Layout.RING_SIZE - 1)));
        }
        bytes32[] memory entries = IRefereeHook(hook).extsload(slots);
        (uint160 next,,,) = poolManager.getSlot0(id);
        opens = new uint160[](DrawLib.WINDOW + 1);
        bool inside;
        for (uint256 k; k < Layout.RING_SIZE; k++) {
            uint256 entryBlock = uint40(uint256(entries[k]));
            uint160 sqrtOpen = uint160(uint256(entries[k]) >> Layout.RING_SQRT_PRICE_SHIFT);
            if (entryBlock > drawnBlock + DrawLib.WINDOW) {
                next = sqrtOpen;
                continue;
            }
            if (entryBlock > drawnBlock) {
                if (!inside && entryBlock < drawnBlock + DrawLib.WINDOW) opens[count++] = next;
                inside = true;
                opens[count++] = sqrtOpen;
                next = sqrtOpen;
                continue;
            }
            if (entryBlock == drawnBlock) {
                if (!inside) opens[count++] = next;
                (ref, covered) = (sqrtOpen, true);
            }
            break;
        }
    }

    /// @notice The opening price of block `fromBlock` from the referee's ring: the first block-open price recorded at
    ///         or after it, or spot when no swap has run since.
    function openPrice(address hook, PoolId id, uint256 fromBlock) external view returns (uint160) {
        return _openPrice(hook, id, fromBlock);
    }

    function _openPrice(address hook, PoolId id, uint256 fromBlock) internal view returns (uint160 sqrtOpen) {
        uint256 pool = Layout.poolSlot(PoolId.unwrap(id));
        uint256 ringIndex = uint8(_hookWord(hook, pool) >> Layout.HEADER_RING_INDEX_SHIFT);
        uint256 count = block.number - fromBlock + 2;
        if (count > Layout.RING_SIZE) count = Layout.RING_SIZE;
        bytes32[] memory slots = new bytes32[](count);
        for (uint256 k; k < count; k++) {
            slots[k] = bytes32(pool + Layout.RING_WORD + ((ringIndex + Layout.RING_SIZE - k) & (Layout.RING_SIZE - 1)));
        }
        bytes32[] memory entries = IRefereeHook(hook).extsload(slots);
        for (uint256 k; k < count; k++) {
            uint256 entry = uint256(entries[k]);
            if (uint40(entry) < fromBlock) break;
            sqrtOpen = uint160(entry >> Layout.RING_SQRT_PRICE_SHIFT);
        }
        if (sqrtOpen == 0) (sqrtOpen,,,) = poolManager.getSlot0(id);
    }

    /// @notice The horizon of the first race a reference vault closed after its first `seen` cards, or now if none
    ///         ended earlier: claw-back releases vesting only up to it. Also the number of cards, and what the newest
    ///         card adds to the vault's drawdown: on a loss that is not a lapse, its result against the twin's fair
    ///         share (`trade`), at most 1% of the holding; else nothing. The newest card is the one that moved the
    ///         series: a race needs a commit, and every commit accrues first.
    function clawUntil(address hook, address vault, uint256 seen)
        external
        view
        returns (uint256 until, uint256 count, uint256 loss)
    {
        until = block.timestamp;
        uint256 cards = Layout.cardSlot(vault);
        count = uint64(_hookWord(hook, cards));
        if (count <= seen) return (until, count, 0);
        bytes32[] memory slots = new bytes32[](3);
        slots[0] = bytes32(cards + 3 * seen + 1);
        slots[1] = bytes32(cards + 3 * count - 2);
        slots[2] = bytes32(cards + 3 * count - 1);
        bytes32[] memory words = IRefereeHook(hook).extsload(slots);
        uint256 end = uint40(uint256(words[0]) >> Layout.CARD_END_SHIFT);
        if (end < until) until = end;
        uint256 newest = uint256(words[1]);
        if (
            uint8(newest >> Layout.CARD_VERDICT_SHIFT) != Layout.LOSS
                || (newest >> Layout.CARD_FLAGS_SHIFT) & Layout.F_LAPSE != 0
        ) return (until, count, 0);
        int256 trade = int128(uint128(uint256(words[2])));
        if (trade < 0) loss = uint256(-trade) < LOSS_PER_RACE ? uint256(-trade) : LOSS_PER_RACE;
    }

    /// @notice Pay tranches after linear vesting up to `until`: each vests from its last release to 13 weeks after
    ///         its week ends (shares; meta packs the pay fraction 128 bits, last release 32, week 16) and the shares vested.
    function vest(uint256[14] calldata shares, uint256[14] calldata meta, uint256 until)
        external
        pure
        returns (uint256[14] memory newShares, uint256[14] memory newMeta, uint256 total)
    {
        for (uint256 i; i < 14; i++) {
            (newShares[i], newMeta[i]) = (shares[i], meta[i]);
            uint256 unvested = shares[i];
            uint256 last = uint32(meta[i] >> 128);
            if (unvested == 0 || until <= last) continue;
            uint256 week = uint16(meta[i] >> 160);
            uint256 end = (week + 14) * 1 weeks;
            uint256 to = until < end ? until : end;
            uint256 vested = unvested * (to - last) / (end - last);
            if (vested == 0) continue;
            uint256 fraction = uint128(meta[i]);
            newShares[i] = unvested - vested;
            newMeta[i] = (fraction - fraction * vested / unvested) | (to << 128) | (week << 160);
            total += vested;
        }
    }

    /// @notice Pay tranches after clawing back the fraction `want` from what was unvested at `until`, newest week first:
    ///         from each tranche at most what it paid, burning that fraction of its own shares, rounded up against the
    ///         curator. The supply plays no part.
    function claw(uint256[14] calldata shares, uint256[14] calldata meta, uint256 want, uint256 until)
        external
        pure
        returns (uint256[14] memory newShares, uint256[14] memory newMeta, uint256 got, uint256 burned)
    {
        uint256 week = until / 1 weeks;
        for (uint256 i; i < 14; i++) {
            (newShares[i], newMeta[i]) = (shares[i], meta[i]);
        }
        for (uint256 j; j < 14 && want != 0 && j <= week; j++) {
            uint256 i = (week - j) % 14;
            if (uint16(newMeta[i] >> 160) != week - j || newShares[i] == 0) continue;
            uint256 fraction = uint128(newMeta[i]);
            uint256 taken = want < fraction ? want : fraction;
            uint256 burn = taken == fraction ? newShares[i] : FullMath.mulDivRoundingUp(newShares[i], taken, fraction);
            newShares[i] -= burn;
            newMeta[i] -= taken;
            want -= taken;
            got += taken;
            burned += burn;
        }
    }

    /// @notice Value in token1 at `sqrtPrice` of a reference vault's positions, their uncollected fees and its claims.
    function vaultValue(address vault, uint160 sqrtPrice) external view returns (uint256) {
        return _vaultValue(vault, sqrtPrice);
    }

    function _vaultValue(address vault, uint160 sqrtPrice) internal view returns (uint256) {
        IScoredVault vaultView = IScoredVault(vault);
        PoolId id = vaultView.poolId();
        uint256 amount0 = vaultView.idle0();
        uint256 amount1 = vaultView.idle1();
        for (uint256 k; k < 2; k++) {
            IScoredVault.Position memory range = vaultView.position(k);
            if (range.liquidity == 0) continue;
            (uint256 held0, uint256 held1) = _heldWithFees(
                id, vault, sqrtPrice, HeldRange(range.tickLower, range.tickUpper, range.liquidity, bytes32(k))
            );
            amount0 += held0;
            amount1 += held1;
        }
        return RangeMath.valueInToken1(amount0, amount1, sqrtPrice);
    }

    function _heldWithFees(PoolId id, address owner, uint160 sqrtPrice, HeldRange memory range)
        internal
        view
        returns (uint256 held0, uint256 held1)
    {
        (held0, held1) = RangeMath.amountsInRange(sqrtPrice, range.tickLower, range.tickUpper, range.liquidity);
        (, uint256 feeGrowth0Last, uint256 feeGrowth1Last) =
            poolManager.getPositionInfo(id, owner, range.tickLower, range.tickUpper, range.salt);
        (uint256 feeGrowth0Inside, uint256 feeGrowth1Inside) =
            poolManager.getFeeGrowthInside(id, range.tickLower, range.tickUpper);
        unchecked {
            held0 += FullMath.mulDiv(feeGrowth0Inside - feeGrowth0Last, range.liquidity, Layout.Q128);
            held1 += FullMath.mulDiv(feeGrowth1Inside - feeGrowth1Last, range.liquidity, Layout.Q128);
        }
    }
}
