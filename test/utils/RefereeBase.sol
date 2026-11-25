// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Deployers} from "@uniswap/v4-core/test/utils/Deployers.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {FixedPoint96} from "@uniswap/v4-core/src/libraries/FixedPoint96.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RefereeReplay} from "../../src/core/RefereeReplay.sol";
import {RefereeReader} from "../../src/core/RefereeReader.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {MockOwner} from "../mocks/MockOwner.sol";
import {MockArrakisAdapter} from "../mocks/MockArrakisAdapter.sol";
import {MockVaultFactory} from "../mocks/MockFactories.sol";
import {IVaultFactory} from "../../src/interfaces/IVaultFactory.sol";

abstract contract RefereeBase is Test, Deployers {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    int24 constant SP = 60;
    int24 constant START_TICK = 300;
    uint256 constant Q128 = 1 << 128;
    uint32 constant HZN = 1 days;
    uint32 constant MW = 30 minutes;
    address constant CURATOR = address(0xC0FFEE);
    bytes32 constant S_FULL = bytes32(uint256(11));
    bytes32 constant S_CONC = bytes32(uint256(12));
    bytes32 constant S_TWIN = bytes32(uint256(13));
    uint160 constant FLAGS =
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_DONATE_FLAG;

    uint256 constant F_OPEN = Layout.F_OPEN;
    uint256 constant F_FROZEN = Layout.F_FROZEN;
    uint256 constant F_MARK_START_LATCHED = Layout.F_MARK_START_LATCHED;
    uint256 constant F_CLOSED = Layout.F_CLOSED;
    uint256 constant F_THIN = Layout.F_THIN;
    uint256 constant F_APPROX = Layout.F_APPROX;
    uint256 constant F_BLIND = Layout.F_BLIND;
    uint256 constant F_SELF = Layout.F_SELF;
    uint256 constant F_MARK = Layout.F_MARK;
    uint256 constant F_UNSEASONED = Layout.F_UNSEASONED;
    uint256 constant F_LEFT_OUT = Layout.F_LEFT_OUT;
    uint256 constant F_LAPSE = Layout.F_LAPSE;
    uint256 constant F_LONG_START_LATCHED = Layout.F_LONG_START_LATCHED;

    RefereeHook hook;
    RefereeLens lens;
    RefereeReplay replay;
    RefereeReader reader;
    MockArrakisAdapter adapter;
    MockVaultFactory vfac;
    address seatFactory;
    address posAdapter;
    PoolKey hkey;
    PoolId hid;
    PoolKey bkey;
    PoolId bid;
    MockOwner[3] own;
    int24 minU;
    int24 maxU;
    uint160 P0;

    struct Rg {
        int24 lo;
        int24 hi;
        uint128 L;
    }

    Rg[2][3] cur;
    uint256[3] nr;

    function _boot() internal {
        deployFreshManagerAndRouters();
        deployMintAndApprove2Currencies();
        minU = TickMath.minUsableTick(SP);
        maxU = TickMath.maxUsableTick(SP);
        P0 = TickMath.getSqrtPriceAtTick(START_TICK);
        adapter = new MockArrakisAdapter();
        replay = new RefereeReplay(address(manager));
        reader = new RefereeReader(manager);
        vfac = new MockVaultFactory();
        seatFactory = address(vfac);
        hook = _deployHook(address(adapter));
        lens = new RefereeLens(address(hook));
        hkey = PoolKey(currency0, currency1, 3000, SP, IHooks(address(hook)));
        hid = hkey.toId();
        for (uint256 j; j < 3; j++) {
            own[j] = _newOwner();
        }
        own[0].launch(P0);
        (bkey, bid) = initPool(currency0, currency1, IHooks(address(0)), 3000, SP, P0);
        _others(hkey);
        _others(bkey);
    }

    function _newOwner() internal returns (MockOwner o) {
        o = new MockOwner(manager, address(this), CURATOR, HZN, MW);
        if (address(vfac) != address(0)) vfac.add(address(o));
        o.setKey(hkey);
        MockERC20(Currency.unwrap(currency0)).approve(address(o), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(o), type(uint256).max);
    }

    function _fresh(int24 lo, int24 hi, uint128 l) internal returns (MockOwner o) {
        o = _newOwner();
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](l == 0 ? 0 : 1);
        if (l != 0) {
            o.modify(lo, hi, int256(uint256(l)), 0);
            refs[0] = IRefereeSource.PositionRef(lo, hi, 0);
        }
        o.setRanges(refs);
    }

    function _refs1(MockOwner o, int24 lo, int24 hi, bytes32 salt) internal {
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](1);
        refs[0] = IRefereeSource.PositionRef(lo, hi, salt);
        o.setRanges(refs);
    }

    function _refs2(MockOwner o, int24 lo0, int24 hi0, int24 lo1, int24 hi1) internal {
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](2);
        refs[0] = IRefereeSource.PositionRef(lo0, hi0, 0);
        refs[1] = IRefereeSource.PositionRef(lo1, hi1, 0);
        o.setRanges(refs);
    }

    function _deployHook(address source) internal returns (RefereeHook h) {
        IVaultFactory f = IVaultFactory(seatFactory);
        bytes memory args = abi.encode(manager, replay, reader, source, posAdapter, f);
        bytes32 initHash = keccak256(abi.encodePacked(type(RefereeHook).creationCode, args));
        uint256 mark;
        assembly ("memory-safe") {
            mark := mload(0x40)
        }
        for (uint256 s; s < 400_000; s++) {
            address a = address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), address(this), s, initHash)))));
            if (uint160(a) & Hooks.ALL_HOOK_MASK == FLAGS && a.code.length == 0) {
                h = new RefereeHook{salt: bytes32(s)}(manager, replay, reader, source, posAdapter, f);
                require(address(h) == a, "mined address");
                return h;
            }
            assembly ("memory-safe") {
                mstore(0x40, mark)
            }
        }
        revert("no salt");
    }

    function _others(PoolKey memory k) internal {
        _lp(k, minU, maxU, 20e18, S_FULL);
        _lp(k, -1200, 1200, 20e18, S_CONC);
    }

    function _lp(PoolKey memory k, int24 lo, int24 hi, uint128 l, bytes32 salt) internal returns (BalanceDelta) {
        return _lpd(k, lo, hi, int256(uint256(l)), salt);
    }

    function _lpd(PoolKey memory k, int24 lo, int24 hi, int256 d, bytes32 salt) internal returns (BalanceDelta) {
        return modifyLiquidityNoChecks.modifyLiquidity(
            k, ModifyLiquidityParams({tickLower: lo, tickUpper: hi, liquidityDelta: d, salt: salt}), ""
        );
    }

    function _collect(PoolKey memory k, int24 lo, int24 hi, bytes32 salt) internal returns (uint256 f0, uint256 f1) {
        BalanceDelta d = _lpd(k, lo, hi, 0, salt);
        f0 = uint256(int256(d.amount0()));
        f1 = uint256(int256(d.amount1()));
    }

    function _bsalt(uint256 j, Rg memory r) internal pure returns (bytes32) {
        return keccak256(abi.encode("base", j, r.lo, r.hi));
    }

    function _place(uint256 j, Rg[2] memory r, uint256 n, bool base) internal {
        IRefereeSource.PositionRef[] memory refs = new IRefereeSource.PositionRef[](n);
        for (uint256 k; k < n; k++) {
            own[j].modify(r[k].lo, r[k].hi, int256(uint256(r[k].L)), 0);
            if (base) _lp(bkey, r[k].lo, r[k].hi, r[k].L, _bsalt(j, r[k]));
            refs[k] = IRefereeSource.PositionRef(r[k].lo, r[k].hi, 0);
            cur[j][k] = r[k];
        }
        nr[j] = n;
        own[j].setRanges(refs);
    }

    function _remove(uint256 j, bool base) internal {
        for (uint256 k; k < nr[j]; k++) {
            Rg memory r = cur[j][k];
            own[j].modify(r.lo, r.hi, -int256(uint256(r.L)), 0);
            if (base) _lpd(bkey, r.lo, r.hi, -int256(uint256(r.L)), _bsalt(j, r));
        }
    }

    function _move(uint256 j, Rg[2] memory r, uint256 n, bool base) internal {
        _remove(j, base);
        _place(j, r, n, base);
    }

    function _touch(uint256 j) internal {
        if (j == 0 && lens.race(hid, 0).flags & F_OPEN == 0) own[0].notifyHook();
        else hook.sync(address(own[j]));
    }

    function _one(int24 lo, int24 hi, uint128 l) internal pure returns (Rg[2] memory r) {
        r[0] = Rg(lo, hi, l);
    }

    function _initial(bool two) internal pure returns (Rg[2][3] memory r) {
        if (!two) {
            r[0][0] = Rg(-600, 600, 10e18);
            r[1][0] = Rg(-660, 660, 9e18);
            r[2][0] = Rg(-720, 720, 8e18);
        } else {
            r[0][0] = Rg(-1500, 1500, 5e18);
            r[0][1] = Rg(-600, 600, 10e18);
            r[1][0] = Rg(-1800, 1800, 6e18);
            r[1][1] = Rg(-660, 660, 9e18);
            r[2][0] = Rg(-2400, 2400, 5e18);
            r[2][1] = Rg(-720, 720, 8e18);
        }
    }

    function _moved(bool two) internal pure returns (Rg[2][3] memory r) {
        if (!two) {
            r[0][0] = Rg(-180, 780, 10e18);
            r[1][0] = Rg(-240, 840, 9e18);
            r[2][0] = Rg(-300, 960, 8e18);
        } else {
            r[0][0] = Rg(-1560, 1560, 5e18);
            r[0][1] = Rg(-180, 780, 10e18);
            r[1][0] = Rg(-1920, 1920, 6e18);
            r[1][1] = Rg(-240, 840, 9e18);
            r[2][0] = Rg(-2460, 2460, 5e18);
            r[2][1] = Rg(-300, 960, 8e18);
        }
    }

    function _seatAll(bool two, uint256 nOwners) internal {
        Rg[2][3] memory r = _initial(two);
        uint256 n = two ? 2 : 1;
        for (uint256 j; j < nOwners; j++) {
            _place(j, r[j], n, true);
        }
        own[0].notifyHook();
        for (uint256 j = 1; j < nOwners; j++) {
            hook.enrol(hkey, address(own[j]));
        }
        _next(HZN + 1);
    }

    function _raceOnce0() internal {
        own[0].notifyHook();
        _next(HZN + 1);
        hook.settle(address(own[0]));
    }

    function _lapseAt(int24 lo, int24 hi) internal {
        int24 t = _tick(hid);
        int24 c = t / SP;
        if (t < 0 && t % SP != 0) c--;
        c *= SP;
        own[0].armHook(lo - c, hi - c, false, _bn() + 1);
        vm.roll(_bn() + 1);
        own[0].lapseHook();
    }

    function _openRace(uint256 j, bool two) internal {
        _move(j, _moved(two)[j], two ? 2 : 1, true);
        _touch(j);
    }

    function _now() internal view returns (uint256) {
        return vm.getBlockTimestamp();
    }

    function _bn() internal view returns (uint256) {
        return vm.getBlockNumber();
    }

    function _next(uint256 dt) internal {
        vm.warp(vm.getBlockTimestamp() + dt);
        vm.roll(vm.getBlockNumber() + 1);
    }

    function _at(uint256 t) internal {
        vm.warp(t);
        vm.roll(vm.getBlockNumber() + 1);
    }

    function _sw(PoolKey memory k, bool zfo, int256 amt) internal returns (BalanceDelta) {
        return swap(k, zfo, amt, "");
    }

    function _swTo(PoolKey memory k, PoolId id, uint160 target) internal returns (BalanceDelta d) {
        (uint160 c,,,) = manager.getSlot0(id);
        if (target == c) return d;
        d = swapRouter.swap(
            k,
            SwapParams({zeroForOne: target < c, amountSpecified: -1e30, sqrtPriceLimitX96: target}),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
    }

    function _tick(PoolId id) internal view returns (int24 t) {
        (, t,,) = manager.getSlot0(id);
    }

    function _sq(int24 t) internal pure returns (uint160) {
        return TickMath.getSqrtPriceAtTick(t);
    }

    function _noise(uint256 n, uint256 dt, int256 amt) internal {
        for (uint256 i; i < n; i++) {
            _next(dt);
            _sw(hkey, i % 2 == 0, amt);
        }
    }

    function _settle(uint256 i) internal returns (RefereeLens.Card memory c) {
        _at(lens.race(hid, i).end + 1);
        hook.settle(address(own[i]));
        c = lens.card(address(own[i]), lens.cards(address(own[i])) - 1);
    }

    function _amounts(uint160 sqrtP, int24 lo, int24 hi, uint128 l) internal pure returns (uint256 a0, uint256 a1) {
        if (l == 0) return (0, 0);
        uint160 sa = TickMath.getSqrtPriceAtTick(lo);
        uint160 sb = TickMath.getSqrtPriceAtTick(hi);
        if (sqrtP <= sa) {
            a0 = SqrtPriceMath.getAmount0Delta(sa, sb, l, false);
        } else if (sqrtP < sb) {
            a0 = SqrtPriceMath.getAmount0Delta(sqrtP, sb, l, false);
            a1 = SqrtPriceMath.getAmount1Delta(sa, sqrtP, l, false);
        } else {
            a1 = SqrtPriceMath.getAmount1Delta(sa, sb, l, false);
        }
    }

    function _value1(uint256 a0, uint256 a1, uint160 sqrtP) internal pure returns (uint256) {
        return a1 + FullMath.mulDiv(FullMath.mulDiv(a0, sqrtP, FixedPoint96.Q96), sqrtP, FixedPoint96.Q96);
    }

    function _absDiff(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a - b : b - a;
    }

    function _posFees(PoolId id, address o, int24 lo, int24 hi, bytes32 salt)
        internal
        view
        returns (uint256 f0, uint256 f1)
    {
        (uint128 l, uint256 l0, uint256 l1) = manager.getPositionInfo(id, o, lo, hi, salt);
        if (l == 0) return (0, 0);
        (uint256 i0, uint256 i1) = manager.getFeeGrowthInside(id, lo, hi);
        unchecked {
            f0 = FullMath.mulDiv(i0 - l0, l, Q128);
            f1 = FullMath.mulDiv(i1 - l1, l, Q128);
        }
    }

    function _ownerFees(uint256 j) internal view returns (uint256 f0, uint256 f1) {
        for (uint256 k; k < nr[j]; k++) {
            (uint256 a, uint256 b) = _posFees(hid, address(own[j]), cur[j][k].lo, cur[j][k].hi, 0);
            f0 += a;
            f1 += b;
        }
    }

    function _credit(uint256 i) internal view returns (uint256 tw, uint256 cn, uint256 rf, uint256 xf) {
        (uint256 a, uint256 b) = lens.twinTrade(hid, i);
        tw = a + b;
        (a, b) = lens.twinCons(hid, i);
        cn = a + b;
        (a, b) = lens.realFees(hid, i);
        rf = a + b;
        (a, b) = lens.excludedFees(hid, i);
        xf = a + b;
    }

    function _leftCredit(uint256 i) internal view returns (uint256) {
        (uint256 t0, uint256 t1) = lens.leftOutCredit(hid, i);
        return t0 + t1;
    }

    function _flags(uint256 i) internal view returns (uint256) {
        return lens.race(hid, i).flags;
    }

    function _racing() internal view returns (uint256) {
        return lens.header(hid).racing;
    }

    function _checkpointDue(PoolId id) internal view returns (uint256) {
        (,,, uint256 newerTime) = lens.anchor(id);
        return newerTime + Layout.CHECKPOINT_INTERVAL;
    }

    function _nextEvent(PoolId id, uint256 raceEvent) internal view returns (uint256) {
        uint256 checkpoint = _checkpointDue(id);
        return raceEvent < checkpoint ? raceEvent : checkpoint;
    }

    function _baseSlot() internal view returns (uint256) {
        return Layout.poolSlot(PoolId.unwrap(hid));
    }

    function _sl(uint256 slot) internal view returns (uint256) {
        return uint256(hook.extsload(bytes32(slot)));
    }

    function _extraAt(uint256 sb, uint256 rb, uint256 j, uint256 kept) internal view returns (uint256) {
        int256 e = int128(uint128(_sl(sb + Layout.SEAT_IDLE_WORD) >> (128 * j)))
            + int256((_sl(rb + Layout.RACE_CREDIT_WORD + j) >> 128) * kept / 1e6);
        return e > 0 ? uint256(e) : 0;
    }

    function _xfAt(uint256 rb, uint256 kept, uint160 p) internal view returns (uint256) {
        uint256 xf = _sl(rb + Layout.RACE_EXCLUDED_WORD);
        return RangeMath.valueInToken1(uint120(xf) * kept / 1e6, uint120(xf >> 120) * kept / 1e6, p);
    }

    function _realAt(uint256 i, uint160 p) internal view returns (uint256 v) {
        uint256 sb = Layout.seatSlot(_baseSlot(), i);
        uint256 rb = Layout.raceSlot(_baseSlot(), i);
        uint256 s0 = _sl(sb);
        uint256 kept = uint24(s0 >> 176);
        uint256 fl = uint24(_sl(rb) >> Layout.RACE_FLAGS_SHIFT);
        v = RangeMath.valueAt(
            p,
            uint96(_sl(sb + Layout.SEAT_POSITIONS_WORD)),
            _sl(sb + Layout.SEAT_LIQUIDITY_WORD),
            uint8(s0 >> 168),
            _extraAt(sb, rb, 0, kept),
            _extraAt(sb, rb, 1, kept)
        );
        if (fl & Layout.F_LEFT_OUT == 0) return v;
        uint256 xv = _xfAt(rb, kept, p);
        v = v > xv ? v - xv : 0;
    }

    function _twinAt(uint256 i, uint160 p) internal view returns (uint256) {
        uint256 rb = Layout.raceSlot(_baseSlot(), i);
        uint256 kept = uint24(_sl(Layout.seatSlot(_baseSlot(), i)) >> 176);
        uint256 rh = _sl(rb + Layout.RACE_TWIN_WORD);
        uint256 c0 = uint128(_sl(rb + Layout.RACE_CREDIT_WORD)) - 1;
        uint256 c1 = uint128(_sl(rb + Layout.RACE_CREDIT_WORD + 1)) - 1;
        return RangeMath.valueAt(
            p,
            uint96(rh),
            RangeMath.unpackLiquidity(rh >> 96) | (RangeMath.unpackLiquidity(rh >> 176) << 128),
            uint8(_sl(rb) >> 144),
            c0 * kept / 1e6,
            c1 * kept / 1e6
        );
    }

    function _resultAt(uint256 i, uint160 p) internal view returns (int256) {
        return int256(_realAt(i, p)) - int256(_twinAt(i, p));
    }
}
