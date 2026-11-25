// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {ReplayIn, ReplayOut, SeatCredit} from "../../src/core/types/RefereeTypes.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {MockOwner} from "../mocks/MockOwner.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {CreditMath} from "../../src/core/libraries/CreditMath.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {Snapshot} from "../../src/core/types/RefereeTypes.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract UnitsTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function _ticks(int24 lo, int24 hi) internal pure returns (uint256) {
        return uint256(uint24(lo)) | (uint256(uint24(hi)) << 24);
    }

    function test_reader_snapshotMatchesPoolManager() public {
        _seatAll(true, 2);
        _noise(5, 60, -1e16);
        own[1].setManagerFee(50_000);
        Snapshot memory sn = reader.snapshot(hid, address(adapter), address(own[1]), address(own[1]));
        assertEq(sn.count, 2);
        assertEq(uint128(sn.liquidity), cur[1][0].L);
        assertEq(sn.liquidity >> 128, cur[1][1].L);
        (uint256 f0, uint256 f1) = _ownerFees(1);
        assertEq(sn.fees0, f0, "uncollected fees from PoolManager");
        assertEq(sn.fees1, f1);
        (uint256 i0, uint256 i1) = own[1].idle(address(own[1]));
        assertEq(sn.idle0, i0);
        assertEq(sn.idle1, i1);
        assertEq(sn.keptPips, 950_000);
        assertEq(RangeMath.lowerTick(sn.ticks, 0), cur[1][0].lo);
        assertEq(RangeMath.upperTick(sn.ticks, 1), cur[1][1].hi);
    }

    function test_replay_emptySwapIsExact() public {
        ReplayIn memory w;
        w.stateSlot = uint256(keccak256(abi.encodePacked(PoolId.unwrap(hid), uint256(6))));
        (uint160 sp, int24 t, uint24 pf, uint24 lp) = manager.getSlot0(hid);
        w.preSwap = uint256(sp) | (uint256(uint24(t)) << 160) | (uint256(lp) << 184) | (uint256(pf) << 208);
        w.slot0Post = uint256(sp) | (uint256(uint24(t)) << 160);
        w.liquidityBefore = manager.getLiquidity(hid);
        w.tickSpacing = 60;
        ReplayOut memory out = replay.replayCredit(w);
        assertTrue(out.exact, "an empty swap replays exactly");
        SeatCredit memory s = out.seats[0];
        assertEq(s.growth[0] + s.growth[1] + s.cons + s.real + s.leftOutTrade, 0);
    }

    function test_replay_mismatchedPoolStateIsNotExact() public view {
        ReplayIn memory w;
        w.stateSlot = uint256(keccak256(abi.encodePacked(PoolId.unwrap(hid), uint256(6))));
        (uint160 sp, int24 t,, uint24 lp) = manager.getSlot0(hid);
        w.preSwap = uint256(sp) | (uint256(uint24(t)) << 160) | (uint256(lp) << 184) | (uint256(1) << 224);
        w.slot0Post = uint256(TickMath.getSqrtPriceAtTick(t - 100)) | (uint256(uint24(t - 100)) << 160);
        w.liquidityBefore = manager.getLiquidity(hid);
        w.feeGrowthDelta = 12345;
        w.amountSpecified = -1e15;
        w.sqrtPriceLimit = TickMath.MIN_SQRT_PRICE + 1;
        w.tickSpacing = 60;
        w.zeroForOne = true;
        ReplayOut memory out = replay.replayCredit(w);
        assertFalse(out.exact, "a replay that does not reproduce the pool's own growth and price is flagged");
    }

    function test_rangeMath_valueAtAddsTheExtras() public pure {
        uint160 p = TickMath.getSqrtPriceAtTick(0);
        uint256 v = RangeMath.valueAt(p, _ticks(-600, 600), 1e18, 1, 7, 9);
        assertEq(v, RangeMath.valueAt(p, _ticks(-600, 600), 1e18, 1, 0, 0) + 16);
    }

    function testFuzz_rangeMath_encDecWithin2ToMinus71(uint256 x) public pure {
        x = bound(x, 0, type(uint128).max);
        uint256 y = RangeMath.unpackLiquidity(RangeMath.packLiquidity(x));
        assertLe(y, x);
        if (x <= RangeMath.MASK72) assertEq(y, x, "exact below 2^72");
        else assertLe(x - y, x >> 71);
    }

    function test_events_seatRaceAndClose() public {
        _place(0, _one(-600, 600, 10e18), 1, true);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(-180, 780, 10e18), 1, true);
        vm.expectEmit(true, true, false, false, address(hook));
        emit RefereeHook.RaceOpened(hid, address(own[0]), 0, 0, 0, 0, 0, 0);
        own[0].notifyHook();
        _next(HZN);
        vm.expectEmit(true, true, false, false, address(hook));
        emit RefereeHook.RaceClosed(hid, address(own[0]), 0, 0, 0, 0, 0, 0);
        hook.settle(address(own[0]));
    }

    function test_events_enrolAndEvict() public {
        _place(1, _one(-600, 600, 2e18), 1, false);
        vm.expectEmit(true, true, true, true, address(hook));
        emit RefereeHook.Seated(hid, 1, address(own[1]), _bn());
        hook.enrol(hkey, address(own[1]));
        own[1].modify(-600, 600, -2e18, 0);
        vm.expectEmit(true, true, true, true, address(hook));
        emit RefereeHook.Unseated(hid, 1, address(own[1]), 2);
        hook.evict(address(own[1]));
    }

    function test_lens_viewsDecodeStorage() public {
        _seatAll(false, 1);
        _openRace(0, false);
        _next(12);
        _sw(hkey, true, -1e15);
        RefereeLens.Header memory h = lens.header(hid);
        assertEq(h.racing, 1);
        assertEq(h.open, 1);
        assertEq(h.observedBlock, _bn(), "the header keeps the block it observed");
        assertFalse(h.lapseArmed);
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertGt(r.twinShare, 0);
        assertLt(r.twinShare, 1e6);
        (,, uint256 cl,,,) = lens.latches(hid, 0);
        assertEq(cl, 0, "1-day race latches its 4-hour window later");
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, 0);
        assertEq(t0 + t1, 0);
        RefereeLens.Seat memory s = lens.seat(hid, 0);
        assertEq(s.ticks[0], -180);
        assertEq(s.liquidity[0], 10e18);
        assertEq(lens.cards(address(own[0])), 0);
        (int256 cum, int256 mk) = lens.series(address(own[0]));
        assertEq(cum, 0);
        assertEq(mk, 0);
    }

    function test_shortHorizon_latchesLongWindowAtOpen() public {
        MockOwner v = _newOwner();
        v.setConfig(address(0xC0DE), 600, 150);
        PoolKey memory k = PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)));
        v.setKey(k);
        v.launch(P0);
        PoolId id = lens.poolOf(address(v));
        _others(k);
        v.modify(-600, 600, 10e18, 0);
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](1);
        refs[0] = IRefereeSource.PositionRef(-600, 600, 0);
        v.setRanges(refs);
        v.notifyHook();
        _next(601);
        v.modify(-600, 600, -10e18, 0);
        v.modify(-180, 780, 10e18, 0);
        refs[0] = IRefereeSource.PositionRef(-180, 780, 0);
        v.setRanges(refs);
        v.notifyHook();
        RefereeLens.Race memory r = lens.race(id, 0);
        assertEq(r.end - r.start, 600);
        assertEq(
            r.flags & F_LONG_START_LATCHED,
            F_LONG_START_LATCHED,
            "the long window starts at open when H is under 4 hours"
        );
        assertEq(lens.header(id).nextEvent, _nextEvent(id, r.markStart));
        for (uint256 i; i < 6; i++) {
            _next(100);
            _sw(k, i % 2 == 0, -1e16);
        }
        _next(10);
        hook.settle(address(v));
        RefereeLens.Card memory c = lens.card(address(v), 0);
        assertEq(c.horizon, 600);
        assertEq(c.flags & F_MARK, 0);
    }

    function test_creditMath_capBindsAboveOneAndAHalf() public pure {
        (uint256 tw, uint256 cons,, bool thin) = CreditMath.twinCredits(1e18, 75e16, 175e16, 1e18);
        assertTrue(thin, "path 1.75x the trade share: the cap binds");
        assertEq(cons, 75e16);
        assertEq(tw, uint256(1e18) * 75e16 / 175e16);
        (,,, thin) = CreditMath.twinCredits(1e18, 45e16, 145e16, 1e18);
        assertFalse(thin, "path 1.45x the trade share: inside the cap");
        (tw, cons,, thin) = CreditMath.twinCredits(3e18, 1, 3, 2);
        assertEq(cons, tw + tw / 2);
        assertFalse(thin, "exactly 1.5x with no rounding: inside the cap");
    }
}
