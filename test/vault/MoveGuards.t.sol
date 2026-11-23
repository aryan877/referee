// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {Pool} from "@uniswap/v4-core/src/libraries/Pool.sol";
import {VaultFactory} from "../../src/VaultFactory.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract NoReceive {
    function deposit(ScoredVault v, uint256 shares) external {
        v.deposit(shares, type(uint256).max, type(uint256).max);
    }

    function approve(address t, address to) external {
        MockERC20(t).approve(to, type(uint256).max);
    }
}

contract MoveGuardsTest is VaultBase {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    mapping(uint256 => bytes32) plan;

    function setUp() public {
        _bootVault(-600, 600, 10e18);
        _fund(CURATOR);
        _next(HZN + 1);
    }

    function _due(bytes32 parent, bytes32 id) internal pure returns (bool) {
        return uint256(keccak256(abi.encodePacked(parent, id))) < type(uint256).max / 24;
    }

    function _seedDueAt(uint256 c, bytes32 id, uint256 nStar) internal {
        for (uint256 n = c; n <= c + 231; n++) {
            bytes32 h = keccak256(abi.encode("none", n));
            for (uint256 j; _due(h, id); j++) {
                h = keccak256(abi.encode(h, j));
            }
            plan[n] = h;
        }
        bytes32 d = keccak256(abi.encode("due", nStar));
        for (uint256 j; !_due(d, id); j++) {
            d = keccak256(abi.encode(d, j));
        }
        plan[nStar - 1] = d;
    }

    function _setCum(int256 cum) internal {
        vm.store(
            address(hook), bytes32(Layout.series(address(vault))), bytes32(Layout.ALLOC | uint256(uint120(int120(cum))))
        );
    }

    function _commitAt(int24 lo, int24 hi, uint256 dn) internal returns (uint256 c) {
        c = _bn();
        _commit(lo, hi);
        _seedDueAt(c, vault.commitId(), c + dn);
    }

    function _rollTo(uint256 n) internal {
        uint256 b = _bn();
        while (b < n) {
            bytes32 h = plan[b];
            if (h != 0) vm.setBlockhash(b, h);
            b++;
            vm.roll(b);
            vm.warp(_now() + 1);
        }
    }

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    function test_aPushHeldFromBeforeTheWindow_cannotSetTheCentreOrHurtTheVault() public {
        uint256 c = _commitAt(-600, 600, 20);
        uint256 v0 = _vaultValue();
        _rollTo(c + 1);
        _swTo(hkey, hid, _sq(-300));
        _rollTo(c + 20);
        _refused();
        assertEq(vault.commitment().state, 1);
        _swTo(hkey, hid, _sq(300));
        assertGe(_vaultValue(), v0, "after the pusher restores the price the vault is no worse off");
        _blocks(1);
        _refused();
        _rollTo(c + 231);
        vault.lapse();
        assertEq(
            _vaultRace().flags & F_LAPSE, F_LAPSE, "a reference far from the commit tick refuses the window: it lapses"
        );
    }

    function test_aPushInEveryWindowBlock_neverHurtsTheVault() public {
        uint256 c = _commitAt(-600, 600, 20);
        uint256 v0 = _vaultValue();
        for (uint256 n = c + 20; n <= c + 50; n++) {
            _rollTo(n);
            _swTo(hkey, hid, _sq(560));
            _refused();
            assertEq(vault.commitment().state, 1, "a push ahead of the call refuses the move");
            _swTo(hkey, hid, _sq(300));
        }
        assertEq(_vaultRace().flags & F_OPEN, 0, "nothing moved");
        assertGe(_vaultValue(), v0, "the pushes gained nothing from the vault");
    }

    function test_aPushUpHeldFromBeforeTheWindow_cannotSetTheCentre() public {
        uint256 c = _commitAt(-600, 600, 20);
        _rollTo(c + 1);
        _swTo(hkey, hid, _sq(900));
        _rollTo(c + 20);
        _refused();
        assertEq(vault.commitment().state, 1);
        _swTo(hkey, hid, _sq(300));
        _blocks(1);
        _refused();
    }

    function test_aMoveThatRecreatesTheSameTicks_opensARace() public {
        _commitAt(-900, 300, 10);
        _rollTo(_bn() + 10);
        ScoredVault.ExecOut memory o = _exec(EXEC);
        assertEq(o.tickLower, -600);
        assertEq(o.tickUpper, 600);
        assertEq(_vaultRace().flags & F_OPEN, F_OPEN, "every executed move opens a race");
    }

    function test_aFavourableFill_isNotBlind() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, false, -1e9);
        _swTo(hkey, hid, _sq(280));
        _rollTo(c + 11);
        _exec(EXEC);
        assertEq(_vaultRace().flags & F_BLIND, 0, "a better fill than the reference is not blind");
    }

    function test_aLateLapseCall_scoresTheSameAsAPromptOne() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 231);
        uint256 snap = vm.snapshotState();
        vault.lapse();
        _lapseTape();
        RefereeLens.Card memory a = _settleVault();
        vm.revertToStateAndDelete(snap);
        _lapseTape();
        try vault.lapse() {} catch {}
        RefereeLens.Card memory b = _settleVault();
        assertEq(a.flags & F_LAPSE, F_LAPSE);
        assertEq(b.start, a.start, "the lapse race starts at the first swap at or after the lapse block");
        assertEq(b.cons, a.cons, "who calls when does not change the score");
    }

    function _lapseTape() internal {
        for (uint256 i; i < 30; i++) {
            _sw(hkey, i % 2 == 0, -2e16);
            _blocks(1);
        }
        _noise(6, 1 hours, -2e16);
    }

    function test_anExitBeforeAccrual_bearsItsShareOfPay() public {
        _deposit(ALICE, 5e18);
        _setCum(1e17);
        uint256 sh = vault.balanceOf(ALICE);
        uint256 snap = vm.snapshotState();
        vault.accrue();
        (uint256 a0, uint256 a1) = _withdraw(ALICE, sh);
        vm.revertToStateAndDelete(snap);
        (uint256 b0, uint256 b1) = _withdraw(ALICE, sh);
        vault.accrue();
        assertGt(vault.balanceOf(address(vault)), 0, "pay was minted");
        assertEq(b0, a0, "the exit pays the same whether or not someone accrued first");
        assertEq(b1, a1);
    }

    function test_forcedEth_neverBlocksAContractCaller() public {
        NoReceive x = new NoReceive();
        MockERC20(Currency.unwrap(currency0)).transfer(address(x), 1e30);
        MockERC20(Currency.unwrap(currency1)).transfer(address(x), 1e30);
        x.approve(Currency.unwrap(currency0), address(vault));
        x.approve(Currency.unwrap(currency1), address(vault));
        vm.deal(address(vault), 1);
        x.deposit(vault, 1e18);
        assertGt(vault.balanceOf(address(x)), 0);
    }

    function test_aTakenKey_reverts() public {
        VaultFactory.Params memory p = _params(hkey, -600, 600, 10e18);
        bytes memory code = type(ScoredVault).creationCode;
        vm.prank(BOB);
        vm.expectRevert(Pool.PoolAlreadyInitialized.selector);
        factory.create(code, p);
    }

    function test_aPushInsideTheBlock_refusesTheCuratorToo() public {
        uint256 c = _commitAt(-600, 600, 10);
        _rollTo(c + 10);
        _sw(hkey, true, -1e9);
        _swTo(hkey, hid, _sq(500));
        _refused();
        assertEq(vault.commitment().state, 1, "the curator never mints at a price pushed inside its block");
    }
}
