// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {MockOwner} from "../mocks/MockOwner.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract SeatSquatTest is RefereeBase {
    using StateLibrary for IPoolManager;

    uint256 constant F_ABSENT = Layout.F_ABSENT;

    function setUp() public {
        _boot();
    }

    function _moveTo(MockOwner o, int24 lo0, int24 hi0, int24 lo1, int24 hi1, uint128 l) internal {
        (uint128 held,,) = manager.getPositionInfo(hid, address(o), lo0, hi0, bytes32(0));
        o.modify(lo0, hi0, -int256(uint256(held)), 0);
        o.modify(lo1, hi1, int256(uint256(l)), 0);
        _refs1(o, lo1, hi1, 0);
    }

    function _lastCard(MockOwner o) internal view returns (RefereeLens.Card memory) {
        return lens.card(address(o), lens.cards(address(o)) - 1);
    }

    function _ghost() internal returns (MockOwner a, uint256 end) {
        a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        _next(HZN + 1);
        _moveTo(a, -600, 600, 240, 360, 2e18);
        _next(1);
        hook.sync(address(a));
        assertEq(_racing() & 2, 2, "in range at the block's opening tick, the race opens");
        a.modify(240, 360, -1.99e18, 0);
        _next(12);
        _sw(hkey, true, -1e15);
        end = lens.race(hid, 1).end;
    }

    function test_aGhostSeat_costsOneSwap_thenSitsOutAMarkWindow() public {
        (MockOwner a, uint256 end) = _ghost();
        assertEq(_flags(1) & (F_ABSENT | Layout.F_HELD), F_ABSENT | Layout.F_HELD, "the next swap sees it gone");
        assertEq(_racing() & 2, 0, "and no later swap reads the seat");
        _at(end + 1);
        _moveTo(a, 240, 360, 180, 420, 2e18);
        _next(1);
        hook.sync(address(a));
        assertEq(_lastCard(a).flags & F_ABSENT, F_ABSENT, "the card says the race was absent");
        assertEq(_flags(1) & F_OPEN, 0, "the seat sits out: the move is only recorded");
        assertEq(lens.seat(hid, 1).ticks[0], 180);
        _at(end + MW);
        _moveTo(a, 180, 420, 120, 480, 2e18);
        _next(1);
        hook.sync(address(a));
        assertEq(_flags(1) & F_OPEN, F_OPEN, "a mark window past the race's end it races again");
        assertEq(lens.race(hid, 1).twinTicks[0], 180, "against the holding it recorded");
    }

    function test_aGhostSeat_isTakenByALargerOwnerWhileItSitsOut() public {
        (MockOwner a, uint256 end) = _ghost();
        MockOwner b = _fresh(-600, 600, 3e18);
        hook.enrol(hkey, address(b));
        _moveTo(b, -600, 600, -1200, 1800, 3e18);
        hook.sync(address(b));
        MockOwner big = _fresh(-600, 600, 40e18);
        vm.expectRevert(RefereeHook.SeatsFull.selector);
        hook.enrol(hkey, address(big));
        _at(end + 1);
        _moveTo(a, 240, 360, 180, 420, 2e18);
        _next(1);
        hook.sync(address(a));
        assertEq(_flags(1) & F_OPEN, 0);
        assertEq(hook.enrol(hkey, address(big)), 1, "while it sits out, a larger owner takes the seat");
        assertEq(PoolId.unwrap(lens.poolOf(address(a))), bytes32(0));
        assertEq(lens.seat(hid, 2).owner, address(b));
    }

    function test_emptyingOneRangeOfTwo_isAbsentToo() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        _next(HZN + 1);
        a.modify(-600, 600, -2e18, 0);
        a.modify(240, 360, 2e18, 0);
        a.modify(3000, 3060, 6e18, 0);
        _refs2(a, 240, 360, 3000, 3060);
        _next(1);
        hook.sync(address(a));
        assertEq(_flags(1) & F_OPEN, F_OPEN);
        a.modify(240, 360, -2e18, 0);
        _next(12);
        _sw(hkey, true, -1e15);
        assertEq(_flags(1) & F_ABSENT, F_ABSENT, "keeping the range no swap reaches does not keep the race");
        assertEq(_racing() & 2, 0);
    }

    function test_keepingHalf_staysRead_andLessIsAbsent() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        hook.enrol(hkey, address(a));
        _next(HZN + 1);
        _moveTo(a, -600, 600, 240, 360, 2e18);
        _next(1);
        hook.sync(address(a));
        a.modify(240, 360, -1e18, 0);
        _next(12);
        _sw(hkey, true, -1e15);
        assertEq(_flags(1) & F_ABSENT, 0, "half its size at the move is still present");
        assertEq(_racing() & 2, 2);
        a.modify(240, 360, -0.01e18, 0);
        _next(12);
        _sw(hkey, false, -1e15);
        assertEq(_flags(1) & F_ABSENT, F_ABSENT, "under half is absent");
        assertEq(_racing() & 2, 0);
    }

    function test_theVaultIsNeverAbsent_whateverItsSize() public {
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(240, 360, 10e18), 1, false);
        own[0].notifyHook();
        own[0].modify(240, 360, -9e18, 0);
        _next(12);
        _sw(hkey, true, -1e15);
        assertEq(_flags(0) & F_ABSENT, 0, "a vault's exits never mark it absent");
        assertEq(_racing() & 1, 1, "and every swap still reads it");
    }

    function test_theSitOutBelongsToTheSeat_soAnOwnerThatTakesItWaitsItOut() public {
        (MockOwner a, uint256 end) = _ghost();
        hook.enrol(hkey, address(_fresh(-600, 600, 3e18)));
        _at(end + 1);
        hook.settle(address(a));
        MockOwner d = _fresh(-600, 600, 40e18);
        assertEq(hook.enrol(hkey, address(d)), 1);
        _next(1);
        _moveTo(d, -600, 600, -120, 720, 40e18);
        _next(1);
        hook.sync(address(d));
        assertEq(_flags(1) & F_OPEN, 0, "a fresh owner in the seat waits out the mark window too");
        assertEq(lens.seat(hid, 1).ticks[0], -120, "its move is recorded");
        _at(end + MW);
        _moveTo(d, -120, 720, -180, 780, 40e18);
        _next(1);
        hook.sync(address(d));
        assertEq(_flags(1) & F_OPEN, F_OPEN, "then its next move races");
        assertEq(lens.race(hid, 1).twinTicks[0], -120);
    }

    function test_aRaceThePriceLeftByItsMark_closesAbsent_andOneStillInRangeDoesNot() public {
        MockOwner a = _fresh(-600, 600, 2e18);
        MockOwner b = _fresh(-600, 600, 3e18);
        hook.enrol(hkey, address(a));
        hook.enrol(hkey, address(b));
        _place(0, _one(-600, 600, 10e18), 1, false);
        own[0].notifyHook();
        _next(HZN + 1);
        _move(0, _one(240, 360, 10e18), 1, false);
        own[0].notifyHook();
        _moveTo(a, -600, 600, 240, 360, 2e18);
        _moveTo(b, -600, 600, -1200, 1800, 3e18);
        b.modify(3000, 3060, 12e18, 0);
        _refs2(b, -1200, 1800, 3000, 3060);
        _next(1);
        hook.sync(address(a));
        hook.sync(address(b));
        uint256 end = lens.race(hid, 1).end;
        _next(1 hours);
        _swTo(hkey, hid, _sq(900));
        _noise(6, 2 hours, 1e12);
        _at(end + 1);
        hook.settle(address(own[0]));
        hook.settle(address(a));
        hook.settle(address(b));
        assertEq(_lastCard(a).flags & (F_ABSENT | F_MARK), F_ABSENT, "out of range at its own mark");
        assertEq(_lastCard(b).flags & F_ABSENT, 0, "in range at the mark, beside a far range that never was");
        assertEq(lens.card(address(own[0]), lens.cards(address(own[0])) - 1).flags & F_ABSENT, 0, "never the vault");
        _next(1);
        _move(0, _one(840, 960, 10e18), 1, false);
        own[0].notifyHook();
        _moveTo(a, 240, 360, 840, 960, 2e18);
        _moveTo(b, -1200, 1800, 0, 1800, 3e18);
        _next(1);
        hook.sync(address(a));
        hook.sync(address(b));
        assertEq(_flags(0) & F_OPEN, F_OPEN, "the vault's next move races");
        assertEq(_flags(1) & F_OPEN, 0, "the absent seat sits out");
        assertEq(_flags(2) & F_OPEN, F_OPEN, "the present one renews");
    }

    function _ghostGas(bool enrolled) internal returns (uint256 seen, uint256 later) {
        MockOwner a = _fresh(-600, 600, 2e18);
        if (enrolled) hook.enrol(hkey, address(a));
        _next(HZN + 1);
        _moveTo(a, -600, 600, 240, 360, 2e18);
        _next(1);
        if (enrolled) hook.sync(address(a));
        a.modify(240, 360, -1.99e18, 0);
        _next(12);
        swap(hkey, true, -1e16, "");
        seen = vm.lastCallGas().gasTotalUsed;
        _next(12);
        swap(hkey, false, -1e16, "");
        later = vm.lastCallGas().gasTotalUsed;
    }

    function test_gas_aGhostSeatCostsTheSwapThatSeesIt_thenNothing() public {
        uint256 s = vm.snapshotState();
        (uint256 noneSeen, uint256 noneLater) = _ghostGas(false);
        vm.revertToStateAndDelete(s);
        (uint256 seen, uint256 later) = _ghostGas(true);
        console2.log("swap gas: no seat, then the ghost seat's first swap", noneSeen, seen);
        console2.log("swap gas: no seat, then the ghost seat a swap later", noneLater, later);
        assertGt(seen, noneSeen);
        assertEq(later, noneLater, "after the swap that sees it, the seat is never read");
    }

    function _strangerAct(uint256 r, MockOwner h) internal {
        uint256 kind = r % 5;
        (uint160 back,,,) = manager.getSlot0(hid);
        if (kind == 0) {
            _swTo(hkey, hid, _sq(int24(int256((r >> 8) % 6000)) - 3000));
            _swTo(hkey, hid, back);
        } else if (kind == 1) {
            bytes32 salt = bytes32(r | 1);
            _lp(hkey, -600, 1200, 500e18, salt);
            hook.sync(address(h));
            _lpd(hkey, -600, 1200, -500e18, salt);
        } else if (kind == 2) {
            MockOwner c = _fresh(-600, 1200, 400e18);
            try hook.enrol(hkey, address(c)) returns (uint256 seat) {
                assertTrue(seat != 1, "a flash owner never takes the racing seat");
            } catch {}
            c.modify(-600, 1200, -400e18, 0);
        } else if (kind == 3) {
            _swTo(hkey, hid, _sq(2400));
            _next(1);
            MockOwner c = _fresh(2100, 2700, 400e18);
            try hook.enrol(hkey, address(c)) returns (uint256 seat) {
                assertTrue(seat != 1, "a held push out of its range does not expose the racing seat");
            } catch {}
            c.modify(2100, 2700, -400e18, 0);
            _swTo(hkey, hid, back);
        } else {
            vm.expectRevert(RefereeHook.RaceOpen.selector);
            hook.evict(address(h));
            vm.expectRevert(RefereeHook.NotDue.selector);
            hook.settle(address(h));
        }
    }

    /// A stranger's pushes inside a block, a push held for a block, flash liquidity, flash owners, syncs and evictions
    /// never mark an honest owner that keeps its liquidity ABSENT, never take its racing seat, and never stop it renewing.
    function testFuzz_aStranger_cannotMakeAnHonestOwnerAbsent_orTakeItsRacingSeat(uint256 seed) public {
        MockOwner h = _fresh(-600, 600, 4e18);
        hook.enrol(hkey, address(h));
        _next(HZN + 1);
        _moveTo(h, -600, 600, -1200, 1800, 4e18);
        _next(1);
        hook.sync(address(h));
        uint256 end = lens.race(hid, 1).end;
        for (uint256 n; n < 10; n++) {
            uint256 r = uint256(keccak256(abi.encode(seed, n)));
            _next(1 + r % 2 hours);
            _strangerAct(r >> 16, h);
            assertEq(lens.seat(hid, 1).owner, address(h), "the racing seat stays the honest owner's");
            assertEq(_flags(1) & F_ABSENT, 0, "nothing a stranger does marks it absent");
        }
        _at(end + 1);
        hook.settle(address(h));
        assertEq(_lastCard(h).flags & F_ABSENT, 0, "it closes present");
        _moveTo(h, -1200, 1800, -900, 1500, 4e18);
        _next(1);
        _lp(hkey, -60, 660, 1000e18, bytes32(uint256(77)));
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.sync(address(h));
        _lpd(hkey, -60, 660, -1000e18, bytes32(uint256(77)));
        hook.sync(address(h));
        assertEq(_flags(1) & F_OPEN, F_OPEN, "a flood at a stranger's sync only delays the renewal");
    }
}
