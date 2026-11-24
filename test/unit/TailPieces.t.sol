// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeReplay} from "../../src/RefereeReplay.sol";

contract TailPieceHarness is RefereeReplay {
    constructor() RefereeReplay(address(0)) {}

    struct In {
        uint256 ticks;
        uint256 live;
        uint256 rh;
        uint256 lk;
        uint256 g;
        uint256 lMin;
        uint256 lMax;
    }

    struct Got {
        int256 d;
        uint256 trade;
    }

    function _got(Arms memory a, uint256 lk) internal pure returns (Got memory o) {
        o.d = int256(a.real) - int256(a.cons);
        o.trade = FullMath.mulDiv(a.growth[0], lk, 1 << 128) + a.leftOutTrade;
    }

    /// One piece of a tail over [lMin, lMax]: the replay's own crediting of it at the depth it picks.
    function piece(In memory p) external pure returns (Got memory) {
        Arms memory a = _arms(p.ticks, 1, p.live, p.rh, 0, false);
        _flush(Seg(1 << 96, 1 << 96, 0, p.lMin, p.lMax, p.g, _key(a, 0)), a, true);
        return _got(a, p.lk);
    }

    /// A replayed step over the same price at the one depth `lMin`: a piece with no spread is that step.
    function step(In memory p) external pure returns (Got memory) {
        Arms memory a = _arms(p.ticks, 1, p.live, p.rh, 0, false);
        _flush(Seg(1 << 96, 1 << 96, 0, p.lMin, p.lMin, p.g, _key(a, 0)), a, true);
        return _got(a, p.lk);
    }
}

/// A piece of a tail is scored at one depth from the liquidity range it saw: at its least where the owner holds at
/// least the twin's, at its most where the twin holds more. That depth is the one least favourable to the owner, so a
/// piece never scores the owner above any replayed step inside it.
contract TailPiecesTest is Test {
    TailPieceHarness h;

    function setUp() public {
        h = new TailPieceHarness();
    }

    function _ticks() internal pure returns (uint256) {
        return uint256(uint24(int24(-600))) | (uint256(uint24(int24(600))) << 24);
    }

    /// The twin on [-600, 600] with `lk`, encoded as the race stores it.
    function _hot(uint256 lk) internal pure returns (uint256) {
        uint256 e = lk;
        uint256 sh;
        while (e >> 72 != 0) {
            e >>= 1;
            sh++;
        }
        return _ticks() | (((sh << 72) | e) << 96);
    }

    function _in(uint256 lr, uint256 lk, uint256 g, uint256 lMin, uint256 lMax)
        internal
        pure
        returns (TailPieceHarness.In memory)
    {
        return TailPieceHarness.In(_ticks(), lr, _hot(lk), lk, g, lMin, lMax);
    }

    /// forge-config: deep.fuzz.runs = 2048
    function testFuzz_aPiece_neverScoresTheOwnerAboveAStepInsideIt(
        uint256 lr,
        uint256 lk,
        uint256 lMin,
        uint256 spread,
        uint256 at,
        uint256 g
    ) public view {
        lr = bound(lr, 0, 1e22);
        lk = bound(lk, 0, 2 ** 72 - 1);
        lMin = bound(lMin, lr, lr + 1e22);
        uint256 lMax = lMin + bound(spread, 0, lMin);
        uint256 l = bound(at, lMin, lMax);
        g = bound(g, 1e30, 1e36);
        if (lr == 0 && lk == 0) return;
        TailPieceHarness.Got memory p = h.piece(_in(lr, lk, g, lMin, lMax));
        TailPieceHarness.Got memory s = h.step(_in(lr, lk, g, l, l));
        assertLe(p.d, s.d + 2, "the piece's gain over the twin's strict credit is never above the step's");
        assertGe(p.trade + 2, s.trade, "and the twin's trade credit never below it");
    }

    function test_aPiece_takesItsLeastDepth_whereTheOwnerHoldsMore() public view {
        TailPieceHarness.Got memory p = h.piece(_in(3e18, 1e18, 1e33, 4e18, 9e18));
        TailPieceHarness.Got memory s = h.step(_in(3e18, 1e18, 1e33, 4e18, 4e18));
        assertEq(p.d, s.d);
        assertEq(p.trade, s.trade);
    }

    function test_aPiece_takesItsMostDepth_whereTheTwinHoldsMore() public view {
        TailPieceHarness.Got memory p = h.piece(_in(1e18, 9e18, 1e33, 2e18, 6e18));
        TailPieceHarness.Got memory s = h.step(_in(1e18, 9e18, 1e33, 6e18, 6e18));
        assertEq(p.d, s.d);
        assertEq(p.trade, s.trade);
    }
}
