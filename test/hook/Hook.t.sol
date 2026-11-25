// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {IVaultFactory} from "../../src/interfaces/IVaultFactory.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {MockOwner} from "../mocks/MockOwner.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";

contract NotAVault {
    function launch(IPoolManager pm, PoolKey memory k, uint160 p) external {
        pm.initialize(k, p);
    }
}

contract InsideUnlock {
    IPoolManager public immutable pm;
    RefereeHook public immutable hook;
    bytes[] internal calls;
    bytes4[] public errs;

    constructor(IPoolManager m, RefereeHook h) {
        pm = m;
        hook = h;
    }

    function run(bytes[] calldata c) external {
        delete errs;
        for (uint256 i; i < c.length; i++) {
            calls.push(c[i]);
        }
        pm.unlock("");
        delete calls;
    }

    function unlockCallback(bytes calldata) external returns (bytes memory) {
        for (uint256 i; i < calls.length; i++) {
            (bool ok, bytes memory r) = address(hook).call(calls[i]);
            errs.push(ok ? bytes4(0) : bytes4(r));
        }
        return "";
    }

    function n() external view returns (uint256) {
        return errs.length;
    }
}

contract HookTest is RefereeBase {
    using StateLibrary for IPoolManager;

    function setUp() public {
        _boot();
    }

    function test_address_hasExactlyFourPermissionBits() public view {
        assertEq(uint160(address(hook)) & Hooks.ALL_HOOK_MASK, 0x10E0);
        IHooks h = IHooks(address(hook));
        assertTrue(Hooks.hasPermission(h, Hooks.AFTER_INITIALIZE_FLAG));
        assertTrue(Hooks.hasPermission(h, Hooks.BEFORE_SWAP_FLAG));
        assertTrue(Hooks.hasPermission(h, Hooks.AFTER_SWAP_FLAG));
        assertTrue(Hooks.hasPermission(h, Hooks.BEFORE_DONATE_FLAG));
        assertFalse(Hooks.hasPermission(h, Hooks.BEFORE_ADD_LIQUIDITY_FLAG));
        assertFalse(Hooks.hasPermission(h, Hooks.AFTER_ADD_LIQUIDITY_FLAG));
        assertFalse(Hooks.hasPermission(h, Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG));
        assertFalse(Hooks.hasPermission(h, Hooks.AFTER_REMOVE_LIQUIDITY_FLAG));
        assertFalse(Hooks.hasPermission(h, Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG));
        assertFalse(Hooks.hasPermission(h, Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG));
        assertFalse(Hooks.hasPermission(h, Hooks.AFTER_ADD_LIQUIDITY_RETURNS_DELTA_FLAG));
        assertFalse(Hooks.hasPermission(h, Hooks.AFTER_REMOVE_LIQUIDITY_RETURNS_DELTA_FLAG));
    }

    function test_constructor_refusesWrongAddress() public {
        vm.expectRevert();
        new RefereeHook(manager, replay, reader, address(adapter), address(0), IVaultFactory(seatFactory));
    }

    function test_afterInitialize_seatsVaultAsSeatZero() public view {
        assertEq(lens.seat(hid, 0).owner, address(own[0]));
        assertEq(lens.seat(hid, 0).kept, 1e6);
        assertEq(lens.seat(hid, 0).enrolBlock, _bn());
        assertEq(PoolId.unwrap(lens.poolOf(address(own[0]))), PoolId.unwrap(hid));
        (uint256 hz, uint256 mw, address vault) = lens.config(hid);
        assertEq(hz, HZN);
        assertEq(mw, MW);
        assertEq(vault, address(own[0]));
        (uint256 bn, uint160 sp,,) = lens.ringAt(hid, 0);
        assertEq(bn, _bn());
        assertEq(sp, P0);
        assertEq(lens.header(hid).nextEvent, _checkpointDue(hid), "with no race, the next event is the checkpoint");
    }

    function test_afterInitialize_prewritesRingAndRaceSlots() public view {
        uint256 B = _baseSlot();
        bytes32[] memory s = new bytes32[](Layout.RING_SIZE + 3 * Layout.RACE_WORDS);
        for (uint256 k; k < Layout.RING_SIZE; k++) {
            s[k] = bytes32(B + Layout.RING_WORD + k);
        }
        for (uint256 i; i < 3; i++) {
            for (uint256 o; o < Layout.RACE_WORDS; o++) {
                s[Layout.RING_SIZE + i * Layout.RACE_WORDS + o] = bytes32(Layout.raceSlot(B, i) + o);
            }
        }
        bytes32[] memory v = hook.extsload(s);
        for (uint256 k; k < v.length; k++) {
            assertTrue(v[k] != 0, "slot left zero");
        }
    }

    function _vaultKey(MockOwner o, uint24 fee) internal returns (PoolKey memory k) {
        k = PoolKey(currency0, currency1, fee, SP, IHooks(address(hook)));
        o.setKey(k);
    }

    function _expectWrapped(bytes4 inner) internal {
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(hook),
                IHooks.afterInitialize.selector,
                abi.encodeWithSelector(inner),
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
    }

    function test_afterInitialize_refusesBadConfig() public {
        MockOwner o = _newOwner();
        _vaultKey(o, 500);
        uint32[2][6] memory bad = [
            [uint32(599), uint32(100)],
            [uint32(30 days + 1), uint32(1 hours)],
            [uint32(1 days), uint32(0)],
            [uint32(1 days), uint32(6 hours + 1)],
            [uint32(600), uint32(151)],
            [uint32(0), uint32(0)]
        ];
        for (uint256 k; k < bad.length; k++) {
            o.setConfig(CURATOR, bad[k][0], bad[k][1]);
            _expectWrapped(RefereeHook.InvalidConfig.selector);
            o.launch(P0);
        }
        o.setConfig(address(0), HZN, MW);
        _expectWrapped(RefereeHook.InvalidConfig.selector);
        o.launch(P0);
        o.setConfig(address(0xC0DE), 600, 150);
        o.launch(P0);
        assertEq(lens.seat(_id(o), 0).owner, address(o));
    }

    function _id(MockOwner o) internal view returns (PoolId) {
        return lens.poolOf(address(o));
    }

    function test_afterInitialize_refusesDynamicFee() public {
        MockOwner o = _newOwner();
        _vaultKey(o, LPFeeLibrary.DYNAMIC_FEE_FLAG);
        _expectWrapped(RefereeHook.InvalidConfig.selector);
        o.launch(P0);
    }

    function test_afterInitialize_refusesNonVault() public {
        NotAVault n = new NotAVault();
        PoolKey memory k = PoolKey(currency0, currency1, 500, SP, IHooks(address(hook)));
        vm.expectRevert();
        n.launch(manager, k, P0);
    }

    function test_contractNotFromTheFactory_cannotTakeSeatZeroOrNameACurator() public {
        MockOwner fake = new MockOwner(manager, address(this), CURATOR, HZN, MW);
        fake.setKey(PoolKey(currency0, currency1, 500, SP, IHooks(address(hook))));
        _expectWrapped(RefereeHook.NotVault.selector);
        fake.launch(P0);
        fake.setConfig(address(0xBEEF), HZN, MW);
        _expectWrapped(RefereeHook.NotVault.selector);
        fake.launch(P0);
        (int256 cum, int256 mk) = lens.series(address(0xBEEF));
        assertEq(cum + mk, 0, "nothing can be written under a curator's name");
    }

    function test_afterInitialize_refusesSecondPoolForSameVault() public {
        _vaultKey(own[0], 500);
        _expectWrapped(RefereeHook.AlreadySeated.selector);
        own[0].launch(P0);
    }

    function test_aSecondVaultOfACurator_seatsOnItsOwnPool() public {
        MockOwner o = _newOwner();
        _vaultKey(o, 500);
        o.launch(P0);
        assertEq(lens.seat(_id(o), 0).owner, address(o));
    }

    function test_entryPoints_onlyPoolManager() public {
        SwapParams memory p = SwapParams(true, -1, 0);
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.afterInitialize(address(this), hkey, P0, 0);
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeSwap(address(this), hkey, p, "");
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.afterSwap(address(this), hkey, p, BalanceDelta.wrap(0), "");
    }

    function test_beforeDonate_reverts() public {
        vm.prank(address(manager));
        vm.expectRevert(RefereeHook.DonationRefused.selector);
        hook.beforeDonate(address(this), hkey, 1, 1, "");
        vm.expectRevert();
        donateRouter.donate(hkey, 1e15, 1e15, "");
        vm.expectRevert();
        donateRouter.donate(hkey, 0, 0, "");
    }

    function test_observation_firstSwapOfBlockWritesRing() public {
        _next(12);
        (uint160 pre,,,) = manager.getSlot0(hid);
        _sw(hkey, true, -1e16);
        RefereeLens.Header memory h = lens.header(hid);
        assertEq(h.ringIdx, 1);
        assertEq(h.obsTime, _now());
        (uint256 bn, uint160 sp, uint256 ts, int24 tk) = lens.ringAt(hid, 1);
        assertEq(bn, _bn());
        assertEq(sp, pre, "ring keeps the block-open price");
        assertEq(ts, _now(), "and its time");
        assertEq(tk, START_TICK, "and its opening tick");
        int256 cum = h.tickCum;
        assertEq(cum, int256(START_TICK) * 12, "tick cumulative");
        _sw(hkey, false, -1e16);
        assertEq(lens.header(hid).ringIdx, 1, "later swaps in the block do not observe");
        _next(30);
        int24 t = _tick(hid);
        _sw(hkey, false, -1e16);
        (,,, int24 tk2) = lens.ringAt(hid, 2);
        assertEq(tk2, t);
        assertEq(lens.header(hid).tickCum, cum + int256(t) * 30);
    }

    function test_observation_ringWrapsAtItsSize() public {
        for (uint256 k; k < Layout.RING_SIZE + 2; k++) {
            _next(1);
            _sw(hkey, k % 2 == 0, -1e14);
        }
        assertEq(lens.header(hid).ringIdx, 2);
        (uint256 bn,,,) = lens.ringAt(hid, 2);
        assertEq(bn, _bn());
    }

    function test_extsload_returnsRawWords() public view {
        assertEq(address(uint160(_sl(_baseSlot() + Layout.CONFIG_WORD) >> 64)), address(own[0]));
        bytes32[] memory s = new bytes32[](1);
        s[0] = bytes32(_baseSlot() + Layout.CONFIG_WORD);
        assertEq(hook.extsload(s)[0], hook.extsload(s[0]));
        assertEq(hook.extsload(s[0], 1)[0], hook.extsload(s[0]));
    }

    function test_lens_maxSwapOverhead() public view {
        assertEq(lens.maxSwapOverhead(), 1_000_000);
    }

    function test_touchesRefuseWhilePoolManagerUnlocked() public {
        _seatAll(false, 2);
        _openRace(0, false);
        _at(lens.race(hid, 0).end + 1);
        InsideUnlock x = new InsideUnlock(manager, hook);
        bytes[] memory c = new bytes[](7);
        c[0] = abi.encodeCall(RefereeHook.sync, (address(own[1])));
        c[1] = abi.encodeCall(RefereeHook.settle, (address(own[0])));
        c[2] = abi.encodeCall(RefereeHook.evict, (address(own[1])));
        c[3] = abi.encodeCall(RefereeHook.enrol, (hkey, address(own[2])));
        c[4] = abi.encodeCall(RefereeHook.recordMove, (P0, 0));
        c[5] = abi.encodeCall(RefereeHook.arm, (-60, 60, false, _bn() + 1));
        c[6] = abi.encodeCall(RefereeHook.lapse, ());
        x.run(c);
        assertEq(x.n(), 7);
        for (uint256 i; i < 7; i++) {
            assertEq(x.errs(i), RefereeHook.Unlocked.selector, "every touch refuses inside an unlock");
        }
        hook.settle(address(own[0]));
        assertEq(_flags(0) & F_CLOSED, F_CLOSED, "the same call works once the pool manager is locked");
    }
}
