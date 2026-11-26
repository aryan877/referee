// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {VaultBase} from "../utils/VaultBase.sol";
import {RecordHandler} from "./RecordHandler.sol";

contract RecordInvariantTest is VaultBase {
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    RecordHandler handler;

    function setUp() public {
        _bootEnv();
        vault = _createCapped(CURATOR, hkey, -600, 600, 10e18);
        _fund(CURATOR);
        _others(hkey);
        _lp(hkey, -2400, 2400, 60e18, bytes32(uint256(14)));
        _fund(ALICE);
        _fund(BOB);
        _next(HZN + 1);
        handler = new RecordHandler(manager, hook, lens, vault, swapRouter, hkey);
        MockERC20(Currency.unwrap(currency0)).transfer(address(handler), 1e30);
        MockERC20(Currency.unwrap(currency1)).transfer(address(handler), 1e30);
        bytes4[] memory sel = new bytes4[](12);
        sel[0] = RecordHandler.swap.selector;
        sel[1] = RecordHandler.deposit.selector;
        sel[2] = RecordHandler.withdraw.selector;
        sel[3] = RecordHandler.commit.selector;
        sel[4] = RecordHandler.execute.selector;
        sel[5] = RecordHandler.reckless.selector;
        sel[6] = RecordHandler.reckless.selector;
        sel[7] = RecordHandler.lapse.selector;
        sel[8] = RecordHandler.settle.selector;
        sel[9] = RecordHandler.warp.selector;
        sel[10] = RecordHandler.fire.selector;
        sel[11] = RecordHandler.reckless.selector;
        targetContract(address(handler));
        targetSelector(StdInvariant.FuzzSelector({addr: address(handler), selectors: sel}));
    }

    function invariant_pastTheFloor_noRaceOpen_noCommitPending_noDeposit() public view {
        assertEq(handler.raceAfterFire(), 0, "past the floor no race opens and no commit is pending");
        assertEq(handler.commitWhileFired(), 0, "no commit lands");
        assertEq(handler.depositWhileFired(), 0, "no deposit lands");
    }

    function invariant_aDepositNeverTakesSupplyPastCapacity() public view {
        assertEq(handler.overCap(), 0, "no deposit took the supply past the capacity");
    }

    function invariant_withdrawNeverRevertsButForBadSharesOrSlippage() public view {
        assertEq(handler.exitReverted(), 0, "every exit of shares held, with no minimum, succeeded");
    }

    function invariant_theSeriesMovesForAtMostOneRacePerAccrual() public view {
        assertEq(handler.seriesMovedTwice(), 0, "between two accruals the record moves for one race at most");
    }

    function invariant_fireParksExactlyAFiredVault_once() public view {
        assertEq(handler.fireMismatch(), 0, "fire runs exactly when the curator is fired and nothing is parked");
        if (!vault.parked()) return;
        assertTrue(vault.fired());
        for (uint256 k; k < 2; k++) {
            ScoredVault.Position memory p = vault.position(k);
            (uint128 l,,) = manager.getPositionInfo(hid, address(vault), p.tickLower, p.tickUpper, bytes32(k));
            assertEq(l, 0, "a parked vault holds nothing in the pool");
        }
    }

    function invariant_custodyEqualsPoolManagerPositionsAndClaims() public view {
        for (uint256 k; k < 2; k++) {
            ScoredVault.Position memory p = vault.position(k);
            (uint128 l,,) = manager.getPositionInfo(hid, address(vault), p.tickLower, p.tickUpper, bytes32(k));
            assertEq(l, p.liquidity);
        }
        assertEq(manager.balanceOf(address(vault), currency0.toId()), vault.idle0());
        assertEq(manager.balanceOf(address(vault), currency1.toId()), vault.idle1());
    }

    function afterInvariant() external view {
        string[11] memory n = [
            "swap",
            "deposit",
            "withdraw",
            "commit",
            "execute",
            "reckless",
            "lapse",
            "settle",
            "warp",
            "fire",
            "parked"
        ];
        for (uint256 i; i < n.length; i++) {
            console2.log(n[i], handler.calls(bytes32(bytes(n[i]))));
        }
        console2.log("fired, drawdown", vault.fired(), vault.drawdown());
    }
}
