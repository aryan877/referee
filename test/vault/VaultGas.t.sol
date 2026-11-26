// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract VaultGasTest is VaultBase {
    uint256 constant VAULT_LINE = 23_000;
    uint256 constant OTHER_LINE = 24_000;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _g() internal view returns (uint256) {
        return vm.lastCallGas().gasTotalUsed;
    }

    function _has(bytes memory code, uint8 op) internal pure returns (bool) {
        for (uint256 i; i < code.length; i++) {
            uint8 b = uint8(code[i]);
            if (b == op) return true;
            if (b >= 0x60 && b <= 0x7f) i += b - 0x5f;
        }
        return false;
    }

    function test_gas_vaultCalls() public {
        vm.prank(ALICE);
        vault.deposit(5e18, type(uint256).max, type(uint256).max);
        uint256 dep = _g();
        vm.prank(ALICE);
        vault.withdraw(2e18, 0, 0);
        uint256 wd = _g();
        vm.prank(CURATOR);
        vault.commit(-600, 600);
        uint256 cm = _g();
        _toWindow();
        vm.prank(EXEC);
        vault.execute();
        uint256 ex = _g();
        _noise(6, 1 hours, -1e16);
        vm.prank(BOB);
        vault.deposit(1e18, type(uint256).max, type(uint256).max);
        uint256 depRace = _g();
        _at(_vaultRace().end + 1);
        vault.accrue();
        uint256 st = _g();
        vm.prank(CURATOR);
        vault.commit(-300, 300);
        _toWindow();
        _blocks(31);
        _blocks(231);
        vault.lapse();
        uint256 lp = _g();
        assertEq(_vaultRace().flags & F_LAPSE, F_LAPSE);
        console2.log("deposit (no race, no referee call)", dep);
        console2.log("deposit mid-race (two positions, no referee call)", depRace);
        console2.log("withdraw (reads the referee, accrues pay)", wd);
        console2.log("commit (arms the lapse in the referee)", cm);
        console2.log("execute (plan, burn, mint, recordMove opening the race)", ex);
        console2.log("settle through the vault (close and pay check)", st);
        console2.log("lapse (opens the lapse race)", lp);
        assertLt(wd, 230_000, "withdraw within its design target");
        assertLt(ex, 650_000, "execute within its design target (650k)");
        assertLt(cm, 90_000, "commit within its design target (90k, the 30-minute average read)");
        assertLt(dep, 220_000, "deposit within its design target");
    }

    function test_gas_fire() public {
        _deposit(ALICE, 5e18);
        _fireNow();
        vault.fire();
        uint256 g = _g();
        console2.log("fire (accrue, burn both ranges into claims)", g);
        assertLt(g, 250_000, "fire within its design target");
    }

    function test_gas_settleThroughHook() public {
        vm.prank(CURATOR);
        vault.commit(-600, 600);
        _toWindow();
        vm.prank(EXEC);
        vault.execute();
        _noise(6, 1 hours, -1e16);
        _at(_vaultRace().end + 1);
        hook.settle(address(vault));
        uint256 g = _g();
        console2.log("hook.settle(vault)", g);
        assertLt(g, 220_000, "settle within its design target (220k, a gain valued at the move's centre too)");
    }

    function test_size_vaultUnderCiLine() public view {
        uint256 n = address(vault).code.length;
        console2.log("ScoredVault runtime bytes", n);
        assertLt(n, VAULT_LINE, "vault over the 23,000 CI line");
        console2.log("VaultPlanner runtime bytes", address(planner).code.length);
        console2.log("ArrakisAdapter runtime bytes", address(arrakis).code.length);
        assertLt(address(planner).code.length, OTHER_LINE);
        assertLt(address(arrakis).code.length, OTHER_LINE);
    }

    function test_opcodes_plannerAndAdapterAreReadOnly() public view {
        address[2] memory a = [address(planner), address(arrakis)];
        uint8[7] memory banned = [0x55, 0xf0, 0xf1, 0xf2, 0xf4, 0xf5, 0xff];
        for (uint256 k; k < 2; k++) {
            bytes memory code = a[k].code;
            for (uint256 j; j < banned.length; j++) {
                assertFalse(_has(code, banned[j]), "state writer, call or create in a read-only contract");
            }
            assertTrue(_has(code, 0xfa));
        }
    }

    function test_opcodes_vaultNeverDelegatesOrCreates() public view {
        bytes memory code = address(vault).code;
        uint8[4] memory banned = [0xf0, 0xf4, 0xf5, 0xff];
        for (uint256 j; j < banned.length; j++) {
            assertFalse(_has(code, banned[j]), "DELEGATECALL, CREATE, CREATE2 or SELFDESTRUCT in the vault");
        }
    }
}
