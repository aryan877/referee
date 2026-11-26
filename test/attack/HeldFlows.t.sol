// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {AttackBase} from "../utils/AttackBase.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockArrakisModule} from "../mocks/MockArrakisModule.sol";

contract HeldFlowsTest is AttackBase {
    uint256 constant LV = 1000e18;
    uint256 constant TOL = 1000;

    struct Flow {
        uint256 deposit;
        uint256 exitPct;
        int256 amt;
        bool redrive;
    }

    struct Out {
        RefereeLens.Card card;
        int256 delta;
        int256 minted;
        uint256 base;
        uint256 drawdown;
        uint160[16] path;
    }

    function _close() internal returns (Out memory o) {
        _at(_vaultRace().end + 1);
        uint256 s = vault.totalSupply();
        uint256 cs = vault.commitSupply();
        o.base = s < cs ? s : cs;
        (int256 c0,) = lens.series(address(vault));
        vault.accrue();
        (int256 c1,) = lens.series(address(vault));
        o.delta = c1 - c0;
        o.minted = int256(vault.totalSupply()) - int256(s);
        o.card = lens.card(address(vault), lens.cards(address(vault)) - 1);
        o.drawdown = vault.drawdown();
    }

    function _ppm(Out memory o) internal pure returns (int256) {
        return o.minted * 1e6 / int256(o.base);
    }

    function _rate(Out memory o) internal pure returns (int256) {
        return o.minted * 1e18 / int256(o.base);
    }

    /// Equal up to rounding: a step whose fee is a few wei can round its THIN test the other way once rescaled to the
    /// opening size, which sets THIN and LEFT_OUT and cuts the gain cap by twenty times those wei; the delta and pay
    /// bounds below hold either way.
    function _same(Out memory a, Out memory b, string memory what) internal pure {
        uint256 dust = Layout.F_THIN | Layout.F_LEFT_OUT;
        assertEq(a.card.verdict, b.card.verdict, string.concat(what, ": verdict"));
        assertEq(a.card.flags | dust, b.card.flags | dust, string.concat(what, ": flags, up to a dust step's THIN"));
        assertApproxEqAbs(a.delta, b.delta, TOL, string.concat(what, ": delta"));
        assertApproxEqAbs(a.card.trade, b.card.trade, TOL, string.concat(what, ": fair result"));
        assertApproxEqAbs(a.drawdown, b.drawdown, TOL, string.concat(what, ": drawdown"));
        assertApproxEqAbs(_rate(a), _rate(b), TOL, string.concat(what, ": pay per share"));
    }

    function _vault(uint256 others) internal {
        _world(3000, 60, 600, others);
        _deposit(BOB, 990e18);
        _raceTheLaunch();
    }

    function _hunt(uint256 others, int24 lo, int24 hi, int24 d, int24 endTick, Flow memory f, uint160[16] memory path)
        internal
        returns (Out memory o)
    {
        _vault(others);
        _move(lo, hi, 10);
        (uint160 s0, int24 t0) = _spot();
        uint256 whale = f.deposit * vault.totalSupply();
        if (whale != 0) _deposit(ALICE, whale);
        if (f.exitPct != 0) _withdraw(BOB, vault.balanceOf(BOB) * f.exitPct / 100);
        for (uint256 i; i < 16; i++) {
            _next(1 hours);
            if (f.redrive) _swTo(hkey, hid, path[i]);
            else if (f.amt != 0) _sw(hkey, i % 2 == 1, f.amt);
            else _swTo(hkey, hid, _sq(i % 2 == 0 ? t0 + d : t0 - d));
            (o.path[i],) = _spot();
        }
        _next(60);
        _swTo(hkey, hid, s0);
        _next(60);
        if (whale != 0) _withdraw(ALICE, whale);
        _next(60);
        _swTo(hkey, hid, _sq(endTick));
        Out memory c = _close();
        (o.card, o.delta, o.minted, o.base) = (c.card, c.delta, c.minted, c.base);
    }

    function _heldDeposits(uint256 others, int24 lo, int24 hi, int24 d, int24 endTick, uint256[3] memory ks) internal {
        uint160[16] memory none;
        uint256 s = vm.snapshotState();
        Out memory b = _hunt(others, lo, hi, d, endTick, Flow(0, 0, 0, false), none);
        vm.revertToStateAndDelete(s);
        assertEq(b.card.verdict, 1, "a win");
        assertGt(b.minted, 0, "and paid");
        console2.log("pay with no deposit, ppm of the pay base");
        console2.logInt(_ppm(b));
        for (uint256 j; j < 3; j++) {
            s = vm.snapshotState();
            Out memory a = _hunt(others, lo, hi, d, endTick, Flow(ks[j], 0, 0, false), none);
            vm.revertToStateAndDelete(s);
            console2.log("deposit, times the vault; pay with it, ppm (before the fix it fell)", ks[j]);
            console2.logInt(_ppm(a));
            _same(a, b, "a deposit held through the swaps");
        }
    }

    /// hunt.py A, 2x pool, -1200..1200, swings of 120 ticks: before the fix 482 ppm fell to 0 at 1x (port).
    function test_huntA_aHeldDeposit_2xPool_wideMove_changesNothingBeyondRounding() public {
        _heldDeposits(2 * LV, -1200, 1200, 120, 900, [uint256(1), 5, 20]);
    }

    /// hunt.py A, 2x pool, -300..900, swings of 200 ticks: before, 870 ppm fell to 685 at 1x and 0 at 2x (port).
    function test_huntA_aHeldDeposit_2xPool_skewedMove_changesNothingBeyondRounding() public {
        _heldDeposits(2 * LV, -300, 900, 200, 900, [uint256(1), 2, 20]);
    }

    /// hunt.py A, 10x pool, -600..600, swings of 200 ticks: before, 464 ppm fell to 0 at 20x, a scored loss at 20x
    /// in the reviewer's run (port).
    function test_huntA_aHeldDeposit_10xPool_changesNothingBeyondRounding() public {
        _heldDeposits(10 * LV, -600, 600, 200, 700, [uint256(5), 10, 20]);
    }

    /// hunt2.py: fixed-size swaps move the price less in a deeper pool, so a deposit changes the market itself. Along
    /// the same prices the score does not move.
    function test_huntA2_fixedSizeSwaps_reDrivenAlongTheSamePrices_changeNothingBeyondRounding() public {
        uint160[16] memory none;
        uint256 s = vm.snapshotState();
        Out memory b = _hunt(2 * LV, -1200, 1200, 0, 900, Flow(0, 0, -6e20, false), none);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory raw = _hunt(2 * LV, -1200, 1200, 0, 900, Flow(5, 0, -6e20, false), none);
        vm.revertToStateAndDelete(s);
        Out memory a = _hunt(2 * LV, -1200, 1200, 0, 900, Flow(5, 0, 0, true), b.path);
        console2.log("pay, ppm: no deposit; 5x deposit, same swap sizes; 5x deposit, same prices");
        console2.logInt(_ppm(b));
        console2.logInt(_ppm(raw));
        console2.logInt(_ppm(a));
        assertGt(b.minted, 0, "a paid win");
        _same(a, b, "a deposit along the same prices");
    }

    /// hunt3.py: an exit right after the move. Before the fix 266 ppm per share rose to 374 at 50% and 530 at 99% (port).
    function test_huntA3_aLargeExitAfterTheMove_changesNothingBeyondRounding() public {
        uint160[16] memory none;
        uint256 s = vm.snapshotState();
        Out memory b = _hunt(2 * LV, -600, 600, 200, 700, Flow(0, 0, 0, false), none);
        vm.revertToStateAndDelete(s);
        assertGt(b.minted, 0, "a paid win");
        console2.log("pay per share with no exit, ppm");
        console2.logInt(_ppm(b));
        uint256[3] memory pct = [uint256(50), 90, 99];
        for (uint256 j; j < 3; j++) {
            s = vm.snapshotState();
            Out memory a = _hunt(2 * LV, -600, 600, 200, 700, Flow(0, pct[j], 0, false), none);
            vm.revertToStateAndDelete(s);
            console2.log("exit, %; pay per remaining share, ppm (before the fix it rose)", pct[j]);
            console2.logInt(_ppm(a));
            _same(a, b, "an exit after the move");
        }
    }

    struct Fz {
        uint256 r;
        uint256 n;
        int256 d;
        uint256 kind;
        uint256 at;
        uint256 out;
        uint256 whale;
        int24 t0;
        uint160 s0;
    }

    function _fzFlow(Fz memory z, uint256 i) internal {
        if (i == z.at) {
            if (z.kind >= 2) {
                uint256 w = vault.balanceOf(BOB) * (1 + (z.r >> 80) % 99) / 100;
                _withdraw(BOB, w);
                if (z.kind == 3) z.whale = w;
            } else {
                z.whale = vault.totalSupply() * (1 + (z.r >> 64) % 2000) / 100;
                _deposit(ALICE, z.whale);
            }
        }
        if (i == z.out && z.whale != 0) {
            if (z.kind == 0) _withdraw(ALICE, z.whale);
            if (z.kind == 3) _deposit(BOB, z.whale);
            if (z.kind != 1) z.whale = 0;
        }
    }

    function _fz(uint256 r, bool flow) internal returns (Out memory o) {
        uint256[3] memory depth = [uint256(1), 2, 10];
        _vault(depth[r % 3] * LV);
        int24[10] memory mv =
            [int24(-1200), 1200, int24(-300), 900, int24(-600), 600, int24(-900), 300, int24(-240), 1140];
        uint256 m = 2 * ((r >> 8) % 5);
        _move(mv[m], mv[m + 1], 10);
        Fz memory z;
        z.r = r;
        (z.s0, z.t0) = _spot();
        z.n = 8 + (r >> 16) % 9;
        z.d = int256(60 + (r >> 24) % 241);
        z.kind = (r >> 40) % 4;
        z.at = (r >> 48) % z.n;
        z.out = z.at + 1 + (r >> 56) % (z.n - z.at);
        for (uint256 i; i <= z.n; i++) {
            if (i != 0) _next(1);
            if (flow) _fzFlow(z, i);
            if (i == z.n) break;
            _next(1 hours);
            int256 u = int256(uint256(keccak256(abi.encode(r, i))) % uint256(2 * z.d + 1)) - z.d;
            _swTo(hkey, hid, _sq(z.t0 + int24(u)));
        }
        _next(60);
        _swTo(hkey, hid, z.s0);
        _next(60);
        _swTo(hkey, hid, _sq(z.t0 + int24(int256((r >> 96) % 1801) - 900)));
        o = _close();
        if (flow && z.kind == 1 && z.whale != 0) _withdraw(ALICE, z.whale);
    }

    /// Any deposit of 0.01x to 20x the supply, or exit of 1% to 99% of a holder, made after the move, held to any later
    /// swing (or past the close), with swings of 60 to 300 ticks along one price path: the race's verdict, flags, delta,
    /// fair result, drawdown and pay per share are those of the same race with no flow, up to rounding.
    function testFuzz_flowsAfterTheMove_keepTheVerdict_andFlagsDeltaAndPayUpToRounding(uint256 seed) public {
        uint256 r = uint256(keccak256(abi.encode(seed)));
        uint256 s = vm.snapshotState();
        Out memory b = _fz(r, false);
        vm.revertToStateAndDelete(s);
        Out memory a = _fz(r, true);
        _same(a, b, "a flow after the move");
    }

    function _atTheCommit(uint256 k, bool leaveAfterTheMove) internal returns (Out memory o) {
        _vault(2 * LV);
        uint256 whale = k * vault.totalSupply();
        if (whale != 0) _deposit(ALICE, whale);
        _move(-1200, 1200, 10);
        if (whale != 0 && leaveAfterTheMove) _withdraw(ALICE, whale);
        (uint160 s0, int24 t0) = _spot();
        for (uint256 i; i < 16; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? t0 + 120 : t0 - 120));
        }
        _next(60);
        _swTo(hkey, hid, s0);
        _next(60);
        _swTo(hkey, hid, _sq(900));
        o = _close();
    }

    /// A holder in the vault at the commit that leaves right after the move is part of the move: the race scores as the
    /// larger vault. It must be in before the commit, since deposits are refused from the commit to the move.
    function test_aHolderPresentAtTheCommit_thatLeavesAfterTheMove_countsInTheRacesSize_stated() public {
        uint256 s = vm.snapshotState();
        Out memory b = _atTheCommit(0, false);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory stay = _atTheCommit(1, false);
        vm.revertToStateAndDelete(s);
        Out memory a = _atTheCommit(1, true);
        console2.log("pay, ppm: no holder; a 1x holder that stays; a 1x holder that leaves after the move");
        console2.logInt(_ppm(b));
        console2.logInt(_ppm(stay));
        console2.logInt(_ppm(a));
        assertEq(a.card.flags, stay.card.flags, "scored as the vault that moved");
        assertApproxEqAbs(a.delta, stay.delta, TOL, "the same race as if it stayed");
        assertGt(b.minted, 0, "without it, a paid win");
        assertEq(a.minted, 0, "with it, the larger vault's pay: none in this pool");
    }

    function _aroundTheMove(uint256 pct, bool back) internal returns (Out memory o) {
        _vault(LV);
        uint256 c = _commitAt(-1200, 1200, 10);
        uint256 out = vault.balanceOf(BOB) * pct / 100;
        if (out != 0) _withdraw(BOB, out);
        _rollTo(c + 10);
        _exec(EXEC);
        if (out != 0 && back) _deposit(BOB, out);
        (uint160 s0, int24 t0) = _spot();
        for (uint256 i; i < 16; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? t0 + 120 : t0 - 120));
        }
        _next(60);
        _swTo(hkey, hid, s0);
        _next(60);
        _swTo(hkey, hid, _sq(900));
        o = _close();
    }

    /// A holder that leaves after the commit and returns right after the move is not part of the move: the race scores
    /// as the smaller vault, and the pay base is the smaller supply.
    function test_aHolderThatLeavesAfterTheCommit_andReturnsAfterTheMove_scoresTheSmallerVault_stated() public {
        uint256 s = vm.snapshotState();
        Out memory b = _aroundTheMove(0, false);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory gone = _aroundTheMove(90, false);
        vm.revertToStateAndDelete(s);
        Out memory a = _aroundTheMove(90, true);
        console2.log("pay, ppm of each pay base: no exit; 90% out for good; 90% out and back after the move");
        console2.logInt(_ppm(b));
        console2.logInt(_ppm(gone));
        console2.logInt(_ppm(a));
        console2.log("pay shares: no exit; out and back", uint256(b.minted), uint256(a.minted));
        assertEq(a.card.flags, gone.card.flags, "scored as the vault that moved");
        assertApproxEqAbs(a.delta, gone.delta, TOL, "the same race as if it never came back");
        assertEq(b.minted, 0, "the whole vault's win pays nothing in this 1x pool");
        assertApproxEqAbs(a.minted, gone.minted, 1e6, "the tenth that moved is paid as if the rest never came back");
        assertGt(a.minted, 0);
        console2.log("pay, ppm of the whole supply after the return", uint256(a.minted) * 1e6 / vault.totalSupply());
    }

    /// The NFT adapter refuses an owner whose NFTs changed in this block; an Arrakis module has no such check, so liquidity
    /// added and taken out again around `enrol` meets the 2% enrol share. Evidence only: the module's card is unpaid.
    function test_anArrakisModule_meetsTheEnrolShareWithLiquidityAddedThisBlock_stated() public {
        _world(3000, 60, 1200, 20e18);
        MockArrakisModule m = new MockArrakisModule(manager, hkey, false, true, 300_000);
        arrakisFactory.add(address(m), false);
        MockERC20(Currency.unwrap(currency0)).transfer(address(m), 1e27);
        MockERC20(Currency.unwrap(currency1)).transfer(address(m), 1e27);
        MockArrakisModule.Range[] memory rg = new MockArrakisModule.Range[](1);
        rg[0] = MockArrakisModule.Range(-1200, 1200);
        uint128[] memory l = new uint128[](1);
        l[0] = 1e15;
        m.place(rg, l);
        _next(12);
        vm.expectRevert();
        hook.enrol(hkey, address(m));
        l[0] = 8e18;
        m.place(rg, l);
        hook.enrol(hkey, address(m));
        l[0] = 1e15;
        m.place(rg, l);
        assertEq(lens.seat(hid, 1).owner, address(m), "seated on liquidity that lived inside one block");
    }
}
