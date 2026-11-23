// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {RangeMath} from "../../src/libraries/RangeMath.sol";
import {MockArrakisModule} from "../mocks/MockArrakisModule.sol";
import {VaultBase} from "../utils/VaultBase.sol";
import {RefereeHandler} from "./RefereeHandler.sol";
import {PositionManager} from "@uniswap/v4-periphery/src/PositionManager.sol";
import {IAllowanceTransfer} from "permit2/src/interfaces/IAllowanceTransfer.sol";
import {IPositionDescriptor} from "@uniswap/v4-periphery/src/interfaces/IPositionDescriptor.sol";
import {IWETH9} from "@uniswap/v4-periphery/src/interfaces/external/IWETH9.sol";
import {PositionAdapter} from "../../src/PositionAdapter.sol";
import {PositionLP, IPositionManagerActions, IRefereeEnrol} from "../../script/PositionLP.sol";

contract RefereeInvariantTest is VaultBase {
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    RefereeHandler handler;
    MockArrakisModule module;
    MockArrakisModule module2;
    PositionManager posm;
    PositionAdapter positions;
    address constant BOOK = address(0xB00C);

    function _positionAdapter() internal override returns (address) {
        posm = new PositionManager(
            manager, IAllowanceTransfer(address(0)), 300_000, IPositionDescriptor(address(0)), IWETH9(address(0))
        );
        positions = new PositionAdapter(address(posm));
        return address(positions);
    }

    function _newModule() internal returns (MockArrakisModule m) {
        m = new MockArrakisModule(manager, hkey, false, true, 300_000);
        arrakisFactory.add(address(m), false);
        MockERC20(Currency.unwrap(currency0)).transfer(address(m), 1e27);
        MockERC20(Currency.unwrap(currency1)).transfer(address(m), 1e27);
    }

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        module = _newModule();
        module2 = _newModule();
        MockArrakisModule.Range[] memory r = new MockArrakisModule.Range[](2);
        r[0] = MockArrakisModule.Range(-1200, 1200);
        r[1] = MockArrakisModule.Range(-600, 600);
        uint128[] memory l = new uint128[](2);
        l[0] = 8e18;
        l[1] = 4e18;
        module.place(r, l);
        hook.enrol(hkey, address(module));
        _next(HZN + 1);
        handler = new RefereeHandler(manager, hook, lens, vault, swapRouter, module, module2, hkey);
        MockERC20(Currency.unwrap(currency0)).transfer(address(handler), 1e30);
        MockERC20(Currency.unwrap(currency1)).transfer(address(handler), 1e30);
        PositionLP lp = new PositionLP(manager, IPositionManagerActions(address(posm)), address(positions), BOOK);
        MockERC20(Currency.unwrap(currency0)).transfer(BOOK, 1e28);
        MockERC20(Currency.unwrap(currency1)).transfer(BOOK, 1e28);
        vm.startPrank(BOOK);
        MockERC20(Currency.unwrap(currency0)).approve(address(lp), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(lp), type(uint256).max);
        posm.setApprovalForAll(address(lp), true);
        lp.mint(hkey, -900, 900, 5e18);
        vm.stopPrank();
        handler.setBook(lp, positions, address(posm));
        bytes4[] memory sel = new bytes4[](20);
        sel[0] = RefereeHandler.swap.selector;
        sel[1] = RefereeHandler.selfSwap.selector;
        sel[2] = RefereeHandler.deposit.selector;
        sel[3] = RefereeHandler.withdraw.selector;
        sel[4] = RefereeHandler.commit.selector;
        sel[5] = RefereeHandler.execute.selector;
        sel[6] = RefereeHandler.lapse.selector;
        sel[7] = RefereeHandler.settle.selector;
        sel[8] = RefereeHandler.warp.selector;
        sel[9] = RefereeHandler.moduleMove.selector;
        sel[10] = RefereeHandler.sync.selector;
        sel[11] = RefereeHandler.enrol.selector;
        sel[12] = RefereeHandler.flash.selector;
        sel[13] = RefereeHandler.winRace.selector;
        sel[14] = RefereeHandler.clawTwin.selector;
        sel[15] = RefereeHandler.bookMove.selector;
        sel[16] = RefereeHandler.bookSync.selector;
        sel[17] = RefereeHandler.bookEnrol.selector;
        sel[18] = RefereeHandler.bookTransfer.selector;
        sel[19] = RefereeHandler.redraw.selector;
        targetContract(address(handler));
        targetSelector(StdInvariant.FuzzSelector({addr: address(handler), selectors: sel}));
    }

    function _custodyEqualsPoolManagerPositionsAndClaims() internal view {
        for (uint256 k; k < 2; k++) {
            ScoredVault.Position memory p = vault.position(k);
            (uint128 l,,) = manager.getPositionInfo(hid, address(vault), p.tickLower, p.tickUpper, bytes32(k));
            assertEq(l, p.liquidity, "vault position equals PoolManager");
        }
        assertEq(manager.balanceOf(address(vault), currency0.toId()), vault.idle0(), "claims0 equal the books");
        assertEq(manager.balanceOf(address(vault), currency1.toId()), vault.idle1(), "claims1 equal the books");
        assertEq(MockERC20(Currency.unwrap(currency0)).balanceOf(address(vault)), 0, "no loose token0");
        assertEq(MockERC20(Currency.unwrap(currency1)).balanceOf(address(vault)), 0, "no loose token1");
        assertEq(address(vault).balance, 0);
    }

    function _sharesSumToSupply_exitsProRata() internal view {
        address[6] memory h = [address(0xdEaD), address(this), ALICE, BOB, CURATOR, address(vault)];
        uint256 sum;
        for (uint256 i; i < h.length; i++) {
            sum += vault.balanceOf(h[i]);
        }
        assertEq(sum, vault.totalSupply(), "every share is held by a known holder");
        assertEq(handler.exitMismatch(), 0, "every exit paid exactly its pro rata slice");
        assertEq(handler.exitReverted(), 0, "every exit succeeded");
    }

    function _hookHoldsNothing() internal view {
        address h = address(hook);
        assertEq(MockERC20(Currency.unwrap(currency0)).balanceOf(h), 0);
        assertEq(MockERC20(Currency.unwrap(currency1)).balanceOf(h), 0);
        assertEq(manager.balanceOf(h, currency0.toId()), 0);
        assertEq(manager.balanceOf(h, currency1.toId()), 0);
        assertEq(h.balance, 0);
    }

    function _scorecardAppendOnly() internal view {
        assertEq(handler.cardRewritten(), 0);
    }

    function _seriesMarksNeverDecrease() internal view {
        assertEq(handler.markDecreased(), 0);
    }

    function _noSwapRevertsBecauseOfHook() internal view {
        assertEq(handler.hookSwapReverts(), 0);
    }

    function _withdrawWritesNothingInTheHookUnlessARaceIsDue() internal view {
        assertEq(handler.withdrawTouchedHook(), 0);
    }

    function _payAtMostTwentyPercentOfHighestNettedGain() internal view {
        console2.log("outside wins seen", handler.outsideWins());
        (, int256 high) = lens.series(address(vault));
        int256 paid = handler.netPay();
        assertGe(paid, 0);
        assertLe(5 * paid, high > 0 ? high : int256(0), "net pay is at most 20% of the vault's highest netted gain");
    }

    function _aGainNeverAboveFiveTimesTheRacesRealFees() internal view {
        assertEq(handler.gainAboveFiveFees(), 0, "a gain counts up to five times the race's real fees");
    }

    function _everyFractionInBounds() internal view {
        assertEq(handler.fractionOutOfBounds(), 0);
    }

    function _aDepositWritesNothingInTheHookUnlessARaceIsDue() internal view {
        assertEq(handler.depositTouchedHook(), 0);
    }

    function _theSnapshotChangesOnlyAtAMove() internal view {
        assertEq(handler.snapshotMoved(), 0);
    }

    function _executeMovesNoTokenToTheCurator() internal view {
        assertEq(handler.executeMovedTokens(), 0);
    }

    function _escrowIsTheTranches() internal view {
        assertEq(handler.escrowMismatch(), 0);
    }

    function _noRaceOpenedOrClosedInSwap() internal view {
        assertEq(handler.swapChangedRaces(), 0);
    }

    function _racingMaskMatchesOpenRaces() internal view {
        RefereeLens.Header memory x = lens.header(hid);
        for (uint256 i; i < 3; i++) {
            uint256 f = lens.race(hid, i).flags;
            bool pending = (x.open >> i) & 1 != 0;
            assertEq(
                pending, f & (Layout.F_OPEN | Layout.F_FROZEN) == Layout.F_OPEN, "pending events iff open, unfrozen"
            );
            assertEq((x.racing >> i) & 1 != 0, pending, "every open, unfrozen race races; crowding leaves swaps out");
        }
    }

    function _seat0IsVault() internal view {
        assertEq(lens.seat(hid, 0).owner, address(vault));
        (,, address v) = lens.config(hid);
        assertEq(v, address(vault));
    }

    function _flaggedRacesNeverAddGain() internal view {
        assertEq(handler.flaggedGain(), 0);
    }

    function _frozenRaceCreditsConstant() internal view {
        assertEq(handler.frozenCreditMoved(), 0);
    }

    function _aMintIsAtMostAHundredthOfSupply() internal view {
        assertEq(handler.mintAboveCap(), 0);
    }

    function _aBurnNeverDependsOnSupply() internal view {
        assertEq(handler.burnMoved(), 0);
    }

    function _noCommitOpensWhileARaceRuns() internal view {
        assertEq(handler.commitInARace(), 0);
    }

    function _theArmedLapseBlockFollowsTheCommit() internal view {
        assertEq(handler.lapseBlockOff(), 0, "an armed lapse block is always the commit's block + 231");
        if (lens.header(hid).lapseArmed) {
            assertEq(lens.header(hid).lapseBlock, uint256(vault.commitment().at) + 231);
        }
    }

    function _noRaceRunsWhileALapseIsArmed() internal view {
        if (lens.header(hid).lapseArmed) assertEq(lens.race(hid, 0).flags & Layout.F_OPEN, 0);
    }

    function invariant_custodyEqualsPoolManagerPositionsAndClaims() public view {
        _custodyEqualsPoolManagerPositionsAndClaims();
    }

    function invariant_sharesSumToSupplyAndExitsProRata() public view {
        _sharesSumToSupply_exitsProRata();
    }

    function invariant_hookHoldsNothing() public view {
        _hookHoldsNothing();
    }

    function invariant_scorecardAppendOnlyAndMarksNeverFall() public view {
        _scorecardAppendOnly();
        _seriesMarksNeverDecrease();
    }

    function invariant_payAtMostTwentyPercentOfHighestNettedGain() public view {
        _payAtMostTwentyPercentOfHighestNettedGain();
    }

    function invariant_aGainNeverAboveFiveTimesTheRacesRealFees() public view {
        _aGainNeverAboveFiveTimesTheRacesRealFees();
    }

    function invariant_payNeverAboveTheRacesRealFees() public view {
        assertEq(handler.payAboveFees(), 0, "minted pay is at most the fees the vault really earned in the race");
    }

    function invariant_anOutsideCardNeverChangesTheVaultsSupplyEscrowOrMarks() public view {
        assertEq(
            handler.outsideMovedVault(), 0, "no outside action moved the vault's supply, balances, escrow or marks"
        );
    }

    function invariant_noSwapRevertsBecauseOfTheHook() public view {
        _noSwapRevertsBecauseOfHook();
    }

    function invariant_remainingProperties() public view {
        _withdrawWritesNothingInTheHookUnlessARaceIsDue();
        _everyFractionInBounds();
        _aDepositWritesNothingInTheHookUnlessARaceIsDue();
        _theSnapshotChangesOnlyAtAMove();
        _executeMovesNoTokenToTheCurator();
        _escrowIsTheTranches();
        _noRaceOpenedOrClosedInSwap();
        _racingMaskMatchesOpenRaces();
        _seat0IsVault();
        _flaggedRacesNeverAddGain();
        _frozenRaceCreditsConstant();
        _aMintIsAtMostAHundredthOfSupply();
        _aBurnNeverDependsOnSupply();
        _noCommitOpensWhileARaceRuns();
        _noRaceRunsWhileALapseIsArmed();
        _theArmedLapseBlockFollowsTheCommit();
    }

    function afterInvariant() external view {
        string[30] memory n = [
            "swap",
            "flash",
            "selfSwap",
            "deposit",
            "withdraw",
            "commit",
            "execute",
            "executed",
            "lapse",
            "lapsed",
            "redraw",
            "redrawn",
            "settle",
            "warp",
            "moduleMove",
            "sync",
            "enrol",
            "enrolled",
            "raceOpened",
            "raceClosed",
            "cleanWin",
            "winRace",
            "gain",
            "clawTwin",
            "burned",
            "bookMove",
            "bookSync",
            "bookEnrol",
            "bookEnrolled",
            "bookTransfer"
        ];
        for (uint256 i; i < n.length; i++) {
            console2.log(n[i], handler.calls(bytes32(bytes(n[i]))));
        }
        console2.log("outside wins seen", handler.outsideWins());
        (, int256 high) = lens.series(address(vault));
        console2.log("net pay fraction, vault's highest netted gain");
        console2.logInt(handler.netPay());
        console2.logInt(high);
    }
}
