// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RaceLib} from "../../src/core/libraries/RaceLib.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {PositionLP, IRefereeEnrol} from "../../script/PositionLP.sol";
import {PositionBase} from "../utils/PositionBase.sol";

contract OpenScoringTest is PositionBase {
    uint128 constant BOOK_L = 5e18;

    function setUp() public {
        _bookWorld(20e18);
    }

    function _seatOf(address who) internal view returns (uint256 i) {
        for (; i < 3; i++) {
            if (lens.seat(hid, i).owner == who) return i;
        }
        revert("not seated");
    }

    function _closeBook(address who) internal returns (RefereeLens.Card memory c) {
        _at(lens.race(hid, _seatOf(who)).end + 1);
        hook.settle(who);
        c = lens.card(who, lens.cards(who) - 1);
    }

    function _wiggle(uint256 n) internal {
        _wiggleBy(n, -5e16);
    }

    function _wiggleBy(uint256 n, int256 amt) internal {
        for (uint256 i; i < n; i++) {
            _next(1 hours);
            _sw(hkey, i % 2 == 0, amt);
        }
    }

    function _scoredTwice() internal returns (RefereeLens.Card memory first, RefereeLens.Card memory second) {
        uint256 id = _mint(lp, -900, 1500, BOOK_L);
        _next(1);
        _enrolBook(lp);
        _next(HZN + 1);
        id = _moveBook(lp, id, 0, 600, BOOK_L);
        _next(1);
        hook.sync(NFT);
        _wiggle(24);
        first = _closeBook(NFT);
        id = _moveBook(lp, id, 240, 360, BOOK_L);
        _next(1);
        hook.sync(NFT);
        _wiggle(24);
        second = _closeBook(NFT);
    }

    function test_aPositionBook_isEnrolledThroughThePositionAdapter() public {
        uint256 id = _mint(lp, -600, 600, BOOK_L);
        _next(1);
        uint256 seat = _enrolBook(lp);
        assertEq(seat, 1);
        RefereeLens.Seat memory s = lens.seat(hid, 1);
        assertEq(s.owner, NFT, "the book's owner is the identity");
        assertTrue(s.viaPositionManager, "its positions are the PositionManager's");
        assertEq(s.nPos, 1);
        assertEq(s.liquidity[0], BOOK_L);
        assertEq(s.heldSince, type(uint40).max, "an enrolled holding was never raced");
        (address pmOwner,) = positions.positions(NFT);
        assertEq(pmOwner, address(posm));
        (uint256 a,) = positions.book(NFT);
        assertEq(a, id);
    }

    function test_aMove_opensARaceAgainstTheBookItLeft_firstOneUnseasoned() public {
        uint256 id = _mint(lp, -900, 1500, BOOK_L);
        _next(1);
        _enrolBook(lp);
        _next(HZN + 1);
        _moveBook(lp, id, 0, 600, BOOK_L);
        _next(1);
        hook.sync(NFT);
        RefereeLens.Race memory r = lens.race(hid, 1);
        assertEq(
            r.flags & (Layout.F_OPEN | Layout.F_UNPAID | Layout.F_UNSEASONED),
            Layout.F_OPEN | Layout.F_UNPAID | Layout.F_UNSEASONED
        );
        assertEq(r.twinTicks[0], -900, "the twin is the position it left");
        assertEq(r.twinTicks[1], 1500);
        assertEq(lens.seat(hid, 1).ticks[0], 0);
        assertEq(lens.seat(hid, 1).ticks[1], 600);
        assertEq(_racing() & 2, 2, "the book races");
    }

    function test_anOutsideWin_isRecordedWithBothBounds_andMarkedUnpaid() public {
        (RefereeLens.Card memory first, RefereeLens.Card memory second) = _scoredTwice();
        assertEq(first.flags & Layout.F_UNSEASONED, Layout.F_UNSEASONED, "first race after enrolment counts no gain");
        assertEq(second.verdict, Layout.WIN, "the narrow range beat the range it left");
        assertEq(second.flags & Layout.F_UNPAID, Layout.F_UNPAID, "and every reader sees it is unpaid");
        assertEq(second.flags & Layout.GAIN_BLOCKING_FLAGS, 0, "nothing blocks the gain");
        assertGt(second.cons, 0);
        assertGe(second.trade, second.cons, "both bounds are on the card");
        assertEq(second.seat, 1);
        (int256 cum, int256 mark) = lens.series(NFT);
        assertGt(cum, 0, "the win's capped gain is on the owner's own record");
        assertLe(cum, second.cons + (first.cons < 0 ? first.cons : int256(0)));
        assertEq(mark, cum);
        console2.log("outside win: trade, cons, series");
        console2.logInt(second.trade);
        console2.logInt(second.cons);
        console2.logInt(cum);
    }

    struct VaultState {
        uint256 supply;
        uint256 curator;
        uint256 escrow;
        int256 payMark;
        int256 payLast;
        int256 cum;
        int256 seriesMark;
        uint256 cards;
        bytes32 lastCard;
        bytes32 tranches;
    }

    function _vaultState() internal view returns (VaultState memory v) {
        v.supply = vault.totalSupply();
        v.curator = vault.balanceOf(CURATOR);
        v.escrow = vault.balanceOf(address(vault));
        (v.payMark, v.payLast) = vault.payState();
        (v.cum, v.seriesMark) = lens.series(address(vault));
        v.cards = lens.cards(address(vault));
        v.lastCard = keccak256(abi.encode(lens.card(address(vault), v.cards - 1)));
        bytes memory t;
        for (uint256 i; i < 14; i++) {
            (uint256 sh, uint256 fr, uint256 last, uint256 wk) = vault.tranche(i);
            t = abi.encodePacked(t, sh, fr, last, wk);
        }
        v.tranches = keccak256(t);
    }

    function _sideBySide(bool enrolled) internal returns (VaultState memory v, int256 outsideCum) {
        _raceTheLaunch();
        uint256 id = _mint(lp, -900, 1500, BOOK_L);
        _next(1);
        if (enrolled) _enrolBook(lp);
        _move(-1200, 1200, 10);
        id = _moveBook(lp, id, 0, 600, BOOK_L);
        _next(1);
        if (enrolled) hook.sync(NFT);
        _noise(8, 1 hours, -1e17);
        _swTo(hkey, hid, _sq(300));
        _next(60);
        _swTo(hkey, hid, _sq(900));
        _at(_vaultRace().end + 1);
        vault.accrue();
        if (enrolled) hook.settle(NFT);
        _swTo(hkey, hid, _sq(300));
        _rotate(300);
        id = _moveBook(lp, id, 240, 360, BOOK_L);
        _next(1);
        if (enrolled) hook.sync(NFT);
        _move(-600, 600, 10);
        _wiggle(24);
        _at(_vaultRace().end + 1);
        vault.accrue();
        if (enrolled) hook.settle(NFT);
        _at(_now() + 14 weeks);
        vault.releasePay();
        v = _vaultState();
        (outsideCum,) = lens.series(NFT);
    }

    function test_anOutsideCard_neverMintsBurnsOrVestsAnything() public {
        uint256 s = vm.snapshotState();
        (VaultState memory a, int256 outside) = _sideBySide(true);
        vm.revertToStateAndDelete(s);
        (VaultState memory b, int256 none) = _sideBySide(false);
        console2.log("vault pay mark, outside record");
        console2.logInt(a.payMark);
        console2.logInt(outside);
        assertTrue(outside != 0, "the book was scored");
        assertGt(a.payMark, 0, "the vault was paid in both worlds");
        assertEq(none, 0);
        assertEq(a.supply, b.supply, "supply");
        assertEq(a.curator, b.curator, "vested pay");
        assertEq(a.escrow, b.escrow, "escrow");
        assertEq(a.payMark, b.payMark, "pay mark");
        assertEq(a.payLast, b.payLast, "series level the vault last paid on");
        assertEq(a.cum, b.cum, "the vault's record");
        assertEq(a.seriesMark, b.seriesMark);
        assertEq(a.cards, b.cards);
        assertEq(a.lastCard, b.lastCard, "the vault's card, to the wei");
        assertEq(a.tranches, b.tranches, "the vesting tranches");
    }

    function test_onlyTheOwnerOrItsOperator_mayEnrolABook() public {
        uint256 id = _mint(lp, -600, 600, BOOK_L);
        _next(1);
        vm.prank(address(0xBAD));
        vm.expectRevert(RefereeHook.NotApproved.selector);
        hook.enrolPositions(hkey, NFT);
        vm.prank(NFT);
        posm.approve(address(0xA99), id);
        vm.prank(address(0xA99));
        vm.expectRevert(RefereeHook.NotApproved.selector);
        hook.enrolPositions(hkey, NFT);
        vm.prank(NFT);
        assertEq(hook.enrolPositions(hkey, NFT), 1, "the owner itself");
    }

    function test_aStrangerCannotUseTheArrakisRouteForABook() public {
        _mint(lp, -600, 600, BOOK_L);
        _next(1);
        vm.expectRevert();
        hook.enrol(hkey, NFT);
    }

    function test_aBookChangedInThisBlock_cannotEnrol_soAFlashCannotFakeItsShare() public {
        uint256 dust = _mint(lp, -600, 600, 1e12);
        _next(1);
        vm.prank(NFT);
        vm.expectRevert(RefereeHook.Refused.selector);
        lp.enrol(IRefereeEnrol(address(hook)), hkey);
        uint256 big = _mint(lp, -600, 600, 50e18);
        vm.prank(NFT);
        vm.expectRevert(RefereeHook.Refused.selector);
        lp.enrol(IRefereeEnrol(address(hook)), hkey);
        vm.prank(NFT);
        lp.burn(hkey, big);
        _next(1);
        vm.prank(NFT);
        vm.expectRevert(RefereeHook.Refused.selector);
        lp.enrol(IRefereeEnrol(address(hook)), hkey);
        (uint256 a, uint256 b) = positions.book(NFT);
        assertEq(a, dust);
        assertEq(b, 0, "the burned token left the book");
    }

    function test_aMoveToDust_opensNoRace_andAnIdleSeatAddsNoSwapWork() public {
        uint256 id = _mint(lp, -600, 600, BOOK_L);
        _next(1);
        _enrolBook(lp);
        _next(HZN + 1);
        _moveBook(lp, id, 0, 600, 1e12);
        _next(1);
        vm.expectRevert(RaceLib.Refused.selector);
        hook.sync(NFT);
        assertEq(lens.seat(hid, 1).ticks[0], -600, "the seat keeps its last snapshot");
        assertEq(_racing(), 0, "nothing races, so no swap reads the seat");
    }

    function test_aRaceOpensOnlyInALaterBlock() public {
        uint256 id = _mint(lp, -600, 600, BOOK_L);
        _next(1);
        _enrolBook(lp);
        _next(HZN + 1);
        _moveBook(lp, id, 0, 600, BOOK_L);
        vm.expectRevert(RaceLib.Refused.selector);
        hook.sync(NFT);
        _next(1);
        hook.sync(NFT);
        assertEq(lens.race(hid, 1).flags & Layout.F_OPEN, Layout.F_OPEN);
    }

    function test_theVaultsSeat_cannotBeTakenOrEvictedByABook() public {
        _mint(lp, -600, 600, 500e18);
        _next(1);
        assertEq(_enrolBook(lp), 1, "a huge book still takes seat 1");
        PositionLP b = _operator(NFT2);
        _mint(b, -600, 600, 500e18);
        _next(1);
        assertEq(_enrolBook(b), 2);
        PositionLP c = _operator(address(0xC3));
        _mint(c, -600, 600, 5000e18);
        _next(1);
        uint256 seat = _enrolBook(c);
        assertTrue(seat == 1 || seat == 2, "displacement only ever takes seat 1 or 2");
        assertEq(lens.seat(hid, 0).owner, address(vault));
        vm.expectRevert(RefereeHook.Refused.selector);
        hook.evict(address(vault));
        vm.prank(address(vault));
        vm.expectRevert();
        hook.enrolPositions(hkey, address(vault));
    }

    function test_aTransferMidRace_keepsTheRace_thenTheSeatIsFree() public {
        uint256 id = _mint(lp, -600, 600, BOOK_L);
        _next(1);
        _enrolBook(lp);
        _next(HZN + 1);
        id = _moveBook(lp, id, 0, 600, BOOK_L);
        _next(1);
        hook.sync(NFT);
        _wiggle(4);
        vm.prank(NFT);
        posm.transferFrom(NFT, NFT2, id);
        (uint256 a,) = positions.book(NFT);
        assertEq(a, 0, "a transfer unsubscribes: the token left the book");
        _wiggle(4);
        assertEq(_racing() & 2, 2, "the race runs on to its horizon");
        vm.expectRevert(RefereeHook.RaceOpen.selector);
        hook.evict(NFT);
        _at(lens.race(hid, 1).end + 1);
        hook.evict(NFT);
        assertEq(lens.seat(hid, 1).owner, address(0));
        assertEq(lens.cards(NFT), 1, "the race was closed and scored first");
    }

    function test_aBurnOrAnEmptyBook_isHeld_thenEvictable() public {
        uint256 id = _mint(lp, -600, 600, BOOK_L);
        _next(1);
        _enrolBook(lp);
        _next(HZN + 1);
        id = _moveBook(lp, id, 0, 600, BOOK_L);
        _next(1);
        hook.sync(NFT);
        vm.prank(NFT);
        lp.burn(hkey, id);
        _wiggle(2);
        assertEq(lens.race(hid, 1).flags & Layout.F_HELD, Layout.F_HELD, "no gain once the position is gone");
        vm.expectRevert(RefereeHook.RaceOpen.selector);
        hook.evict(NFT);
        RefereeLens.Card memory c = _closeBook(NFT);
        assertEq(c.flags & Layout.F_HELD, Layout.F_HELD);
        hook.evict(NFT);
        assertEq(PoolId.unwrap(lens.poolOf(NFT)), bytes32(0));
    }

    function test_aLiveBook_cannotBeEvicted() public {
        _mint(lp, -600, 600, BOOK_L);
        _next(1);
        _enrolBook(lp);
        vm.expectRevert(RefereeHook.NotSmall.selector);
        hook.evict(NFT);
    }

    function test_anOwnerOfTheOtherLiquidity_canWashItsOwnOutsideRecord() public {
        _lpd(hkey, minU, maxU, -20e18, S_FULL);
        uint256 id = _mint(lp, -900, 1500, BOOK_L);
        _next(1);
        _enrolBook(lp);
        _next(HZN + 1);
        id = _moveBook(lp, id, 0, 600, BOOK_L);
        _next(1);
        hook.sync(NFT);
        _closeBook(NFT);
        id = _moveBook(lp, id, 240, 360, BOOK_L);
        _next(1);
        hook.sync(NFT);
        (uint256 w0, uint256 w1) = _wallet();
        for (uint256 i; i < 40; i++) {
            _next(10 minutes);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? int24(350) : int24(250)));
        }
        _swTo(hkey, hid, _sq(300));
        int256 washed = _pnl(w0, w1, _sq(300));
        RefereeLens.Card memory c = _closeBook(NFT);
        console2.log("washed outside race: verdict, cons, the wash's own result");
        console2.log(c.verdict);
        console2.logInt(c.cons);
        console2.logInt(washed);
        assertEq(c.verdict, Layout.WIN, "a wash can write a win");
        assertEq(c.flags & Layout.F_UNPAID, Layout.F_UNPAID, "which pays nothing to anyone");
    }

    function _swapGas(uint256 mode) internal returns (uint256 g) {
        uint256 id = _mint(lp, -900, 1500, BOOK_L);
        _next(1);
        if (mode != 0) _enrolBook(lp);
        _next(HZN + 1);
        _moveBook(lp, id, 0, 600, BOOK_L);
        _next(1);
        if (mode == 2) hook.sync(NFT);
        _next(12);
        _sw(hkey, true, -1e16);
        _next(12);
        swap(hkey, false, -1e16, "");
        g = vm.lastCallGas().gasTotalUsed;
    }

    function test_gas_anIdleBookAddsNothing_aRacingBookAddsItsSeat() public {
        uint256 s = vm.snapshotState();
        uint256 none = _swapGas(0);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        uint256 idle = _swapGas(1);
        vm.revertToStateAndDelete(s);
        uint256 racing = _swapGas(2);
        console2.log("swap gas: no book, idle book, racing book", none, idle, racing);
        assertEq(idle, none, "an idle seat is never read in a swap");
        assertGt(racing, none);
        assertLe(racing - none, 100_000, "one racing book seat");
    }

    function test_aLargeBook_isNotDisplacedByASmallerOne() public {
        _mint(lp, -600, 600, 50e18);
        PositionLP b = _operator(NFT2);
        _mint(b, -600, 600, 50e18);
        _next(1);
        _enrolBook(lp);
        _enrolBook(b);
        PositionLP c = _operator(address(0xC3));
        _mint(c, -600, 600, 90e18);
        _next(1);
        vm.prank(address(0xC3));
        vm.expectRevert(RefereeHook.SeatsFull.selector);
        c.enrol(IRefereeEnrol(address(hook)), hkey);
    }
}
