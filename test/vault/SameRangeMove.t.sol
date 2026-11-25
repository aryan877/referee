// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract SameRangeMoveTest is AttackBase {
    function _world() internal {
        _bootVault(-1200, 1200, 10e18);
        _next(HZN + 1);
        _swTo(hkey, hid, _sq(0));
        _rotate(0);
        _next(HZN + 1);
    }

    function _swings(uint256 n, int24 amp) internal {
        for (uint256 i; i < n; i++) {
            _next(600);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? amp : -amp));
        }
        _next(600);
        _swTo(hkey, hid, _sq(0));
    }

    function test_reCommittingTheSameRange_withNoFeesInTheRace_costsOnlyRounding() public {
        _world();
        _move(-1200, 1200, 10);
        RefereeLens.Card memory c = _settleVault();
        assertEq(c.verdict, 2);
        assertLt(c.trade, 0, "rounds against the curator");
        assertGe(c.trade, -10, "by a few parts in 1e18");
    }

    function test_reCommittingTheSameRange_costsTheSideRangesShareOfTheFees() public {
        _world();
        ScoredVault.ExecOut memory o = _move(-1200, 1200, 10);
        RefereeLens.Race memory r = _vaultRace();
        assertGt(r.twinL[0], o.liquidity, "the twin keeps the whole value in the old range");
        assertGt(o.sideLiquidity, 0, "fees earned before the move went to a side range");
        _swings(24, 300);
        (uint256 realFee0, uint256 realFee1) = lens.realFees(hid, 0);
        (uint256 twinFee0, uint256 twinFee1) = lens.twinTrade(hid, 0);
        assertLt(realFee0, twinFee0, "the side range earned less than the twin's share");
        assertLt(realFee1, twinFee1);
        uint256 shortfall = (twinFee0 - realFee0) + (twinFee1 - realFee1);
        RefereeLens.Card memory c = _settleVault();
        assertEq(c.verdict, 2);
        assertGe(c.trade, -5e12, "under 0.0005% of the vault");
        assertApproxEqRel(uint256(-c.trade), shortfall * 1e18 / c.realValue, 0.1e18, "the loss is the fee shortfall");
    }
}
