// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {ArrakisAdapter, IArrakisMetaVaultFactory} from "../../src/ArrakisAdapter.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {MockArrakisModule} from "../mocks/MockArrakisModule.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract VaultMiscTest is VaultBase {
    function setUp() public {
        _bootVault(-600, 600, 10e18);
    }

    function _setCum(int256 cum) internal {
        vm.store(
            address(hook), bytes32(Layout.series(address(vault))), bytes32(Layout.ALLOC | uint256(uint120(int120(cum))))
        );
    }

    function _closedRaceAt(uint256 end) internal {
        uint256 cb = Layout.card(address(vault));
        uint256 n = uint64(_sl(cb));
        vm.store(address(hook), bytes32(cb), bytes32(Layout.ALLOC | (n + 1)));
        vm.store(address(hook), bytes32(cb + 1 + 3 * n), bytes32((end - HZN) | (end << 40) | (uint256(HZN) << 80)));
    }

    function _clawed(Vm.Log[] memory logs) internal view returns (uint256 got) {
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(vault) && logs[i].topics[0] == ScoredVault.PayClawedBack.selector) {
                (got,) = abi.decode(logs[i].data, (uint256, uint256));
            }
        }
    }

    function test_aLateSettle_clawsBackAsMuchAsAPromptOne() public {
        _setCum(1e15);
        vault.accrue();
        (,, uint256 last,) = vault.tranche((_now() / 1 weeks) % 14);
        uint256 end = last + 3 weeks;
        uint256 snap = vm.snapshotState();
        _at(end + 1);
        _closedRaceAt(end);
        _setCum(0);
        vm.recordLogs();
        vault.accrue();
        uint256 a = _clawed(vm.getRecordedLogs());
        vm.revertToStateAndDelete(snap);
        _at(end + 8 weeks);
        _closedRaceAt(end);
        _setCum(0);
        vm.recordLogs();
        vault.accrue();
        uint256 b = _clawed(vm.getRecordedLogs());
        assertGt(a, 0);
        assertEq(b, a, "vesting after the losing race's horizon cannot escape the claw-back");
    }

    function test_hugeShareCounts_neverBrickAccrual() public {
        MockERC20(Currency.unwrap(currency0)).transfer(ALICE, 1e36);
        MockERC20(Currency.unwrap(currency1)).transfer(ALICE, 1e36);
        _deposit(ALICE, uint256(1) << 113);
        _setCum(1e18);
        vault.accrue();
        assertEq(
            vault.balanceOf(address(vault)),
            vault.commitSupply() / 100,
            "a whole holding's gain, the most one race adds"
        );
        _deposit(ALICE, 1e18);
    }

    function test_adapterWithoutAFactory_acceptsNothingWithoutReverting() public {
        ArrakisAdapter a = new ArrakisAdapter(IArrakisMetaVaultFactory(address(0)));
        MockArrakisModule m = new MockArrakisModule(manager, hkey, false, true, 0);
        assertFalse(a.accepts(address(m)));
    }
}
