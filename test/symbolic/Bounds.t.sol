// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {CreditMath} from "../../src/core/libraries/CreditMath.sol";
import {PayMath} from "../../src/vault/libraries/PayMath.sol";

contract BoundsSpec is Test {
    function check_credit_consWithinCapUnlessThin(uint128 part, uint128 lk, uint128 denom, uint128 liq) public pure {
        vm.assume(lk > 0 && denom >= lk && liq > 0);
        (uint256 tw, uint256 cons, uint256 capd, bool thin) = CreditMath.twinCredits(part, lk, denom, liq);
        uint256 pw = uint256(part) * lk / liq;
        uint256 fl = pw > tw ? pw : tw;
        assert(tw <= part);
        assert(cons >= fl);
        assert(cons <= fl + 1);
        assert(capd <= cons);
        if (thin) {
            assert(2 * fl > 3 * tw);
            assert(capd == tw + (tw + 1) / 2);
        } else {
            assert(2 * fl <= 3 * tw);
            assert(capd == cons);
        }
    }

    function check_credit_capBindsOnlyNearTheExactCondition(uint8 x, uint8 denom, uint8 liq) public pure {
        vm.assume(x > 0 && denom > 0 && liq > 0);
        (,,, bool thin) = CreditMath.twinCredits(x, 1, denom, liq);
        unchecked {
            uint256 xd = uint256(x) * denom;
            uint256 xl = uint256(x) * liq;
            uint256 ld = uint256(liq) * denom;
            if (2 * xd >= 3 * xl + 2 * ld) assert(thin);
            if (thin) assert(2 * xd + 3 * ld > 3 * xl);
        }
    }

    function check_pay_nextLowersByFiveTimesClawbackAndPaysAFifthOfAnyRise(int64 mark, int64 cum, uint64 got)
        public
        pure
    {
        (int256 m, uint256 v) = PayMath.nextMark(mark, cum, got);
        int256 lowered = int256(mark) - 5 * int256(uint256(got));
        if (cum > lowered) {
            uint256 rise = uint256(int256(cum) - lowered);
            assert(m == cum);
            assert(5 * v <= rise && rise < 5 * v + 5);
        } else {
            assert(m == lowered);
            assert(v == 0);
        }
    }

    function check_pay_netPayAtMostOneFifthOfHighestGain(int8 mark, int8 cum, uint8 paid, uint8 got, int8 high)
        public
        pure
    {
        vm.assume(5 * int256(uint256(paid)) <= mark && mark <= high);
        vm.assume(got <= paid);
        (int256 m, uint256 v) = PayMath.nextMark(mark, cum, got);
        int256 net = int256(uint256(paid)) - int256(uint256(got)) + int256(v);
        assert(5 * net <= m);
        assert(m <= (cum > high ? int256(cum) : int256(high)));
    }

    function check_pay_aCappedMintKeepsNetPayAtMostOneFifth(
        int8 mark,
        int8 cum,
        uint8 paid,
        uint8 got,
        int8 high,
        uint8 minted
    ) public pure {
        vm.assume(5 * int256(uint256(paid)) <= mark && mark <= high);
        vm.assume(got <= paid);
        (int256 m, uint256 v) = PayMath.nextMark(mark, cum, got);
        vm.assume(minted <= v);
        int256 net = int256(uint256(paid)) - int256(uint256(got)) + int256(uint256(minted));
        assert(5 * net <= m);
        assert(m <= (cum > high ? int256(cum) : int256(high)));
    }

    function check_pay_clawbackAtMostOneFifthOfTheFall(uint64 fall, int64 cum) public pure {
        int256 last = int256(cum) + int256(uint256(fall));
        uint256 want = PayMath.clawbackDue(last, cum);
        assert(5 * want <= fall);
        assert(5 * (want + 1) > fall);
        assert(PayMath.clawbackDue(cum, last) == 0);
    }
}
