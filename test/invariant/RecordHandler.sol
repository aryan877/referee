// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";

/// Drives one vault through honest and reckless races, deposits, exits, lapses and `fire`, and records every breach of
/// the firing rules it sees.
contract RecordHandler is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);
    address constant CURATOR = address(0xC0FFEE);
    address constant STRANGER = address(0x5757);

    IPoolManager public immutable pm;
    RefereeHook public immutable hook;
    RefereeLens public immutable lens;
    ScoredVault public immutable vault;
    PoolSwapTest public immutable router;
    PoolKey internal key;
    PoolId public id;

    uint256 public exitReverted;
    uint256 public depositWhileFired;
    uint256 public commitWhileFired;
    uint256 public raceAfterFire;
    uint256 public fireMismatch;
    uint256 public seriesMovedTwice;
    uint256 public overCap;
    mapping(bytes32 => uint256) public calls;

    int256 internal lastSeries;
    int256 internal lastPaid;
    uint256 internal movesSinceAccrual;
    uint256 internal cardsAtFire;

    constructor(
        IPoolManager pm_,
        RefereeHook hook_,
        RefereeLens lens_,
        ScoredVault vault_,
        PoolSwapTest router_,
        PoolKey memory k
    ) {
        (pm, hook, lens, vault, router, key) = (pm_, hook_, lens_, vault_, router_, k);
        id = k.toId();
        MockERC20(Currency.unwrap(k.currency0)).approve(address(router_), type(uint256).max);
        MockERC20(Currency.unwrap(k.currency1)).approve(address(router_), type(uint256).max);
    }

    modifier act(bytes32 name) {
        calls[name]++;
        _;
        _track();
    }

    function _track() internal {
        (int256 cum,) = lens.series(address(vault));
        (, int256 paid) = vault.payState();
        if (cum != lastSeries) {
            movesSinceAccrual++;
            lastSeries = cum;
        }
        if (paid != lastPaid) {
            if (movesSinceAccrual > 1) seriesMovedTwice++;
            lastPaid = paid;
            movesSinceAccrual = cum == paid ? 0 : 1;
        }
        if (!vault.fired()) return;
        if (cardsAtFire == 0) cardsAtFire = lens.cards(address(vault));
        if (lens.cards(address(vault)) != cardsAtFire) raceAfterFire++;
        if (lens.race(id, 0).flags & Layout.F_OPEN != 0 || vault.commitPending()) raceAfterFire++;
    }

    function _step(uint256 dt) internal {
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + 1 + dt);
    }

    function _blocks(uint256 n) internal {
        vm.roll(vm.getBlockNumber() + n);
        vm.warp(vm.getBlockTimestamp() + 2 * n);
    }

    function _swapTo(int24 tick) internal {
        uint160 target = TickMath.getSqrtPriceAtTick(tick);
        (uint160 c,,,) = pm.getSlot0(id);
        if (target == c) return;
        try router.swap(
            key,
            SwapParams(target < c, -1e30, target),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        ) {} catch {}
    }

    function _tick() internal view returns (int24 t) {
        (, t,,) = pm.getSlot0(id);
    }

    function _toWindow() internal returns (bool open) {
        for (uint256 i; i < 20; i++) {
            uint256 lapseBlock;
            (, open,, lapseBlock) = vault.window();
            if (open || vm.getBlockNumber() >= lapseBlock) return open;
            _blocks(i == 0 ? 10 : 12);
        }
    }

    function swap(uint256 seed) external act("swap") {
        _step(seed % 600);
        int24 t = _tick();
        int24 d = int24(int256(seed >> 8) % 301) - 150;
        if (t + d > 2400 || t + d < -2400) d = -d;
        _swapTo(t + d);
    }

    function deposit(uint256 seed) external act("deposit") {
        _step(seed % 60);
        address a = (seed >> 8) % 2 == 0 ? ALICE : BOB;
        vm.prank(a);
        try vault.deposit(1e15 + (seed >> 16) % 4e19, type(uint256).max, type(uint256).max) {
            if (vault.fired()) depositWhileFired++;
            if (vault.totalSupply() > vault.capacity()) overCap++;
        } catch {}
    }

    function withdraw(uint256 seed) external act("withdraw") {
        _step(seed % 60);
        address[3] memory who = [ALICE, BOB, CURATOR];
        address a = who[(seed >> 8) % 3];
        uint256 b = vault.balanceOf(a);
        if (b == 0) return;
        vm.prank(a);
        try vault.withdraw(1 + (seed >> 16) % b, 0, 0) {}
        catch {
            exitReverted++;
        }
    }

    function _commit(int24 lo, int24 hi) internal returns (bool ok) {
        vm.prank(CURATOR);
        try vault.commit(lo, hi) {
            ok = true;
            if (vault.fired()) commitWhileFired++;
        } catch {}
        _track();
    }

    function commit(uint256 seed) external act("commit") {
        _step(seed % 60);
        int24 lo = -int24(int256(60 + 60 * ((seed >> 8) % 20)));
        int24 hi = int24(int256(60 + 60 * ((seed >> 16) % 20)));
        _commit(lo, hi);
    }

    function execute() external act("execute") {
        if (vault.commitment().state != 1 || !_toWindow()) return;
        vm.prank(CURATOR);
        try vault.execute() {} catch {}
    }

    /// One whole losing race: a move staked on one side of the price, then the market moving the other way and staying
    /// there through the close.
    function reckless(uint256 seed) external act("reckless") {
        if (lens.race(id, 0).flags & Layout.F_OPEN != 0 || vault.commitment().state != 0) return;
        int24 anchor = _tick() / 60 * 60;
        _step(16 minutes);
        _swapTo(anchor);
        _step(16 minutes);
        _swapTo(anchor + 1);
        _step(1);
        bool down = seed % 2 == 0;
        if (!_commit(down ? int24(-60) : int24(-2340), down ? int24(2340) : int24(60)) || !_toWindow()) return;
        vm.prank(CURATOR);
        try vault.execute() {}
        catch {
            return;
        }
        _step(1 hours);
        _swapTo(down ? anchor - 900 : anchor + 900);
        RefereeLens.Race memory r = lens.race(id, 0);
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(r.end + 1);
        try vault.accrue() {} catch {}
        _step(60);
        _swapTo(anchor);
    }

    function lapse() external act("lapse") {
        ScoredVault.Commit memory w = vault.commitment();
        if (w.state == 0) return;
        uint256 lb = uint256(w.at) + 231;
        if (vm.getBlockNumber() < lb) _blocks(lb - vm.getBlockNumber());
        try vault.lapse() {} catch {}
    }

    function settle(uint256 seed) external act("settle") {
        _step(seed % 600);
        RefereeLens.Race memory r = lens.race(id, 0);
        if ((seed >> 4) % 2 == 0 && r.flags & Layout.F_OPEN != 0 && r.end >= vm.getBlockTimestamp()) {
            vm.warp(r.end + 1);
        }
        uint256 k = seed % 3;
        if (k == 0) {
            try vault.accrue() {} catch {}
        } else if (k == 1) {
            try vault.releasePay() {} catch {}
        } else {
            try hook.settle(address(vault)) {} catch {}
        }
    }

    function warp(uint256 seed) external act("warp") {
        vm.roll(vm.getBlockNumber() + 1 + (seed >> 8) % 5);
        vm.warp(vm.getBlockTimestamp() + 1 hours + seed % 2 days);
    }

    function fire(uint256 seed) external act("fire") {
        _step(seed % 60);
        uint256 s = vm.snapshotState();
        try vault.accrue() {} catch {}
        bool due = vault.fired() && !vault.parked();
        vm.revertToStateAndDelete(s);
        vm.prank(STRANGER);
        try vault.fire() {
            calls["parked"]++;
            if (!due) fireMismatch++;
        } catch {
            if (due) fireMismatch++;
        }
    }
}
