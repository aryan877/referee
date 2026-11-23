// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {RefereeHook} from "../../src/RefereeHook.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {VaultBase} from "../utils/VaultBase.sol";

contract EthRefuser {
    function withdrawFrom(ScoredVault v, uint256 shares) external returns (uint256, uint256) {
        return v.withdraw(shares, 0, 0);
    }
}

contract Reenterer {
    ScoredVault public immutable v;
    RefereeHook public immutable h;
    uint256 public tries;
    uint256 public landed;

    constructor(ScoredVault vault, RefereeHook hook, Currency c1) {
        v = vault;
        h = hook;
        MockERC20(Currency.unwrap(c1)).approve(address(vault), type(uint256).max);
    }

    receive() external payable {
        if (tries != 0) return;
        tries = 1;
        try h.sync(address(v)) {
            landed |= 1;
        } catch {}
        try v.accrue() {
            landed |= 2;
        } catch {}
        try v.deposit(1e6, type(uint256).max, type(uint256).max) {
            landed |= 4;
        } catch {}
    }

    function withdraw(uint256 shares) external returns (uint256, uint256) {
        tries = 0;
        landed = 0;
        return v.withdraw(shares, 0, 0);
    }
}

contract VaultNativeTest is VaultBase {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;

    function setUp() public {
        _bootEnv();
        vm.deal(address(this), 1e30);
        hkey = PoolKey(CurrencyLibrary.ADDRESS_ZERO, currency1, 3000, SP, IHooks(address(hook)));
        hid = hkey.toId();
        vault = _createWith(CURATOR, _params(hkey, -600, 600, 10e18), 1e21);
        modifyLiquidityRouter.modifyLiquidity{value: 1e24}(
            hkey, ModifyLiquidityParams({tickLower: minU, tickUpper: maxU, liquidityDelta: 40e18, salt: 0}), ""
        );
        modifyLiquidityRouter.modifyLiquidity{value: 1e24}(
            hkey, ModifyLiquidityParams({tickLower: -2400, tickUpper: 2400, liquidityDelta: 60e18, salt: 0}), ""
        );
        _fund(ALICE);
        _fund(EXEC);
        vm.deal(ALICE, 1e24);
        vm.deal(EXEC, 1e24);
    }

    function test_native_launchDepositExecuteWithdraw() public {
        assertEq(address(vault).balance, 0, "launch refunds unused ETH");
        assertEq(address(factory).balance, 0, "to the curator, not the factory");
        assertEq(vault.position(0).liquidity, 10e18);
        uint256 e0 = ALICE.balance;
        vm.prank(ALICE);
        (uint256 a0,) = vault.deposit{value: 1e21}(5e18, type(uint256).max, type(uint256).max);
        assertEq(e0 - ALICE.balance, a0, "exactly the ETH needed is kept");
        assertEq(address(vault).balance, 0);
        _next(HZN + 1);
        _commit(-600, 600);
        _toWindow();
        uint256 x0 = EXEC.balance;
        vm.prank(EXEC);
        vault.execute();
        assertEq(x0, EXEC.balance, "no ETH moves with the curator");
        assertEq(_vaultRace().flags & F_OPEN, F_OPEN);
        _noise(4, 1 hours, -1e16);
        uint256 sh = vault.balanceOf(ALICE);
        (uint256 w0, uint256 w1) = _expectedExit(sh);
        uint256 b0 = ALICE.balance;
        (uint256 o0, uint256 o1) = _withdraw(ALICE, sh);
        assertEq(o0, w0);
        assertEq(o1, w1);
        assertEq(ALICE.balance - b0, o0, "ETH paid out");
        assertEq(manager.balanceOf(address(vault), CurrencyLibrary.ADDRESS_ZERO.toId()), vault.idle0());
    }

    function test_native_exitToContractRefusingEth_paysClaims() public {
        EthRefuser r = new EthRefuser();
        _fund(address(r));
        uint256 snap = vm.snapshotState();
        vm.prank(ALICE);
        (uint256 need,) = vault.deposit{value: 1e21}(2e18, type(uint256).max, type(uint256).max);
        vm.revertToStateAndDelete(snap);
        vm.deal(address(r), need);
        vm.prank(address(r));
        vault.deposit{value: need}(2e18, type(uint256).max, type(uint256).max);
        assertEq(address(r).balance, 0, "exact ETH, nothing to refund");
        (uint256 w0, uint256 w1) = _expectedExit(2e18);
        uint256 rb = address(r).balance;
        (uint256 o0, uint256 o1) = r.withdrawFrom(vault, 2e18);
        assertEq(o0, w0);
        assertEq(o1, w1);
        assertEq(address(r).balance, rb, "the ETH transfer failed");
        assertEq(manager.balanceOf(address(r), CurrencyLibrary.ADDRESS_ZERO.toId()), w0, "paid as claims instead");
    }

    function test_nativeExitReentry_cannotSnapshotOrAccrue() public {
        Reenterer x = new Reenterer(vault, hook, currency1);
        _fund(address(x));
        vm.deal(address(x), 1e24);
        vm.prank(address(x));
        vault.deposit{value: 1e21}(2e18, type(uint256).max, type(uint256).max);
        _noise(4, 1 hours, -1e16);
        (uint256 w0, uint256 w1) = _expectedExit(2e18);
        (uint256 o0, uint256 o1) = x.withdraw(2e18);
        assertEq(o0, w0, "the exit stays exact");
        assertEq(o1, w1);
        assertEq(x.tries(), 1, "the exiter's code ran");
        assertEq(x.landed(), 0, "no nested sync, accrue or deposit lands while the exit is unsettled");
    }
}
