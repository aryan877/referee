// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

library PayMath {
    uint256 internal constant PAY_PIPS = 200_000;
    uint256 internal constant PIPS = 1e6;
    uint256 internal constant PAY_DIVISOR = PIPS / PAY_PIPS;
    uint256 internal constant ONE = 1e18;

    function clawbackDue(int256 last, int256 cum) internal pure returns (uint256) {
        if (cum >= last) return 0;
        unchecked {
            return uint256(last - cum) / PAY_DIVISOR;
        }
    }

    function nextMark(int256 mark, int256 cum, uint256 got) internal pure returns (int256 m, uint256 v) {
        unchecked {
            m = mark - int256(got * PAY_DIVISOR);
            if (cum > m) {
                v = uint256(cum - m) / PAY_DIVISOR;
                m = cum;
            }
        }
    }
}
