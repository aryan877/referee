// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RefereeReplay} from "../../src/core/RefereeReplay.sol";
import {RefereeReader} from "../../src/core/RefereeReader.sol";
import {ArrakisAdapter, IArrakisMetaVaultFactory} from "../../src/periphery/ArrakisAdapter.sol";
import {VaultPlanner} from "../../src/vault/VaultPlanner.sol";
import {VaultFactory} from "../../src/vault/VaultFactory.sol";
import {IVaultFactory} from "../../src/interfaces/IVaultFactory.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {Snapshot} from "../../src/core/types/RefereeTypes.sol";
import {Tape, LpRouter} from "./ForkHelpers.sol";
import {LskTape} from "./LskTape.sol";

interface IArrakisModuleV2 {
    struct Range {
        int24 tickLower;
        int24 tickUpper;
    }

    struct LiquidityRange {
        Range range;
        int128 liquidity;
    }

    struct SwapPayload {
        bytes payload;
        address router;
        uint256 amountIn;
        uint256 expectedMinReturn;
        bool zeroForOne;
    }

    function poolKey() external view returns (Currency, Currency, uint24, int24, IHooks);
    function getRanges() external view returns (Range[] memory);
    function isInversed() external view returns (bool);
    function managerFeePIPS() external view returns (uint256);
    function managerBalance0() external view returns (uint256);
    function managerBalance1() external view returns (uint256);
    function totalUnderlying() external view returns (uint256, uint256);
    function totalUnderlyingAtPrice(uint160) external view returns (uint256, uint256);
    function metaVault() external view returns (address);
    function setPool(
        PoolKey calldata,
        LiquidityRange[] calldata,
        SwapPayload calldata,
        uint256,
        uint256,
        uint256,
        uint256
    ) external;
    function rebalance(LiquidityRange[] memory, SwapPayload memory, uint256, uint256, uint256, uint256)
        external
        returns (uint256, uint256, uint256, uint256);
    function priceConvergence(bool zeroForOne, uint160 sqrtPriceLimitX96) external;
    function setPriceConvergence(bool active) external;
    function setPcTolerance(uint24 tolerance) external;
    function accumulatedFee0() external view returns (uint256);
    function accumulatedFee1() external view returns (uint256);
    function maxSlippage() external view returns (uint24);
}

interface IArrakisManager {
    function rebalance(address vault, bytes[] calldata payloads) external;
    function admin() external view returns (address);
    function isManaged(address vault) external view returns (bool);
    function vaultInfo(address vault)
        external
        view
        returns (uint256, uint256, address, uint24, address, address, uint24, uint24);
}

interface IArrakisFactory {
    function deployPublicVault(bytes32, address, address, address, address, bytes calldata, bytes calldata)
        external
        returns (address);
    function deployPrivateVault(bytes32, address, address, address, address, bytes calldata, bytes calldata)
        external
        returns (address);
}

interface IArrakisMetaVault {
    function module() external view returns (address);
    function manager() external view returns (address);
    function whitelistDepositors(address[] calldata depositors) external;
}

contract ArrakisForkTest is Test {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    IPoolManager constant PM = IPoolManager(0x000000000004444c5dc75cB358380D2e3dE08A90);
    address constant MODULE = 0x80A128e2eb686360cBb1F22fb99104267E77CD2c;
    address constant META = 0xAF74485EeF7fb58086115AB5D2851cFe56e3f51A;
    address constant MANAGER = 0x2e6E879648293e939aA68bA4c6c129A1Be733bDA;
    address constant EXECUTOR = 0x2837e93b4c6F5B1c62dAbcDd12671b6ba551eF82;
    address constant LSK = 0x6033F7f88332B8db6ad452B7C6D5bB643990aE3f;
    address constant FACTORY = 0x820FB8127a689327C863de8433278d6181123982;
    address constant V4_BEACON = 0x022a0C7dc85Fc3fF81f9f8Ef65Ae2813A062F556;
    address constant ORACLE = 0x901b9770f8a69Dadb691Ead638F5f5D0863fF290;
    address constant NATIVE = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;
    bytes32 constant REAL_ID = 0x6af632b8235f1a9d95a816f7a4090736346b763a8ab4e8327017aaae72d0d1d2;
    address constant CURATOR = address(0xC0FFEE);
    address constant KEEPER = address(0x4EE9E4);
    address constant STRANGER = address(0x5757);

    uint256 constant FORK_BLOCK = 26300541;
    uint256 constant MOVE_BLOCK = 26300542;
    uint256 constant MOVE_TS = 1793302727;
    uint256 constant END_BLOCK = 26302298;
    uint256 constant END_TS = 1793323883;
    uint256 constant SHIFT = 60;
    uint32 constant HZN = 1 days;
    uint32 constant MW = 30 minutes;
    uint256 constant Q128 = 1 << 128;
    uint256 constant SEAT = 1;
    uint256 constant BAD_FLAGS = Layout.F_THIN | Layout.F_APPROX | Layout.F_BLIND | Layout.F_SELF;
    uint160 constant FLAGS =
        Hooks.AFTER_INITIALIZE_FLAG | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_DONATE_FLAG;

    bool forked;
    RefereeHook hook;
    RefereeLens lens;
    RefereeReader reader;
    ArrakisAdapter adapter;
    VaultFactory factory;
    VaultPlanner planner;
    ScoredVault vault;
    PoolKey real;
    PoolKey rk;
    PoolId rid;
    LpRouter copyLp;
    int24[2] aLo;
    int24[2] aHi;
    uint128[2] aL;

    struct Ticks {
        int24[] tk;
        int256[] net;
        uint256 n;
    }

    struct World {
        Tape tape;
        LpRouter stand;
        LpRouter path;
        PoolKey pk;
        uint128[2] twinL;
        uint256 matched;
        uint256[2] maxSum;
        uint256 consOff;
        uint256 consOut;
    }

    receive() external payable {}

    modifier onFork() {
        if (!forked) {
            vm.skip(true);
            return;
        }
        _;
    }

    function setUp() public {
        forked = block.chainid == 1 && block.number == FORK_BLOCK;
        if (!forked) return;
        real = _moduleKey();
        assertEq(PoolId.unwrap(real.toId()), REAL_ID, "the live ETH/LSK pool");
        IArrakisModuleV2.Range[] memory r = IArrakisModuleV2(MODULE).getRanges();
        for (uint256 k; k < 2; k++) {
            (aLo[k], aHi[k]) = (r[k].tickLower, r[k].tickUpper);
            (aL[k],,) = PM.getPositionInfo(real.toId(), MODULE, aLo[k], aHi[k], 0);
        }
        reader = new RefereeReader(PM);
        adapter = new ArrakisAdapter(IArrakisMetaVaultFactory(FACTORY));
        planner = new VaultPlanner(PM);
        factory = new VaultFactory(PM, planner, keccak256(type(ScoredVault).creationCode));
        hook = _mineHook(new RefereeReplay(address(PM)));
        factory.pin(address(hook));
        lens = new RefereeLens(address(hook));
        (uint160 sP,, uint24 pf,) = PM.getSlot0(real.toId());
        vm.deal(address(this), 1e24);
        vm.deal(CURATOR, 1e18);
        vm.prank(CURATOR);
        (vault,) = factory.create{value: 1e18}(
            type(ScoredVault).creationCode,
            VaultFactory.Params(
                address(hook), real.currency0, real.currency1, 3000, 60, HZN, MW, 24_000, sP, 99_960, 100_020, 1e15
            )
        );
        rk = vault.poolKey();
        rid = rk.toId();
        _protocolFee(rk, pf);
        copyLp = new LpRouter(PM);
        _fund(address(copyLp));
        uint128 others = _copyOthers(real, rk, copyLp, true);
        uint128 l0 = PM.getLiquidity(real.toId());
        _executorCall(abi.encodeWithSelector(IArrakisModuleV2.setPool.selector, rk, _lr(1), _noSwap(), 0, 0, 0, 0));
        assertEq(address(_moduleKey().hooks), address(hook), "the live module now sits in the Referee pool");
        assertEq(PM.getLiquidity(rid), l0, "Referee pool active liquidity equals the real pool's");
        assertEq(PM.getLiquidity(real.toId()), others, "the module left the real pool");
        vm.prank(KEEPER);
        hook.enrol(rk, MODULE);
    }

    function _moduleKey() internal view returns (PoolKey memory k) {
        (Currency c0, Currency c1, uint24 fee, int24 sp, IHooks h) = IArrakisModuleV2(MODULE).poolKey();
        k = PoolKey(c0, c1, fee, sp, h);
    }

    function _mineHook(RefereeReplay replay) internal returns (RefereeHook h) {
        bytes memory args =
            abi.encode(PM, replay, reader, address(adapter), address(0), IVaultFactory(address(factory)));
        bytes32 initHash = keccak256(abi.encodePacked(type(RefereeHook).creationCode, args));
        for (uint256 s; s < 400_000; s++) {
            address a = address(uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), address(this), s, initHash)))));
            if (uint160(a) & Hooks.ALL_HOOK_MASK == FLAGS && a.code.length == 0) {
                h = new RefereeHook{salt: bytes32(s)}(
                    PM, replay, reader, address(adapter), address(0), IVaultFactory(address(factory))
                );
                require(address(h) == a, "mined address");
                return h;
            }
        }
        revert("no salt");
    }

    function _protocolFee(PoolKey memory k, uint24 pf) internal {
        if (pf == 0) return;
        vm.prank(PM.protocolFeeController());
        PM.setProtocolFee(k, pf);
    }

    function _fund(address who) internal {
        vm.deal(who, 1e24);
        deal(LSK, who, 1e28);
    }

    function _noSwap() internal pure returns (IArrakisModuleV2.SwapPayload memory) {
        return IArrakisModuleV2.SwapPayload("", address(0), 0, 0, false);
    }

    function _lr(int256 sign) internal view returns (IArrakisModuleV2.LiquidityRange[] memory r) {
        r = new IArrakisModuleV2.LiquidityRange[](2);
        for (uint256 k; k < 2; k++) {
            r[k] = IArrakisModuleV2.LiquidityRange(
                IArrakisModuleV2.Range(aLo[k], aHi[k]), int128(sign * int256(uint256(aL[k])))
            );
        }
    }

    function _executorCall(bytes memory payload) internal {
        bytes[] memory pl = new bytes[](1);
        pl[0] = payload;
        vm.prank(EXECUTOR, EXECUTOR);
        IArrakisManager(MANAGER).rebalance(META, pl);
    }

    function _executorOrManager(bytes memory payload) internal {
        bytes[] memory pl = new bytes[](1);
        pl[0] = payload;
        vm.prank(EXECUTOR, EXECUTOR);
        (bool ok, bytes memory ret) = MANAGER.call(abi.encodeCall(IArrakisManager.rebalance, (META, pl)));
        if (ok) return;
        console2.log("executor path refused; sent as the manager instead (fork-only privilege)");
        console2.logBytes(ret);
        vm.prank(MANAGER);
        (ok, ret) = MODULE.call(payload);
        if (!ok) console2.logBytes(ret);
        assertTrue(ok);
    }

    function _othersTicks(PoolKey memory k, bool excludeModule) internal view returns (Ticks memory x) {
        PoolId id = k.toId();
        x.tk = new int24[](512);
        x.net = new int256[](512);
        for (int16 w = -58; w <= 57; w++) {
            uint256 bm = PM.getTickBitmap(id, w);
            if (bm == 0) continue;
            for (uint256 b; b < 256; b++) {
                if ((bm >> b) & 1 == 0) continue;
                int24 t = (int24(w) * 256 + int24(uint24(b))) * k.tickSpacing;
                (uint128 g, int128 nt) = PM.getTickLiquidity(id, t);
                int256 go = int256(uint256(g));
                int256 no = nt;
                for (uint256 j; excludeModule && j < 2; j++) {
                    if (aLo[j] == t) (go, no) = (go - int256(uint256(aL[j])), no - int256(uint256(aL[j])));
                    if (aHi[j] == t) (go, no) = (go - int256(uint256(aL[j])), no + int256(uint256(aL[j])));
                }
                if (go == 0) continue;
                (x.tk[x.n], x.net[x.n]) = (t, no);
                x.n++;
            }
        }
    }

    function _copyOthers(PoolKey memory src, PoolKey memory dst, LpRouter lp, bool excludeModule)
        internal
        returns (uint128 active)
    {
        Ticks memory x = _othersTicks(src, excludeModule);
        (, int24 tNow,,) = PM.getSlot0(src.toId());
        int256 lc;
        for (uint256 i; i + 1 < x.n; i++) {
            lc += x.net[i];
            if (x.tk[i] <= tNow && tNow < x.tk[i + 1]) active = uint128(uint256(lc));
            if (lc > 0) lp.modify(dst, x.tk[i], x.tk[i + 1], lc, bytes32(i));
        }
    }

    function _removeOthers(PoolKey memory src, PoolKey memory dst, LpRouter lp) internal {
        Ticks memory x = _othersTicks(src, false);
        int256 lc;
        for (uint256 i; i + 1 < x.n; i++) {
            lc += x.net[i];
            if (lc > 0) lp.modify(dst, x.tk[i], x.tk[i + 1], -lc, bytes32(i));
        }
    }

    function _posFees(PoolId id, address o, int24 lo, int24 hi, bytes32 salt)
        internal
        view
        returns (uint256 f0, uint256 f1)
    {
        (uint128 l, uint256 g0, uint256 g1) = PM.getPositionInfo(id, o, lo, hi, salt);
        (uint256 i0, uint256 i1) = PM.getFeeGrowthInside(id, lo, hi);
        unchecked {
            f0 = FullMath.mulDiv(i0 - g0, l, Q128);
            f1 = FullMath.mulDiv(i1 - g1, l, Q128);
        }
    }

    function _bTicks(uint256 k) internal pure returns (int24 lo, int24 hi) {
        return k == 0 ? (int24(84060), int24(103380)) : (int24(84540), int24(93660));
    }

    function _ts(uint256 bn) internal pure returns (uint256) {
        return MOVE_TS + SHIFT + (bn - MOVE_BLOCK) * (END_TS - MOVE_TS) / (END_BLOCK - MOVE_BLOCK);
    }

    function _rebalanceAndSync() internal returns (World memory w) {
        vm.roll(MOVE_BLOCK);
        vm.warp(MOVE_TS + SHIFT);
        vm.prank(EXECUTOR, EXECUTOR);
        (bool ok, bytes memory ret) = MANAGER.call(LskTape.rebalanceCalldata());
        if (!ok) console2.logBytes(ret);
        assertTrue(ok, "the executor's real rebalance calldata ran through the real manager");
        for (uint256 k; k < 2; k++) {
            (uint128 la,,) = PM.getPositionInfo(rid, MODULE, aLo[k], aHi[k], 0);
            assertEq(la, 0, "A vacated");
        }
        vm.prank(KEEPER);
        hook.sync(MODULE);
        RefereeLens.Race memory r = lens.race(rid, SEAT);
        assertEq(r.flags & (Layout.F_OPEN | Layout.F_UNSEASONED), Layout.F_OPEN | Layout.F_UNSEASONED);
        for (uint256 k; k < 2; k++) {
            assertEq(r.twinTicks[2 * k], aLo[k], "the twin is the range the module left");
            assertEq(r.twinTicks[2 * k + 1], aHi[k]);
            w.twinL[k] = uint128(r.twinL[k]);
        }
        w.tape = new Tape(PM);
        _fund(address(w.tape));
    }

    function _pathWorld(World memory w, uint128 extra) internal {
        address stub = address(uint160(Hooks.BEFORE_DONATE_FLAG) | (uint160(0xBEEF) << 144));
        w.pk = PoolKey(real.currency0, real.currency1, real.fee, real.tickSpacing, IHooks(stub));
        (uint160 sP,, uint24 pf,) = PM.getSlot0(rid);
        PM.initialize(w.pk, sP);
        _protocolFee(w.pk, pf);
        _copyOthers(real, w.pk, copyLp, false);
        w.path = new LpRouter(PM);
        _fund(address(w.path));
        for (uint256 k; k < 2; k++) {
            w.path.modify(w.pk, aLo[k], aHi[k], int256(uint256(w.twinL[k])), bytes32(k));
        }
        if (extra != 0) w.path.modify(w.pk, -887_220, 887_220, int256(uint256(extra)), bytes32(uint256(9)));
    }

    function _standWorld(World memory w, uint128 extra) internal {
        w.stand = new LpRouter(PM);
        _fund(address(w.stand));
        for (uint256 k; k < 2; k++) {
            w.stand.modify(real, aLo[k], aHi[k], int256(uint256(w.twinL[k])), bytes32(k));
        }
        if (extra != 0) w.stand.modify(real, -887_220, 887_220, int256(uint256(extra)), bytes32(uint256(9)));
    }

    function _params(LskTape.S memory s, uint256 mode) internal pure returns (SwapParams memory p) {
        bool zfo = s.a0 < 0;
        bool exactIn = mode == 1 || mode == 3;
        p.zeroForOne = zfo;
        p.amountSpecified = exactIn == zfo ? int256(s.a0) : int256(s.a1);
        p.sqrtPriceLimitX96 = mode >= 3 ? s.sqrtP : (zfo ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1);
    }

    function _replayExact(Tape tape, LskTape.S memory s) internal returns (uint256) {
        for (uint256 mode = 1; mode <= 4; mode++) {
            try tape.run(Tape.Job(rk, _params(s, mode), true, s.a0, s.a1, s.sqrtP, s.tick, s.L)) {
                return mode;
            } catch {}
        }
        tape.run(Tape.Job(rk, _params(s, 1), false, 0, 0, 0, 0, 0));
        return 0;
    }

    function _drivePath(World memory w, uint160 target) internal {
        (uint160 c,,,) = PM.getSlot0(w.pk.toId());
        if (c == target) return;
        bool zfo = target < c;
        w.tape.run(Tape.Job(w.pk, SwapParams(zfo, zfo ? -int256(1e24) : -int256(1e27), target), false, 0, 0, 0, 0, 0));
        (c,,,) = PM.getSlot0(w.pk.toId());
        assertEq(c, target, "path world at the recorded price");
    }

    function _swaps(World memory w, uint256 n, bool exact) internal {
        LskTape.S[] memory sw = LskTape.swaps();
        for (uint256 i; i < n; i++) {
            LskTape.S memory s = sw[i];
            vm.roll(s.bn);
            vm.warp(_ts(s.bn));
            uint256 mode = 1;
            if (exact) {
                mode = _replayExact(w.tape, s);
                if (mode != 0) w.matched++;
            } else {
                w.tape.run(Tape.Job(rk, _params(s, 1), false, 0, 0, 0, 0, 0));
            }
            if (address(w.stand) != address(0)) {
                w.tape.run(Tape.Job(real, _params(s, mode == 2 || mode == 4 ? 2 : 1), false, 0, 0, 0, 0, 0));
            }
            if (address(w.path) != address(0)) {
                (uint160 sR,,,) = PM.getSlot0(rid);
                _drivePath(w, sR);
                _boundStep(w, i);
            }
        }
    }

    uint256[6] internal lastBounds;

    function _boundStep(World memory w, uint256 i) internal {
        uint256[6] memory b;
        (b[0], b[1]) = lens.twinCons(rid, SEAT);
        (b[2], b[3]) = _twinFees(w.path, w.pk);
        (b[4], b[5]) = _twinFees(w.stand, real);
        for (uint256 j; j < 2; j++) {
            _boundToken(w, b, j, i == 0);
        }
        for (uint256 j; j < 6; j++) {
            lastBounds[j] = b[j];
        }
    }

    function _boundToken(World memory w, uint256[6] memory b, uint256 j, bool first) internal view {
        uint256 dc = b[j] - (first ? 0 : lastBounds[j]);
        uint256 dp = b[2 + j] - (first ? 0 : lastBounds[2 + j]);
        uint256 dt = b[4 + j] - (first ? 0 : lastBounds[4 + j]);
        uint256 m = dp > dt ? dp : dt;
        w.maxSum[j] += m;
        if ((dc > m ? dc - m : m - dc) > 2) {
            w.consOff++;
            console2.log("bound switch inside a swap: token, cons step, path LP, trade LP", j, dc);
            console2.log("   ", dp, dt);
        }
        if (dc + 4 < m || dc > dp + dt + 4) w.consOut++;
    }

    function _twinFees(LpRouter lp, PoolKey memory k) internal view returns (uint256 f0, uint256 f1) {
        for (uint256 j; j < 2; j++) {
            (uint256 a, uint256 b) = _posFees(k.toId(), address(lp), aLo[j], aHi[j], bytes32(j));
            f0 += a;
            f1 += b;
        }
    }

    function _moduleFees(PoolId id) internal view returns (uint256 f0, uint256 f1) {
        for (uint256 k; k < 2; k++) {
            (int24 lo, int24 hi) = _bTicks(k);
            (uint256 a, uint256 b) = _posFees(id, MODULE, lo, hi, 0);
            f0 += a;
            f1 += b;
        }
    }

    function _realArm(uint160 sp) internal view returns (uint256 r0, uint256 r1) {
        Snapshot memory sn = reader.snapshot(rid, address(adapter), MODULE, MODULE);
        (r0, r1) = RangeMath.amountsOf(sp, sn.ticks, sn.liquidity, sn.count);
        r0 += sn.idle0 + sn.fees0 * sn.keptPips / 1e6;
        r1 += sn.idle1 + sn.fees1 * sn.keptPips / 1e6;
    }

    function _underlyingPoolOrder() internal view returns (uint256 u0, uint256 u1) {
        (u0, u1) = IArrakisModuleV2(MODULE).totalUnderlying();
        if (IArrakisModuleV2(MODULE).isInversed()) (u0, u1) = (u1, u0);
    }

    struct RealEnd {
        uint160 sqrtP;
        int24 tick;
        uint128 l;
        uint256 f0;
        uint256 f1;
        uint256[2] posL;
    }

    function _readRealEnd() internal returns (RealEnd memory e) {
        uint256 main = vm.activeFork();
        vm.createSelectFork(vm.envString("ETH_RPC_URL"), END_BLOCK);
        PoolId id = PoolId.wrap(REAL_ID);
        (e.sqrtP, e.tick,,) = PM.getSlot0(id);
        e.l = PM.getLiquidity(id);
        (e.f0, e.f1) = _moduleFees(id);
        for (uint256 k; k < 2; k++) {
            (int24 lo, int24 hi) = _bTicks(k);
            (e.posL[k],,) = PM.getPositionInfo(id, MODULE, lo, hi, 0);
        }
        vm.selectFork(main);
    }

    function test_fork_executorPlacesLiveModule_enrolledWithLeftoversAndKeptShare() public onFork {
        RefereeLens.Seat memory s = lens.seat(rid, SEAT);
        assertEq(s.owner, MODULE);
        assertEq(s.nPos, 2);
        uint256 fee = IArrakisModuleV2(MODULE).managerFeePIPS();
        assertEq(s.kept, 1e6 - fee, "kept share is 1e6 minus managerFeePIPS");
        for (uint256 k; k < 2; k++) {
            assertEq(s.ticks[2 * k], aLo[k]);
            assertEq(s.ticks[2 * k + 1], aHi[k]);
            assertEq(s.liquidity[k], aL[k], "the hook watches the module's live liquidity");
        }
        Snapshot memory sn = reader.snapshot(rid, address(adapter), MODULE, MODULE);
        (uint256 a0, uint256 a1) =
            (IArrakisModuleV2(MODULE).accumulatedFee0(), IArrakisModuleV2(MODULE).accumulatedFee1());
        if (IArrakisModuleV2(MODULE).isInversed()) (a0, a1) = (a1, a0);
        console2.log(
            "leftovers (ETH / LSK) and fees held for claimFees", MODULE.balance, IERC20Minimal(LSK).balanceOf(MODULE)
        );
        console2.log("fees held for claimFees (ETH / LSK)", a0, a1);
        assertEq(sn.idle0 + a0, MODULE.balance, "leftover native ETH counted whole");
        assertEq(sn.idle1 + a1, IERC20Minimal(LSK).balanceOf(MODULE), "leftover LSK counted whole");
        assertGt(sn.idle0 + sn.idle1, 0);
        (uint160 sp,,,) = PM.getSlot0(rid);
        (uint256 r0, uint256 r1) = _realArm(sp);
        (uint256 u0, uint256 u1) = _underlyingPoolOrder();
        console2.log("real arm (ETH / LSK)", r0, r1);
        console2.log("module totalUnderlying (ETH / LSK)", u0, u1);
        assertLe(r0 > u0 ? r0 - u0 : u0 - r0, 2, "real arm equals totalUnderlying within 2 wei");
        assertLe(r1 > u1 ? r1 - u1 : u1 - r1, 2);
        assertTrue(IArrakisManager(MANAGER).isManaged(META));
    }

    function test_fork_strangersAreRefused() public onFork {
        bytes[] memory pl = new bytes[](1);
        pl[0] = abi.encodeWithSelector(IArrakisModuleV2.setPool.selector, real, _lr(1), _noSwap(), 0, 0, 0, 0);
        vm.prank(STRANGER, STRANGER);
        vm.expectRevert(bytes4(keccak256("NotExecutor()")));
        IArrakisManager(MANAGER).rebalance(META, pl);
        vm.prank(STRANGER);
        vm.expectRevert();
        IArrakisModuleV2(MODULE).rebalance(_lr(-1), _noSwap(), 0, 0, 0, 0);
        vm.prank(STRANGER);
        vm.expectRevert(Layout.NotSeated.selector);
        hook.recordMove(uint160(1 << 96), 0);
        vm.prank(MODULE);
        vm.expectRevert(RefereeHook.NotVault.selector);
        hook.recordMove(uint160(1 << 96), 1);
        vm.prank(MODULE);
        vm.expectRevert(RefereeHook.NotVault.selector);
        hook.arm(-600, 600, false, block.number + 1);
        vm.prank(MODULE);
        vm.expectRevert(RefereeHook.NotVault.selector);
        hook.lapse();
        assertTrue(adapter.accepts(MODULE), "the live module: its meta vault is an Arrakis factory private vault");
        assertFalse(adapter.accepts(address(vault)), "a contract that is not an Arrakis module");
        assertFalse(adapter.accepts(META), "a meta vault is not its own module");
        vm.expectRevert(RefereeHook.AlreadySeated.selector);
        hook.enrol(rk, MODULE);
        vm.expectRevert(RefereeHook.NotSmall.selector);
        hook.evict(MODULE);
    }

    function test_fork_strangerVaultInRefereePool_onlyArrakisExecutorRebalances() public onFork {
        (,, address orc, uint24 dev,,, uint24 slip,) = IArrakisManager(MANAGER).vaultInfo(META);
        bytes memory modPayload = abi.encodeWithSelector(
            bytes4(
                keccak256(
                    "initialize(bool,(address,address,uint24,int24,address),address,uint24,bool,bool,uint24,address)"
                )
            ),
            true,
            rk,
            orc,
            IArrakisModuleV2(MODULE).maxSlippage(),
            false,
            false,
            uint24(10_000)
        );
        bytes memory mgmtSelf = abi.encode(orc, dev, uint256(3600), STRANGER, STRANGER, slip);
        bytes memory mgmt = abi.encode(orc, dev, uint256(3600), EXECUTOR, STRANGER, slip);
        vm.startPrank(STRANGER, STRANGER);
        vm.expectRevert(bytes4(keccak256("NotADeployer()")));
        IArrakisFactory(FACTORY).deployPublicVault(
            bytes32(uint256(1)), LSK, NATIVE, STRANGER, V4_BEACON, modPayload, mgmt
        );
        vm.expectRevert();
        IArrakisFactory(FACTORY).deployPrivateVault(
            bytes32(uint256(2)), LSK, NATIVE, STRANGER, V4_BEACON, modPayload, mgmtSelf
        );
        address v = IArrakisFactory(FACTORY).deployPrivateVault(
            bytes32(uint256(3)), LSK, NATIVE, STRANGER, V4_BEACON, modPayload, mgmt
        );
        vm.stopPrank();
        address m = IArrakisMetaVault(v).module();
        (,,,, IHooks h) = IArrakisModuleV2(m).poolKey();
        assertEq(address(h), address(hook), "a new Arrakis vault created in a Referee pool");
        assertTrue(IArrakisManager(MANAGER).isManaged(v));
        _fund(STRANGER);
        vm.startPrank(STRANGER, STRANGER);
        address[] memory d = new address[](1);
        d[0] = STRANGER;
        (bool ok,) = v.call(abi.encodeWithSignature("whitelistDepositors(address[])", d));
        assertTrue(ok, "the owner whitelists itself");
        IERC20Approve(LSK).approve(m, type(uint256).max);
        (ok,) = v.call{value: 1e14}(abi.encodeWithSignature("deposit(uint256,uint256)", uint256(1e18), uint256(1e14)));
        assertTrue(ok, "the owner deposits");
        vm.stopPrank();
        (, int24 tNow,,) = PM.getSlot0(rid);
        int24 c = (tNow / 60) * 60;
        IArrakisModuleV2.LiquidityRange[] memory lr = new IArrakisModuleV2.LiquidityRange[](1);
        lr[0] = IArrakisModuleV2.LiquidityRange(IArrakisModuleV2.Range(c - 6000, c + 6000), int128(1e15));
        bytes[] memory pl = new bytes[](1);
        pl[0] = abi.encodeWithSelector(IArrakisModuleV2.rebalance.selector, lr, _noSwap(), 0, 0, 0, 0);
        vm.warp(vm.getBlockTimestamp() + 7200);
        vm.prank(STRANGER, STRANGER);
        vm.expectRevert(bytes4(keccak256("NotExecutor()")));
        IArrakisManager(MANAGER).rebalance(v, pl);
        vm.prank(EXECUTOR, EXECUTOR);
        IArrakisManager(MANAGER).rebalance(v, pl);
        (uint128 lm,,) = PM.getPositionInfo(rid, m, c - 6000, c + 6000, 0);
        assertEq(lm, 1e15, "only Arrakis's executor can place its liquidity in the Referee pool");
    }

    function test_fork_realRebalanceAnd67Swaps_twinAndRealArmAgainstTheChain() public onFork {
        RealEnd memory e = _readRealEnd();
        World memory w = _rebalanceAndSync();
        for (uint256 k; k < 2; k++) {
            (int24 lo, int24 hi) = _bTicks(k);
            (uint128 lb,,) = PM.getPositionInfo(rid, MODULE, lo, hi, 0);
            assertEq(lb, e.posL[k], "B minted with the real chain's liquidity");
        }
        _pathWorld(w, 0);
        _standWorld(w, 0);
        _swaps(w, LskTape.N, true);
        assertEq(w.matched, LskTape.N, "all 67 swaps equal the real Swap events");
        _checkChain(e);
        _checkTwin(w);
        _settleDominant();
    }

    function _checkChain(RealEnd memory e) internal view {
        (uint160 sM, int24 tM,,) = PM.getSlot0(rid);
        assertEq(sM, e.sqrtP, "end price equals the real chain's");
        assertEq(tM, e.tick);
        assertEq(PM.getLiquidity(rid), e.l);
        (uint256 m0, uint256 m1) = _moduleFees(rid);
        assertEq(m0, e.f0, "the real position earned the chain's own fees, ETH, to the wei");
        assertEq(m1, e.f1, "LSK to the wei");
        (uint256 h0, uint256 h1) = lens.realFees(rid, SEAT);
        console2.log("chain B fees (ETH / LSK)", e.f0, e.f1);
        console2.log("hook real-arm fees", h0, h1);
        assertLe(m0 > h0 ? m0 - h0 : h0 - m0, LskTape.N, "real-arm fees within 1 wei per swap of PoolManager");
        assertLe(m1 > h1 ? m1 - h1 : h1 - m1, LskTape.N);
        _checkManagerBalance(m0, m1);
    }

    function test_fork_managerBalanceIsTheManagersShareOfUncollectedFees() public onFork {
        _rebalanceAndSync();
        (uint256 m0, uint256 m1) = _moduleFees(rid);
        _checkManagerBalance(m0, m1);
    }

    function _checkManagerBalance(uint256 m0, uint256 m1) internal view {
        uint256 fee = IArrakisModuleV2(MODULE).managerFeePIPS();
        (uint256 b0, uint256 b1) =
            (IArrakisModuleV2(MODULE).managerBalance0(), IArrakisModuleV2(MODULE).managerBalance1());
        if (IArrakisModuleV2(MODULE).isInversed()) (b0, b1) = (b1, b0);
        console2.log("managerBalance (ETH / LSK) and managerFeePIPS", b0, b1, fee);
        assertLe(_gap(b0, m0 * fee / 1e6), 2, "managerBalance is the manager's share of the uncollected fees, ETH");
        assertLe(_gap(b1, m1 * fee / 1e6), 2, "LSK: nothing is held apart in the balances, so idle counts them whole");
    }

    function _gap(uint256 a, uint256 b) internal pure returns (uint256) {
        return a > b ? a - b : b - a;
    }

    function _checkTwin(World memory w) internal view {
        (uint256 t0, uint256 t1) = lens.twinTrade(rid, SEAT);
        (uint256 c0, uint256 c1) = lens.twinCons(rid, SEAT);
        (uint256 s0, uint256 s1) = _twinFees(w.stand, real);
        (uint256 p0, uint256 p1) = _twinFees(w.path, w.pk);
        console2.log("twin trade credit", t0, t1);
        console2.log("LP holding the twin in the real pool, same swaps", s0, s1);
        console2.log("twin conservative credit", c0, c1);
        console2.log("LP holding the twin in a pool driven along the same prices", p0, p1);
        console2.log("per swap, max of the price-path LP and the same-swaps LP, summed", w.maxSum[0], w.maxSum[1]);
        console2.log("token-swaps where cons is over 2 wei from that max (bound switches inside a swap)", w.consOff);
        assertLe(t0 > s0 ? t0 - s0 : s0 - t0, 4, "twin trade credit equals a real LP on the same swaps");
        assertLe(t1 > s1 ? t1 - s1 : s1 - t1, 4);
        assertEq(w.consOut, 0, "every swap: max(path LP, trade LP) - 4 <= cons <= path LP + trade LP + 4");
        assertLe(w.consOff, 6, "elsewhere cons is the larger world to 2 wei");
        assertGe(c0 + 2 * LskTape.N, w.maxSum[0]);
        assertGe(c1 + 2 * LskTape.N, w.maxSum[1]);
        assertGe(c0 + 2 * LskTape.N, p0);
        assertGe(c1 + 2 * LskTape.N, p1);
        assertGe(c0, t0);
        assertGe(c1, t1);
    }

    function _settleDominant() internal {
        RefereeLens.Race memory r = lens.race(rid, SEAT);
        assertEq(r.flags & BAD_FLAGS, 0, "no thin, approximate, blind or self flag");
        vm.warp(r.end + 1);
        vm.roll(vm.getBlockNumber() + 1);
        hook.settle(MODULE);
        RefereeLens.Card memory c = lens.card(MODULE, 0);
        console2.log("verdict, flags, twin share ppm", c.verdict, c.flags, c.twinShare);
        console2.logInt(c.trade);
        console2.logInt(c.cons);
        assertEq(c.flags & Layout.F_UNSEASONED, Layout.F_UNSEASONED, "first race after enrolment: gains never count");
        assertEq(c.flags & Layout.F_VOID, 0, "nothing voids on depth");
        assertGt(c.twinShare, 900_000, "the module dominates its pool");
        (int256 cum,) = lens.series(MODULE);
        assertLe(cum, 0);
    }

    function test_fork_lowShareRace_bothBoundsClose() public onFork {
        uint128 extra = 3 * aL[0];
        LpRouter big = new LpRouter(PM);
        _fund(address(big));
        big.modify(rk, -887_220, 887_220, int256(uint256(extra)), bytes32(uint256(9)));
        World memory w = _rebalanceAndSync();
        _pathWorld(w, extra);
        _standWorld(w, extra);
        _swaps(w, LskTape.N, false);
        _checkLowShare(w);
        RefereeLens.Race memory r = lens.race(rid, SEAT);
        assertEq(r.flags & BAD_FLAGS, 0);
        assertLt(r.twinShare, 333_334, "twin share under one third");
        vm.warp(r.end + 1);
        vm.roll(vm.getBlockNumber() + 1);
        hook.settle(MODULE);
        RefereeLens.Card memory c = lens.card(MODULE, 0);
        console2.log("low share: verdict, flags, twin share ppm", c.verdict, c.flags, c.twinShare);
        assertEq(c.flags & Layout.F_VOID, 0);
        console2.logInt(c.trade);
        console2.logInt(c.cons);
    }

    function _checkLowShare(World memory w) internal view {
        (uint256 m0, uint256 m1) = _moduleFees(rid);
        (uint256 h0, uint256 h1) = lens.realFees(rid, SEAT);
        assertLe(m0 > h0 ? m0 - h0 : h0 - m0, LskTape.N);
        assertLe(m1 > h1 ? m1 - h1 : h1 - m1, LskTape.N);
        console2.log("low share: real arm fees vs PoolManager (ETH)", h0, m0);
        (uint256 t0, uint256 t1) = lens.twinTrade(rid, SEAT);
        (uint256 s0, uint256 s1) = _twinFees(w.stand, real);
        console2.log("low share: twin trade vs LP in the real pool (ETH)", t0, s0);
        console2.log("low share: twin trade vs LP in the real pool (LSK)", t1, s1);
        assertLe(t0 > s0 ? t0 - s0 : s0 - t0, 4);
        assertLe(t1 > s1 ? t1 - s1 : s1 - t1, 4);
        (uint256 c0, uint256 c1) = lens.twinCons(rid, SEAT);
        console2.log("low share: twin conservative (ETH / LSK)", c0, c1);
        console2.log("low share: token-swaps where cons is over 2 wei from the larger world", w.consOff);
        assertLe((c0 - t0) * 100, t0 * 5, "the bounds sit within 5% at low share");
        assertLe((c1 - t1) * 100, t1 * 5);
        assertEq(w.consOut, 0);
    }

    function test_fork_selfSwap_priceConvergence_flaggedSelf_twinNotCredited() public onFork {
        World memory w = _rebalanceAndSync();
        _swaps(w, 20, true);
        assertEq(w.matched, 20);
        vm.warp(vm.getBlockTimestamp() + 2 hours);
        vm.roll(vm.getBlockNumber() + 1);
        IArrakisModuleV2.LiquidityRange[] memory burn = new IArrakisModuleV2.LiquidityRange[](2);
        for (uint256 k; k < 2; k++) {
            (int24 lo, int24 hi) = _bTicks(k);
            (uint128 l,,) = PM.getPositionInfo(rid, MODULE, lo, hi, 0);
            burn[k] = IArrakisModuleV2.LiquidityRange(IArrakisModuleV2.Range(lo, hi), -int128(l));
        }
        _executorOrManager(abi.encodeWithSelector(IArrakisModuleV2.rebalance.selector, burn, _noSwap(), 0, 0, 0, 0));
        assertEq(IArrakisModuleV2(MODULE).getRanges().length, 0, "the executor emptied the module's ranges");
        vm.prank(KEEPER);
        hook.sync(MODULE);
        _removeOthers(real, rk, copyLp);
        assertEq(PM.getLiquidity(rid), 0, "no liquidity left at the price, as price convergence requires");
        address admin = IArrakisManager(MANAGER).admin();
        vm.startPrank(admin);
        IArrakisModuleV2(MODULE).setPriceConvergence(true);
        IArrakisModuleV2(MODULE).setPcTolerance(1_000_000);
        vm.stopPrank();
        (uint256 t0, uint256 t1) = lens.twinTrade(rid, SEAT);
        (uint256 c0, uint256 c1) = lens.twinCons(rid, SEAT);
        assertEq(_flagsOf(SEAT) & Layout.F_SELF, 0);
        (uint160 sp,,,) = PM.getSlot0(rid);
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + 2 hours);
        _executorOrManager(abi.encodeWithSelector(IArrakisModuleV2.priceConvergence.selector, true, sp - sp / 10_000));
        assertEq(_flagsOf(SEAT) & Layout.F_SELF, Layout.F_SELF, "the module's own swap is SELF");
        (uint256 u0, uint256 u1) = lens.twinTrade(rid, SEAT);
        (uint256 d0, uint256 d1) = lens.twinCons(rid, SEAT);
        assertEq(u0, t0, "the twin is not credited on the owner's own swap");
        assertEq(u1, t1);
        assertEq(d0, c0);
        assertEq(d1, c1);
    }

    function _flagsOf(uint256 i) internal view returns (uint256) {
        return lens.race(rid, i).flags;
    }
}

interface IERC20Approve {
    function approve(address, uint256) external returns (bool);
}
