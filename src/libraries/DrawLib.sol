// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

library DrawLib {
    uint256 internal constant MIN_WAIT = 10;
    uint256 internal constant MAX_WAIT = 200;
    uint256 internal constant WINDOW = 30;
    uint256 internal constant LAPSE = MAX_WAIT + WINDOW + 1;
    uint256 internal constant ODDS = 24;
    uint256 internal constant P_DUE = type(uint256).max / ODDS;

    function commitId(address vault, uint256 nonce, uint256 c) internal pure returns (bytes32) {
        return keccak256(abi.encode(vault, nonce, c));
    }

    function draw(uint256 c, bytes32 id, uint256 cur) internal view returns (uint256 n) {
        uint256 last = cur < c + MAX_WAIT ? cur : c + MAX_WAIT - 1;
        uint256 p = P_DUE;
        bool hit;
        assembly ("memory-safe") {
            let f := mload(0x40)
            mstore(add(f, 0x20), id)
            for { n := add(c, MIN_WAIT) } iszero(gt(n, last)) { n := add(n, 1) } {
                mstore(f, blockhash(sub(n, 1)))
                if lt(keccak256(f, 0x40), p) {
                    hit := 1
                    break
                }
            }
        }
        if (!hit) n = 0;
    }
}
