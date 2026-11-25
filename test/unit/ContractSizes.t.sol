// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {ScoreLib} from "../../src/core/libraries/ScoreLib.sol";
import {RaceLib} from "../../src/core/libraries/RaceLib.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract SizeTest is RefereeBase {
    uint256 constant CORE_LINE = 23_500;
    uint256 constant OTHER_LINE = 24_000;

    function setUp() public {
        _boot();
    }

    function _has(bytes memory code, uint8 op) internal pure returns (bool) {
        for (uint256 i; i < code.length; i++) {
            uint8 b = uint8(code[i]);
            if (b == op) return true;
            if (b >= 0x60 && b <= 0x7f) i += b - 0x5f;
        }
        return false;
    }

    function test_size_coreUnderCiLine() public view {
        uint256 n = address(hook).code.length;
        console2.log("RefereeHook runtime bytes", n);
        assertLt(n, CORE_LINE, "core over the 23,500 CI line");
        assertLe(n, 24_576, "EIP-170");
    }

    function test_size_othersUnderLine() public view {
        address[5] memory a = [address(lens), address(replay), address(reader), address(ScoreLib), address(RaceLib)];
        string[5] memory names = ["RefereeLens", "RefereeReplay", "RefereeReader", "ScoreLib", "RaceLib"];
        for (uint256 k; k < a.length; k++) {
            console2.log(names[k], a[k].code.length);
            assertLt(a[k].code.length, OTHER_LINE);
        }
    }

    function test_opcodes_viewContractsNeverWriteCallOrCreate() public view {
        address[4] memory a = [address(lens), address(replay), address(reader), address(ScoreLib)];
        uint8[7] memory banned = [0x55, 0xf0, 0xf1, 0xf2, 0xf4, 0xf5, 0xff];
        for (uint256 k; k < a.length; k++) {
            bytes memory code = a[k].code;
            assertGt(code.length, 0);
            for (uint256 j; j < banned.length; j++) {
                assertFalse(_has(code, banned[j]), "state writer or call in a view contract");
            }
        }
    }

    function test_opcodes_coreNeverCallsCreatesOrDestructs() public view {
        address[2] memory core = [address(hook), address(RaceLib)];
        uint8[5] memory banned = [0xf0, 0xf1, 0xf2, 0xf5, 0xff];
        for (uint256 k; k < core.length; k++) {
            bytes memory code = core[k].code;
            for (uint256 j; j < banned.length; j++) {
                assertFalse(_has(code, banned[j]), "CALL, CALLCODE, CREATE, CREATE2 or SELFDESTRUCT in the core");
            }
            assertTrue(_has(code, 0xfa), "reads through STATICCALL");
        }
    }
}
