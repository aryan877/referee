// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Vm} from "forge-std/Vm.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RefereeReplay} from "../../src/core/RefereeReplay.sol";
import {RefereeReader} from "../../src/core/RefereeReader.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {VaultPlanner} from "../../src/vault/VaultPlanner.sol";
import {ArrakisAdapter, IArrakisMetaVaultFactory} from "../../src/periphery/ArrakisAdapter.sol";
import {VaultFactory} from "../../src/vault/VaultFactory.sol";
import {MockArrakisAdapter} from "../mocks/MockArrakisAdapter.sol";
import {MockArrakisFactory} from "../mocks/MockFactories.sol";
import {RefereeBase} from "./RefereeBase.sol";

abstract contract VaultBase is RefereeBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);
    address constant EXEC = CURATOR;
    int24 constant MAXW = 2400;
    uint256 constant CAP_SLOT = 37;
    uint256 constant CAP_SHIFT = 120;

    ScoredVault vault;
    VaultPlanner planner;
    ArrakisAdapter arrakis;
    VaultFactory factory;
    MockArrakisFactory arrakisFactory;
    mapping(uint256 => bytes32) plan;
    uint256 cardsSet;

    function _bootEnv() internal {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        minU = TickMath.minUsableTick(SP);
        maxU = TickMath.maxUsableTick(SP);
        P0 = TickMath.getSqrtPriceAtTick(START_TICK);
        adapter = new MockArrakisAdapter();
        arrakisFactory = new MockArrakisFactory();
        arrakis = new ArrakisAdapter(IArrakisMetaVaultFactory(address(arrakisFactory)));
        replay = new RefereeReplay(address(manager));
        reader = new RefereeReader(manager);
        planner = new VaultPlanner(manager);
        factory = new VaultFactory(manager, planner, keccak256(type(ScoredVault).creationCode));
        seatFactory = address(factory);
        posAdapter = _positionAdapter();
        hook = _deployHook(address(arrakis));
        factory.pin(address(hook));
        lens = new RefereeLens(address(hook));
        hkey = PoolKey(currency0, currency1, 3000, SP, IHooks(address(hook)));
        hid = hkey.toId();
    }

    function _positionAdapter() internal virtual returns (address) {
        return address(0);
    }

    function _bootVault(int24 lo, int24 hi, uint128 l) internal {
        _bootEnv();
        vault = _create(CURATOR, hkey, lo, hi, l);
        _fund(CURATOR);
        _others(hkey);
        _lp(hkey, -2400, 2400, 60e18, bytes32(uint256(14)));
        _fund(ALICE);
        _fund(BOB);
        _fund(EXEC);
    }

    function _cfg(address cur, PoolKey memory k) internal view returns (ScoredVault.Config memory) {
        return ScoredVault.Config({
            poolManager: manager,
            hook: address(k.hooks),
            planner: planner,
            curator: cur,
            currency0: k.currency0,
            currency1: k.currency1,
            fee: k.fee,
            tickSpacing: k.tickSpacing,
            horizon: HZN,
            markWindow: MW,
            maxWidth: MAXW
        });
    }

    function _params(PoolKey memory k, int24 lo, int24 hi, uint128 l)
        internal
        view
        returns (VaultFactory.Params memory)
    {
        return VaultFactory.Params({
            hook: address(k.hooks),
            currency0: k.currency0,
            currency1: k.currency1,
            fee: k.fee,
            tickSpacing: k.tickSpacing,
            horizon: HZN,
            markWindow: MW,
            maxWidth: MAXW,
            sqrtPriceX96: P0,
            tickLower: lo,
            tickUpper: hi,
            liquidity: l
        });
    }

    function _create(address cur, PoolKey memory k, int24 lo, int24 hi, uint128 l) internal returns (ScoredVault v) {
        return _createWith(cur, _params(k, lo, hi, l), 0);
    }

    function _createCapped(address cur, PoolKey memory k, int24 lo, int24 hi, uint128 l)
        internal
        returns (ScoredVault v)
    {
        return _createCappedWith(cur, _params(k, lo, hi, l), 0);
    }

    /// Lifts a vault's deposit cap, so tests of everything else can deposit many times its seed.
    function _uncap(ScoredVault v) internal {
        uint256 word = uint256(vm.load(address(v), bytes32(CAP_SLOT)));
        uint256 field = uint256(type(uint128).max) << CAP_SHIFT;
        vm.store(address(v), bytes32(CAP_SLOT), bytes32((word & ~field) | field));
        require(v.capacity() == type(uint128).max && v.payKept() == 0, "the capacity slot moved");
    }

    function _createWith(address cur, VaultFactory.Params memory p, uint256 value) internal returns (ScoredVault v) {
        v = _createCappedWith(cur, p, value);
        _uncap(v);
    }

    function _createCappedWith(address cur, VaultFactory.Params memory p, uint256 value)
        internal
        returns (ScoredVault v)
    {
        bytes memory code = type(ScoredVault).creationCode;
        address at = factory.predict(cur, code, p);
        bool native = p.currency0.isAddressZero();
        if (!native) MockERC20(Currency.unwrap(p.currency0)).transfer(cur, 1e30);
        MockERC20(Currency.unwrap(p.currency1)).transfer(cur, 1e30);
        vm.deal(cur, cur.balance + value);
        if (!native) {
            vm.prank(cur);
            MockERC20(Currency.unwrap(p.currency0)).approve(address(factory), type(uint256).max);
        }
        vm.prank(cur);
        MockERC20(Currency.unwrap(p.currency1)).approve(address(factory), type(uint256).max);
        vm.prank(cur);
        (v,) = factory.create{value: value}(code, p);
        require(address(v) == at, "predicted");
    }

    function _fund(address who) internal {
        MockERC20(Currency.unwrap(currency0)).transfer(who, 1e30);
        MockERC20(Currency.unwrap(currency1)).transfer(who, 1e30);
        vm.startPrank(who);
        MockERC20(Currency.unwrap(currency0)).approve(address(vault), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(vault), type(uint256).max);
        vm.stopPrank();
    }

    function _bal(address who) internal view returns (uint256, uint256) {
        return
            (MockERC20(Currency.unwrap(currency0)).balanceOf(who), MockERC20(Currency.unwrap(currency1)).balanceOf(who));
    }

    function _blocks(uint256 n) internal {
        vm.roll(vm.getBlockNumber() + n);
        vm.warp(vm.getBlockTimestamp() + n);
    }

    function _toWindow() internal returns (uint256 nStar) {
        for (uint256 i; i < 260; i++) {
            (, bool open, uint256 n,) = vault.window();
            if (open) return n;
            _blocks(1);
        }
        revert("no window");
    }

    function _commit(int24 lo, int24 hi) internal {
        vm.prank(CURATOR);
        vault.commit(lo, hi);
    }

    function _exec(address who) internal returns (ScoredVault.ExecOut memory o) {
        vm.prank(who);
        o = vault.execute();
    }

    function _refused() internal {
        vm.prank(CURATOR);
        vm.expectRevert(ScoredVault.Refused.selector);
        vault.execute();
    }

    function _move(int24 lo, int24 hi) internal returns (ScoredVault.ExecOut memory o) {
        _commit(lo, hi);
        _toWindow();
        o = _exec(EXEC);
    }

    function _sameRange() internal view returns (int24 lo, int24 hi) {
        ScoredVault.Position memory p = vault.position(0);
        int24 sp = hkey.tickSpacing;
        int24 t = _tick(hid);
        int24 c = t / sp;
        if (t < 0 && t % sp != 0) c--;
        c *= sp;
        return (p.tickLower - c, p.tickUpper - c);
    }

    function _raceTheLaunch() internal virtual {
        (int24 lo, int24 hi) = _sameRange();
        _move(lo, hi);
        _at(_vaultRace().end + 1);
        vault.accrue();
    }

    function _deposit(address who, uint256 shares) internal returns (uint256 a0, uint256 a1) {
        vm.prank(who);
        (a0, a1) = vault.deposit(shares, type(uint256).max, type(uint256).max);
    }

    function _withdraw(address who, uint256 shares) internal returns (uint256 a0, uint256 a1) {
        vm.prank(who);
        (a0, a1) = vault.withdraw(shares, 0, 0);
    }

    function _vaultRace() internal view returns (RefereeLens.Race memory) {
        return lens.race(hid, 0);
    }

    function _settleVault() internal returns (RefereeLens.Card memory c) {
        _at(_vaultRace().end + 1);
        vault.accrue();
        c = lens.card(address(vault), lens.cards(address(vault)) - 1);
    }

    function _vaultFees(PoolId id, address o, uint256 k) internal view returns (uint256 f0, uint256 f1) {
        ScoredVault.Position memory p = vault.position(k);
        if (p.liquidity == 0) return (0, 0);
        return _posFees(id, o, p.tickLower, p.tickUpper, bytes32(k));
    }

    function _expectedExit(uint256 shares) internal view returns (uint256 e0, uint256 e1) {
        uint256 s = vault.totalSupply();
        (uint160 sp,,,) = manager.getSlot0(hid);
        uint256 f0 = vault.idle0();
        uint256 f1 = vault.idle1();
        for (uint256 k; k < 2; k++) {
            ScoredVault.Position memory p = vault.position(k);
            if (p.liquidity == 0) continue;
            uint128 d = uint128(FullMath.mulDiv(p.liquidity, shares, s));
            (uint256 a0, uint256 a1) = _amounts(sp, p.tickLower, p.tickUpper, d);
            (uint256 g0, uint256 g1) = _vaultFees(hid, address(vault), k);
            e0 += a0;
            e1 += a1;
            f0 += g0;
            f1 += g1;
        }
        e0 += FullMath.mulDiv(f0, shares, s);
        e1 += FullMath.mulDiv(f1, shares, s);
    }

    function _vaultValue() internal view returns (uint256 v) {
        (uint160 sp,,,) = manager.getSlot0(hid);
        uint256 a0 = vault.idle0();
        uint256 a1 = vault.idle1();
        for (uint256 k; k < 2; k++) {
            ScoredVault.Position memory p = vault.position(k);
            if (p.liquidity == 0) continue;
            (uint256 q0, uint256 q1) = _amounts(sp, p.tickLower, p.tickUpper, p.liquidity);
            (uint256 g0, uint256 g1) = _vaultFees(hid, address(vault), k);
            a0 += q0 + g0;
            a1 += q1 + g1;
        }
        v = _value1(a0, a1, sp);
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

    function _worth(int256 a0, int256 a1, uint160 p) internal pure returns (int256) {
        int256 v0 =
            int256(FullMath.mulDiv(FullMath.mulDiv(a0 < 0 ? uint256(-a0) : uint256(a0), p, 1 << 96), p, 1 << 96));
        return (a0 < 0 ? -v0 : v0) + a1;
    }

    function _world(uint24 fee, int24 sp, int24 half, uint256 others) internal {
        _bootEnv();
        minU = TickMath.minUsableTick(sp);
        maxU = TickMath.maxUsableTick(sp);
        hkey = PoolKey(currency0, currency1, fee, sp, IHooks(address(hook)));
        hid = hkey.toId();
        vault = _create(CURATOR, hkey, -half, half, 10e18);
        _fund(CURATOR);
        _fund(ALICE);
        _fund(BOB);
        if (others != 0) _lp(hkey, minU, maxU, uint128(others), S_FULL);
        _next(HZN + 1);
    }

    function _setCum(int256 cum) internal {
        vm.store(
            address(hook),
            bytes32(Layout.seriesSlot(address(vault))),
            bytes32(Layout.KEEP_WARM | uint256(uint120(int120(cum))))
        );
    }

    function _cardNow(uint256 flags) internal {
        uint256 cb = Layout.cardSlot(address(vault));
        uint256 end = _now();
        vm.store(address(hook), bytes32(cb), bytes32(Layout.KEEP_WARM | (cardsSet + 1)));
        vm.store(
            address(hook),
            bytes32(cb + 1 + 3 * cardsSet),
            bytes32((end - HZN) | (end << 40) | (uint256(HZN) << 80) | (flags << 120))
        );
        cardsSet++;
    }

    /// A card ending now with its verdict, flags and `trade` result, after the hook's own cards.
    function _cardWith(uint256 verdict, uint256 flags, int256 trade) internal {
        uint256 cb = Layout.cardSlot(address(vault));
        uint256 n = lens.cards(address(vault));
        uint256 end = _now();
        vm.store(address(hook), bytes32(cb), bytes32(Layout.KEEP_WARM | (n + 1)));
        vm.store(
            address(hook),
            bytes32(cb + 1 + 3 * n),
            bytes32((end - HZN) | (end << 40) | (uint256(HZN) << 80) | (verdict << 112) | (flags << 120))
        );
        vm.store(address(hook), bytes32(cb + 2 + 3 * n), bytes32(uint256(uint128(int128(trade)))));
        cardsSet = n + 1;
    }

    /// A race the referee called a loss of `trade` against the twin's fair share, `delta` on the series, then accrued.
    function _lossOf(int256 trade, int256 delta) internal {
        _next(1 hours);
        _cardWith(Layout.LOSS, 0, trade);
        (int256 cum,) = lens.series(address(vault));
        _setCum(cum + delta);
        vault.accrue();
    }

    /// A card ending now, with `trade` against the fair share and `delta` on the series as its stricter result, then
    /// accrued.
    function _cardOf(uint256 verdict, uint256 flags, int256 trade, int256 delta) internal {
        _next(1 hours);
        _cardWith(verdict, flags, trade);
        uint256 n = lens.cards(address(vault)) - 1;
        vm.store(
            address(hook),
            bytes32(Layout.cardSlot(address(vault)) + 2 + 3 * n),
            bytes32(uint256(uint128(int128(trade))) | (uint256(uint128(int128(delta))) << 128))
        );
        (int256 cum,) = lens.series(address(vault));
        _setCum(cum + delta);
        vault.accrue();
    }

    function _winOf(int256 gain) internal {
        _cardOf(Layout.WIN, 0, gain, gain);
    }

    function _lose(int256 trade) internal {
        _lossOf(trade, trade);
    }

    function _fireNow() internal {
        _lose(-1e16);
        _lose(-1e16);
        _lose(-1e16);
        assertTrue(vault.fired(), "three losses of 1% fire the curator");
    }

    function _raceEnds(int256 cum) internal {
        _next(1 hours);
        _cardNow(0);
        _setCum(cum);
    }

    function _escrow() internal view returns (uint256) {
        return vault.balanceOf(address(vault));
    }

    function _clawed(Vm.Log[] memory logs) internal view returns (uint256 got, uint256 burned) {
        for (uint256 i; i < logs.length; i++) {
            if (logs[i].emitter == address(vault) && logs[i].topics[0] == ScoredVault.PayClawedBack.selector) {
                (got, burned) = abi.decode(logs[i].data, (uint256, uint256));
            }
        }
    }
}
