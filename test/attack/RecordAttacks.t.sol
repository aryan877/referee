// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {VaultFactory} from "../../src/vault/VaultFactory.sol";
import {MockArrakisModule} from "../mocks/MockArrakisModule.sol";
import {AttackBase} from "../utils/AttackBase.sol";

/// A stranger holding the price away from the market through a race's whole mark window writes a fair loss on the
/// vault's card. With an arbitrageur trading the price back, every block of the hold is bought again.
contract HeldMarkPushTest is AttackBase {
    using PoolIdLibrary for PoolKey;

    struct Push {
        uint24 fee;
        int24 sp;
        uint32 horizon;
        uint32 markWindow;
        uint256 blockSeconds;
        uint256 depth;
        uint256 arbEvery;
    }

    struct Held {
        int256 trade;
        int256 pusher;
        uint256 value;
        uint256 blocks;
    }

    uint160 sMarket;
    int24 tMarket;
    int256 arbTake;

    function _worldWith(Push memory x) internal returns (int24 half) {
        _bootEnv();
        P0 = _sq(0);
        minU = TickMath.minUsableTick(x.sp);
        maxU = TickMath.maxUsableTick(x.sp);
        hkey = PoolKey(currency0, currency1, x.fee, x.sp, IHooks(address(hook)));
        hid = hkey.toId();
        half = 20 * x.sp;
        VaultFactory.Params memory p = _params(hkey, -half, half, 10e18);
        p.horizon = x.horizon;
        p.markWindow = x.markWindow;
        vault = _createWith(CURATOR, p, 0);
        _fund(CURATOR);
        _lp(hkey, minU, maxU, uint128(x.depth * 10e18), S_FULL);
    }

    /// An honest re-centre: the price has drifted three quarters of the way to the launch range's edge and the curator
    /// moves the same width around it. The twin it left is mostly token1 there; the new range is half and half.
    function _honestMove(Push memory x) internal {
        int24 half = _worldWith(x);
        tMarket = half * 3 / 4;
        _rotate(tMarket);
        _move(-half, half, 10);
        (sMarket,) = _spot();
    }

    function _hold(Push memory x, int24 push) internal returns (Held memory h) {
        RefereeLens.Race memory r = _vaultRace();
        h.value = planner.vaultValue(address(vault), sMarket);
        arbTake = 0;
        _at(r.markStart);
        (uint256 w0, uint256 w1) = _wallet();
        uint160 hold = _sq(tMarket + push);
        if (push != 0) _swTo(hkey, hid, hold);
        while (_now() + x.blockSeconds < r.end) {
            vm.roll(_bn() + 1);
            vm.warp(_now() + x.blockSeconds);
            h.blocks++;
            if (push != 0 && x.arbEvery != 0 && h.blocks % x.arbEvery == 0) {
                (uint256 a0, uint256 a1) = _wallet();
                _swTo(hkey, hid, sMarket);
                arbTake += _pnl(a0, a1, sMarket);
                _swTo(hkey, hid, hold);
            }
        }
        _at(r.end + 1);
        vault.accrue();
        h.trade = lens.card(address(vault), lens.cards(address(vault)) - 1).trade;
        if (push != 0) _swTo(hkey, hid, sMarket + 1);
        h.pusher = _pnl(w0, w1, sMarket) - arbTake;
    }

    /// The smallest push, in ticks toward the twin's side, that writes a fair loss of at least 1% with no arbitrageur.
    function _pushForOnePercent(Push memory x, int256 base) internal returns (int24 lo) {
        uint256 arbEvery = x.arbEvery;
        x.arbEvery = 0;
        int24 hi = 40 * x.sp;
        for (uint256 i; i < 8; i++) {
            int24 mid = (lo + hi) / 2;
            uint256 s = vm.snapshotState();
            Held memory h = _hold(x, -mid);
            vm.revertToStateAndDelete(s);
            if (h.trade - base <= -1e16) hi = mid;
            else lo = mid;
        }
        lo = hi;
        x.arbEvery = arbEvery;
    }

    /// The pusher's cost for each 1% of fair loss written, in dollars on a $1M vault; the maximum when the push wrote
    /// none, because the vault's fees from the arbitrage it paid for outweighed it.
    function _measure(string memory name, Push memory x) internal returns (uint256 costPerPercent) {
        _honestMove(x);
        uint256 s = vm.snapshotState();
        Held memory honest = _hold(x, 0);
        vm.revertToStateAndDelete(s);
        int24 push = _pushForOnePercent(x, honest.trade);
        s = vm.snapshotState();
        Held memory h = _hold(x, -push);
        vm.revertToStateAndDelete(s);
        int256 written = h.trade - honest.trade;
        console2.log(name);
        console2.log("  blocks held, push in ticks", h.blocks, uint256(int256(push)));
        emit log_named_decimal_int("  fair loss written, % of the holding", written * 100, 18);
        emit log_named_decimal_int("  pusher net, % of the vault", h.pusher * 100e6 / int256(h.value), 6);
        assertLt(h.pusher, 0, "the push costs the pusher");
        if (x.arbEvery == 0) assertLt(written, 0, "with no arbitrageur the held push writes a loss");
        if (written >= 0) {
            console2.log("  no loss written: the vault's fees from the arbitrage outweighed the push");
            return type(uint256).max;
        }
        costPerPercent = FullMath.mulDiv(uint256(-h.pusher), 1e16 * 1e6, uint256(-written) * h.value);
        console2.log("  pusher's cost per 1% of fair loss, $ on a $1M vault", costPerPercent);
    }

    function _configs(string memory tag, Push memory x) internal returns (uint256 cheapest) {
        cheapest = type(uint256).max;
        uint256[2] memory depths = [uint256(2), 10];
        uint256[3] memory arbs = [uint256(0), 5, 1];
        for (uint256 d; d < 2; d++) {
            for (uint256 a; a < 3; a++) {
                x.depth = depths[d];
                x.arbEvery = arbs[a];
                uint256 c = _measure(
                    string.concat(
                        tag,
                        ", depth ",
                        vm.toString(x.depth),
                        "x, arbitrageur every ",
                        x.arbEvery == 0 ? "never" : vm.toString(x.arbEvery),
                        " block(s)"
                    ),
                    x
                );
                if (x.arbEvery != 0 && c < cheapest) cheapest = c;
            }
        }
    }

    function test_aHeldMarkPush_costsMoreThanTheFairLossItWrites_10minute_stated() public {
        uint256 c = _configs("10-minute vault, 5 bp, 2 s blocks", Push(500, 10, 600, 150, 2, 0, 0));
        console2.log("cheapest with an arbitrageur, $ per 1% of a $1M vault's fair loss", c);
        assertGt(c, 10_000, "each 1% of fair loss costs the pusher more than the 1% it writes");
    }

    function test_aHeldMarkPush_costsMoreThanTheFairLossItWrites_1day_stated() public {
        uint256 c = _configs("1-day vault, 30 bp, 12 s blocks", Push(3000, 60, 1 days, 30 minutes, 12, 0, 0));
        console2.log("cheapest with an arbitrageur, $ per 1% of a $1M vault's fair loss", c);
        assertGt(c, 10_000, "each 1% of fair loss costs the pusher more than the 1% it writes");
    }
}

/// Who can fire a curator, and who cannot.
contract RecordAttacksTest is AttackBase {
    function _card() internal view returns (RefereeLens.Card memory) {
        return lens.card(address(vault), lens.cards(address(vault)) - 1);
    }

    function _dollars(int256 pnl, uint256 v) internal pure returns (uint256) {
        return pnl >= 0 ? 0 : FullMath.mulDiv(uint256(-pnl), 1e6, v);
    }

    /// Five forced lapses, each a price held 121 ticks from the commit tick through the drawn window, then the lapse race
    /// scored over a day of swings. Each writes its result on the record and claws back pay; none moves the drawdown.
    function test_forcedLapses_neverMoveAnHonestCuratorsDrawdown_stated() public {
        _world(3000, 60, 1200, 20e18);
        (uint160 so, int24 t0) = _spot();
        uint256 v = planner.vaultValue(address(vault), so);
        uint256 cost;
        uint256 losses;
        for (uint256 k; k < 5; k++) {
            uint256 c = _commitAt(-120, 120, 10);
            _rollTo(c + 9);
            (uint256 w0, uint256 w1) = _wallet();
            _swTo(hkey, hid, _sq(t0 + 121));
            _rollTo(c + 41);
            _swTo(hkey, hid, so);
            cost += _dollars(_pnl(w0, w1, so), v);
            _rollTo(c + 231);
            vault.lapse();
            assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE, "a forced lapse");
            for (uint256 i; i < 16; i++) {
                _next(1 hours);
                _swTo(hkey, hid, _sq(i % 2 == 0 ? t0 + 90 : t0 - 90));
            }
            _next(1 hours);
            _swTo(hkey, hid, so);
            _at(_vaultRace().end + 1);
            vault.accrue();
            if (_card().verdict == Layout.LOSS) losses++;
            assertEq(vault.drawdown(), 0, "a lapse never moves the drawdown");
            _rotate(t0);
        }
        (int256 cum,) = lens.series(address(vault));
        console2.log("forced lapses, of them losses, pusher's dollars a lapse on a $1M vault", 5, losses, cost / 5);
        console2.log("the record the lapses wrote, 1e18 = the whole holding");
        console2.logInt(cum);
        assertGt(losses, 0, "the lapses wrote losses");
        assertLt(cum, 0);
        assertFalse(vault.fired());
    }

    function _narrowThenPushedBelow(int24 t0) internal returns (int256 pusher) {
        _move(-120, 120, 10);
        RefereeLens.Race memory r = _vaultRace();
        _at(r.markStart);
        (uint256 w0, uint256 w1) = _wallet();
        _swTo(hkey, hid, _sq(-3000));
        _at(r.end + 1);
        vault.accrue();
        _swTo(hkey, hid, _sq(t0) + 1);
        pusher = _pnl(w0, w1, _sq(t0));
    }

    function _wideAgain(int24 t0) internal {
        _rotate(t0);
        _move(-600, 600, 10);
        _at(_vaultRace().end + 1);
        vault.accrue();
        _rotate(t0);
    }

    /// With no other liquidity a push through the empty ticks below the vault's range is free but for the vault's own
    /// fees. Held through the mark window it writes a fair loss of several percent, counted at 1%: three such races fire
    /// the curator. This is the empty-pool limit.
    function test_threeFreeFakeLossesInAnEmptyPool_fire_stated() public {
        _world(3000, 60, 600, 0);
        _raceTheLaunch();
        (uint160 so, int24 t0) = _spot();
        uint256 v = planner.vaultValue(address(vault), so);
        uint256 cost;
        for (uint256 k; k < 3; k++) {
            cost += _dollars(_narrowThenPushedBelow(t0), v);
            RefereeLens.Card memory c = _card();
            emit log_named_decimal_int("  fair loss written, %", c.trade * 100, 18);
            assertEq(c.verdict, Layout.LOSS);
            assertLe(c.trade, -1e16, "a fake loss of over 1%, counted at 1%");
            if (k < 2) {
                assertFalse(vault.fired());
                _wideAgain(t0);
            }
        }
        console2.log("pusher's dollars on a $1M vault for the three races", cost);
        assertTrue(vault.fired(), "three free fake losses fire the curator in an empty pool");
        vm.prank(BOB);
        vault.fire();
    }

    function _washWorld(uint256 others) internal returns (uint256 v, uint160 sm) {
        _world(3000, 60, 600, others);
        _raceTheLaunch();
        _lose(-1e16);
        _lose(-1e16);
        _rotate(480);
        _move(-600, 600, 10);
        (sm,) = _spot();
        v = planner.vaultValue(address(vault), sm);
    }

    function _washRace(uint256 others, uint256 rounds) internal returns (uint256 bought, int256 pnl, uint256 v) {
        uint160 sm;
        (v, sm) = _washWorld(others);
        uint256 before = vault.drawdown();
        (uint256 w0, uint256 w1) = _wallet();
        for (uint256 i; i < rounds; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(1020));
            _swTo(hkey, hid, _sq(660));
        }
        _swTo(hkey, hid, sm);
        pnl = _pnl(w0, w1, sm);
        _at(_vaultRace().end + 1);
        vault.accrue();
        bought = before - vault.drawdown();
    }

    /// A curator 2% below its best washes back through its own range where the twin it left holds nothing, from a
    /// second wallet. The counted gain is the vault's share of the wash's fees, so each 1% of record it buys back costs
    /// it the whole wash fee, and the depositors keep the vault's part of it.
    function test_aCuratorWashingBackItsLoss_paysMoreThanTheRecordItBuys_stated() public {
        uint256[2] memory depth = [uint256(20e18), 100e18];
        for (uint256 d; d < 2; d++) {
            uint256 s = vm.snapshotState();
            (uint256 bought, int256 pnl, uint256 v) = _washRace(depth[d], 12);
            vm.revertToStateAndDelete(s);
            console2.log("others' full-range liquidity (1e18)", depth[d] / 1e18);
            emit log_named_decimal_uint("  drawdown won back, %", bought * 100, 18);
            emit log_named_decimal_int("  wash wallet net, % of the vault", pnl * 100e6 / int256(v), 6);
            assertGt(bought, 0, "the wash buys back record");
            uint256 paid = uint256(-pnl);
            console2.log(
                "  dollars on a $1M vault per 1% of drawdown won back", FullMath.mulDiv(paid, 1e16 * 1e6, bought * v)
            );
            assertGt(paid * 1e18, bought * v, "the wash costs more than the record it buys");
        }
    }

    /// A curator 2% below its best that stops committing: nothing opens a race, so nothing moves its record or its
    /// vault. It is not fired, and its vault holds its last range like a vault that does nothing.
    function test_aStallingCurator_isNotFired_andItsVaultIsADoNothingVault() public {
        _world(3000, 60, 1200, 20e18);
        _lose(-1e16);
        _lose(-1e16);
        ScoredVault.Position memory p = vault.position(0);
        uint256 cards = lens.cards(address(vault));
        uint256 supply = vault.totalSupply();
        for (uint256 i; i < 60; i++) {
            _next(1 days);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? int24(600) : -300));
            vault.accrue();
        }
        _next(1);
        _deposit(ALICE, 1e18);
        _withdraw(ALICE, 1e18);
        assertEq(vault.drawdown(), 2e16, "the record stays where the curator left it");
        assertFalse(vault.fired());
        assertEq(lens.cards(address(vault)), cards, "no race");
        assertEq(vault.totalSupply(), supply, "no pay");
        assertEq(vault.position(0).tickLower, p.tickLower, "the last range stays");
        assertEq(vault.position(0).liquidity, p.liquidity);
    }

    function _recklessRace(int24 t0, bool down) internal returns (RefereeLens.Card memory c) {
        _rotate(t0);
        if (down) _move(-60, 2340, 10);
        else _move(-2340, 60, 10);
        _next(1 hours);
        _swTo(hkey, hid, _sq(down ? t0 - 1800 : t0 + 1800));
        _at(_vaultRace().end + 1);
        vault.accrue();
        c = _card();
    }

    /// A curator that stakes each move on one side of the price, lopsided inside its widest range, and loses race after
    /// race to the market's move: fired once its losses reach 3% below its best, parked by a stranger, and every
    /// depositor leaves with its full share.
    function test_aRecklessCurator_losingThreeRaces_isFired_andDepositorsExitAtFullValue() public {
        _world(3000, 60, 1200, 20e18);
        _deposit(ALICE, 30e18);
        _raceTheLaunch();
        (, int24 t0) = _spot();
        uint256 races;
        while (!vault.fired()) {
            RefereeLens.Card memory c = _recklessRace(t0, races % 2 == 0);
            races++;
            emit log_named_decimal_int("  reckless race, fair result %", c.trade * 100, 18);
            emit log_named_decimal_uint("  drawdown %", uint256(vault.drawdown()) * 100, 18);
            assertEq(c.verdict, Layout.LOSS);
            assertEq(vault.fired(), vault.drawdown() >= 3e16);
            assertLe(races, 3, "three losing races of over 1% fire it");
        }
        assertEq(races, 3, "and not two");
        vm.prank(CURATOR);
        vm.expectRevert(ScoredVault.Fired.selector);
        vault.commit(-60, 2340);
        (uint160 sm,) = _spot();
        uint256 v = planner.vaultValue(address(vault), sm);
        uint256 aliceShare = FullMath.mulDiv(v, vault.balanceOf(ALICE), vault.totalSupply());
        vm.prank(BOB);
        vault.fire();
        (uint256 a0, uint256 a1) = _withdraw(ALICE, vault.balanceOf(ALICE));
        assertGe(_value1(a0, a1, sm) + 1e6, aliceShare, "the depositor leaves with its full share");
        vm.prank(BOB);
        vm.expectRevert(ScoredVault.Fired.selector);
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
    }

    function _capped() internal {
        _bootEnv();
        vault = _createCapped(CURATOR, hkey, -600, 600, 10e18);
        _fund(CURATOR);
        _others(hkey);
        _fund(ALICE);
        _fund(BOB);
        _next(HZN + 1);
    }

    /// Anyone can fill the cap with its own capital, but only while that capital stays in the vault: a deposit and an
    /// exit in one block refuse only the deposits between them, and need ordering power over the victim's deposit.
    function test_aFlashFillOfTheCap_refusesOnlyDepositsInItsOwnBlock_stated() public {
        _capped();
        uint256 room = vault.capacity() - vault.totalSupply();
        _deposit(BOB, room);
        uint256 fill = vm.lastCallGas().gasTotalUsed;
        vm.prank(ALICE);
        vm.expectRevert(ScoredVault.OverCap.selector);
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
        _withdraw(BOB, room);
        uint256 exit = vm.lastCallGas().gasTotalUsed;
        _deposit(ALICE, 1e18);
        console2.log("gas to fill the cap, and to leave it in the same block", fill, exit);
        assertEq(vault.balanceOf(ALICE), 1e18, "the same block, once the filler leaves");
    }

    /// A forced claw-back, from a forced lapse or a fake loss in an empty region, burns at most the unvested pay and so
    /// lowers capacity by at most a hundred times the escrow.
    function test_aForcedClawBack_lowersCapacity_atMostAHundredTimesTheEscrow_stated() public {
        _capped();
        _winOf(1e16);
        uint256 escrow = vault.balanceOf(address(vault));
        uint256 cap = vault.capacity();
        _cardOf(Layout.LOSS, Layout.F_LAPSE, -9e17, -9e17);
        uint256 drop = cap - vault.capacity();
        console2.log("escrow, capacity lost to a -90% forced loss", escrow, drop);
        assertLe(drop, 100 * escrow, "at most a hundred times the escrow");
        assertEq(vault.balanceOf(address(vault)), 0, "the whole escrow burned");
        assertGe(vault.capacity(), 100e18, "the ten-seed base stays");
        assertEq(vault.drawdown(), 0, "a lapse never moves the drawdown");
    }

    /// A stranger's push refuses the drawn window and the commit queues a fresh draw: no race, no card, no drawdown.
    function test_aForcedRedraw_neverMovesTheDrawdown() public {
        _world(3000, 60, 1200, 20e18);
        uint256 c = _commitAt(-120, 120, 10);
        _rollTo(c + 10);
        (uint160 so,) = _spot();
        _swTo(hkey, hid, uint160(FullMath.mulDiv(so, 2e6 + 3000 + 1500, 2e6)));
        _rollTo(c + 41);
        uint256 cards = lens.cards(address(vault));
        vm.prank(BOB);
        vault.redraw();
        assertEq(vault.commitment().state, 1, "a fresh draw");
        assertEq(lens.cards(address(vault)), cards, "no race");
        assertEq(vault.drawdown(), 0);
    }

    function _module() internal returns (MockArrakisModule m) {
        m = new MockArrakisModule(manager, hkey, false, true, 300_000);
        arrakisFactory.add(address(m), false);
        MockERC20(Currency.unwrap(currency0)).transfer(address(m), 1e27);
        MockERC20(Currency.unwrap(currency1)).transfer(address(m), 1e27);
    }

    function _placeOne(MockArrakisModule m, int24 lo, int24 hi, uint128 l) internal {
        MockArrakisModule.Range[] memory r = new MockArrakisModule.Range[](1);
        r[0] = MockArrakisModule.Range(lo, hi);
        uint128[] memory a = new uint128[](1);
        a[0] = l;
        m.place(r, a);
    }

    function _withOutsideOwner(bool refusedSyncs) internal returns (RefereeLens.Card memory c, uint256 dd) {
        _world(3000, 60, 600, 20e18);
        MockArrakisModule m = _module();
        _placeOne(m, -1200, 1200, 8e18);
        hook.enrol(hkey, address(m));
        _raceTheLaunch();
        _move(-600, 600, 10);
        for (uint256 i; i < 8; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? int24(600) : -60));
            if (refusedSyncs) {
                _placeOne(m, 6000, 6060, 1e12);
                vm.expectRevert(RefereeHook.Refused.selector);
                hook.sync(address(m));
                _placeOne(m, -1200, 1200, 8e18);
            }
        }
        _next(1 hours);
        _swTo(hkey, hid, _sq(240));
        _at(_vaultRace().end + 1);
        vault.accrue();
        c = _card();
        dd = vault.drawdown();
    }

    /// An outside owner's syncs refused by the 2% in-range rule touch only its own seat: the vault's card and drawdown
    /// are those of the same race without them. The vault's own moves never go through that check.
    function test_aRefusedOutsideSync_leavesTheVaultsRecord() public {
        uint256 s = vm.snapshotState();
        (RefereeLens.Card memory b, uint256 db) = _withOutsideOwner(false);
        vm.revertToStateAndDelete(s);
        (RefereeLens.Card memory a, uint256 da) = _withOutsideOwner(true);
        assertEq(a.verdict, b.verdict);
        assertEq(a.trade, b.trade, "the vault's fair result");
        assertEq(da, db, "and its drawdown");
    }
}
