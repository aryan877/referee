// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

library DrawLib {
    uint256 internal constant MIN_WAIT = 10;
    uint256 internal constant MAX_WAIT = 200;
    uint256 internal constant WINDOW = 30;
    uint256 internal constant LAPSE = MAX_WAIT + WINDOW + 1;
    uint256 internal constant ODDS = 24;
    uint256 internal constant DUE_BELOW = type(uint256).max / ODDS;

    function commitId(address vault, uint256 nonce, uint256 commitBlock) internal pure returns (bytes32) {
        return keccak256(abi.encode(vault, nonce, commitBlock));
    }

    function draw(uint256 commitBlock, bytes32 id, uint256 currentBlock) internal view returns (uint256 n) {
        uint256 last = currentBlock < commitBlock + MAX_WAIT ? currentBlock : commitBlock + MAX_WAIT - 1;
        uint256 dueBelow = DUE_BELOW;
        bool hit;
        assembly ("memory-safe") {
            let scratch := mload(0x40)
            mstore(add(scratch, 0x20), id)
            for { n := add(commitBlock, MIN_WAIT) } iszero(gt(n, last)) { n := add(n, 1) } {
                mstore(scratch, blockhash(sub(n, 1)))
                if lt(keccak256(scratch, 0x40), dueBelow) {
                    hit := 1
                    break
                }
            }
        }
        if (!hit) n = 0;
    }
}
