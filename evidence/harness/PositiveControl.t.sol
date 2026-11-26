// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {VaultBase} from "../../test/utils/VaultBase.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {VaultPlanner} from "../../src/vault/VaultPlanner.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RaceLib} from "../../src/core/libraries/RaceLib.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

contract PositiveControl is VaultBase {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;

    address constant TAPE = address(uint160(uint256(keccak256("positive.control.tape"))));
    uint256 BLOCK0;
    uint256 constant K_HOLD = 0;
    uint256 constant K_HONEST = 1;
    uint256 constant K_LAPSE = 2;
    uint256 constant K_FIXED = 3;
    uint256 constant K_WASH = 4;
    uint256 constant K_FLASH = 5;
    uint256 constant K_GRIEF = 6;
    uint256 constant K_ORACLE = 7;
    uint256 constant K_ORACLE2 = 8;
    uint128 constant LV = 2e17;
    uint128 constant LSEED = 2e15;

    uint256 kind;
    uint256 depth;
    uint256 BS;
    uint256 T0;
    uint256 nLegs;
    int24 W;
    int24 band;
    uint256 fixedEvery;
    string outPath;
    string sumPath;
    string lineBuf;
    string label;

    int24 concLo;
    int24 concHi;
    uint128 concL;
    uint128 fullL;
    int24 constant CONC_HALF = 1800;
    int24 constant CONC_DRIFT = 1200;

    uint256 phase;
    uint256 lastCommitTs;
    uint256 nextAttack;
    uint256 nCommits;
    uint256 nFar;
    uint256 nYoung;
    uint256 nOpenErr;
    uint256 nCommitOther;
    uint256 nExec;
    uint256 nRefused;
    uint256 nLapse;
    uint256 nBid;
    uint256 nCards;
    uint256 aliceShares;
    uint256 curatorSeed;
    uint256 gross0;
    uint256 gross1;
    uint256 feeGrowth0Start;
    uint256 feeGrowth1Start;
    uint256 depositorFees0;
    uint256 depositorFees1;
    uint256 pending0;
    uint256 pending1;
    uint256 pendingDepositor0;
    uint256 pendingDepositor1;
    uint256 aliceIn0;
    uint256 aliceIn1;
    uint256 attackSpend0;
    uint256 attackSpend1;
    uint256 attackRecv0;
    uint256 attackRecv1;
    uint256 washCount;
    uint256 nRaceBlocked;
    uint256 lastBlockedRace;
    uint256 secsOut;
    uint256 secsTotal;
    uint256 lastLegTs;
    uint256 attackEvery;
    uint128 flashX;
    uint256 flashLambda;
    uint256 nFlashRefused;
    uint256 griefRounds;
    uint256 griefed;
    uint256 firedAtRace;
    bytes32 constant S_FLASH = bytes32(uint256(99));

    function _load() internal {
        BLOCK0 = 1_000_000 + 7919 * vm.envOr("SEED", uint256(0));
        kind = vm.envOr("KIND", uint256(K_HONEST));
        depth = vm.envOr("DEPTH", uint256(2));
        BS = vm.envOr("BS", uint256(1));
        W = int24(int256(vm.envOr("W", uint256(1200))));
        band = int24(int256(vm.envOr("BAND", uint256(480))));
        fixedEvery = vm.envOr("FIXED_EVERY", uint256(2 days));
        attackEvery = vm.envOr("ATTACK_EVERY", uint256(3 hours));
        flashX = uint128(vm.envOr("FLASH_X", uint256(10)));
        griefRounds = vm.envOr("GRIEF_ROUNDS", uint256(5));
        flashLambda = vm.envOr("FLASH_LAMBDA", uint256(100));
        oracleLook = vm.envOr("ORACLE_LOOK", uint256(600));
        label = vm.envOr("LABEL", string("run"));
        string memory rdir = vm.envOr("RDIR", string("./results"));
        outPath = string.concat(rdir, "/", label, ".csv");
        sumPath = string.concat(rdir, "/", label, ".summary");
        string memory tape = vm.envOr("TAPE", string("./data/legs_2026-06_2026-10.bin"));
        bytes memory raw = vm.readFileBinary(tape);
        nLegs = uint256(uint64(bytes8(_slice8(raw))));
        vm.etch(TAPE, raw);
        require(nLegs > 0 && raw.length == 8 + 32 * nLegs, "tape size");
        uint256 maxLegs = vm.envOr("MAXLEGS", uint256(type(uint64).max));
        if (nLegs > maxLegs) nLegs = maxLegs;
        vm.writeFile(outPath, "");
        vm.writeFile(sumPath, "");
    }

    function _slice8(bytes memory b) internal pure returns (bytes8 r) {
        assembly {
            r := mload(add(b, 0x20))
        }
    }

    function _leg(uint256 i) internal view returns (uint256 ts, uint160 sq) {
        uint256 w;
        address t = TAPE;
        assembly {
            extcodecopy(t, 0, add(8, mul(i, 32)), 32)
            w := mload(0)
        }
        sq = uint160(w);
        ts = w >> 160;
    }

    function _setTime(uint256 ts) internal {
        vm.warp(ts);
        vm.roll(BLOCK0 + (ts - T0) / BS);
    }

    function _floorSp(int24 t) internal pure returns (int24) {
        int24 c = t / 60;
        if (t < 0 && t % 60 != 0) c--;
        return c * 60;
    }

    function _spotTick() internal view returns (int24 t) {
        (, t,,) = manager.getSlot0(hid);
    }

    function _setup() internal {
        (uint256 t0, uint160 s0) = _leg(0);
        T0 = t0 - 1 hours;
        vm.warp(T0);
        vm.roll(BLOCK0);
        _bootEnv();
        P0 = s0;
        vm.warp(T0);
        vm.roll(BLOCK0);
        int24 c = _floorSp(TickMath.getTickAtSqrtPrice(s0));
        vault = _create(CURATOR, hkey, c - 1200, c + 1200, LSEED);
        curatorSeed = vault.balanceOf(CURATOR);
        _fund(ALICE);
        (uint256 a0, uint256 a1) = _deposit(ALICE, uint256(LV) - uint256(LSEED));
        aliceIn0 = a0;
        aliceIn1 = a1;
        aliceShares = vault.balanceOf(ALICE);
        MockERC20(Currency.unwrap(currency0)).approve(address(vault), type(uint256).max);
        MockERC20(Currency.unwrap(currency1)).approve(address(vault), type(uint256).max);
        fullL = uint128(uint256(LV) * depth / 2);
        concL = fullL;
        minU = TickMath.minUsableTick(SP);
        maxU = TickMath.maxUsableTick(SP);
        _lp(hkey, minU, maxU, fullL, S_FULL);
        concLo = c - CONC_HALF;
        concHi = c + CONC_HALF;
        _lp(hkey, concLo, concHi, concL, S_CONC);
        lastCommitTs = T0;
        (feeGrowth0Start, feeGrowth1Start) = manager.getFeeGrowthGlobals(hid);
        vm.writeLine(outPath, _header());
    }

    function _header() internal pure returns (string memory) {
        return "n,start,end,verdict,flags,trade,cons,realValue,seriesBefore,seriesAfter,supplyBefore,supplyAfter,escrowBefore,escrowAfter,twinShare,markTick,tickAtH,nTwin,tw0lo,tw0hi,tw1lo,tw1hi,twL0,twL1,real0lo,real0hi,real1lo,real1hi,realL0,realL1,realFee0,realFee1,twinCons0,twinCons1,twinTrade0,twinTrade1,xf0,xf1,thin0,thin1,centre";
    }

    function _f(int256 v) internal {
        lineBuf = string.concat(lineBuf, vm.toString(v), ",");
    }

    function _fu(uint256 v) internal {
        lineBuf = string.concat(lineBuf, vm.toString(v), ",");
    }

    function _flushLine() internal {
        vm.writeLine(outPath, lineBuf);
        lineBuf = "";
    }

    function _recordCard(int256 c0, int256 c1, uint256 s0, uint256 s1, uint256 e0, uint256 e1) internal {
        uint256 n = lens.cards(address(vault));
        RefereeLens.Card memory cd = lens.card(address(vault), n - 1);
        RefereeLens.Race memory r = lens.race(hid, 0);
        RefereeLens.Seat memory st = lens.seat(hid, 0);
        _fu(n - 1);
        _fu(cd.start);
        _fu(cd.end);
        _fu(cd.verdict);
        _fu(cd.flags);
        _f(cd.trade);
        _f(cd.cons);
        _fu(cd.realValue);
        _f(c0);
        _f(c1);
        _fu(s0);
        _fu(s1);
        _fu(e0);
        _fu(e1);
        _fu(cd.twinShare);
        _f(cd.markTick);
        _f(cd.tickAtH);
        _fu(r.nTwin);
        _f(r.twinTicks[0]);
        _f(r.twinTicks[1]);
        _f(r.twinTicks[2]);
        _f(r.twinTicks[3]);
        _fu(r.twinL[0]);
        _fu(r.twinL[1]);
        _f(st.ticks[0]);
        _f(st.ticks[1]);
        _f(st.ticks[2]);
        _f(st.ticks[3]);
        _fu(st.liquidity[0]);
        _fu(st.liquidity[1]);
        _appendCredits(r);
        _flushLine();
    }

    function _appendCredits(RefereeLens.Race memory r) internal {
        (uint256 a, uint256 b) = lens.realFees(hid, 0);
        _fu(a);
        _fu(b);
        (a, b) = lens.twinCons(hid, 0);
        _fu(a);
        _fu(b);
        (a, b) = lens.twinTrade(hid, 0);
        _fu(a);
        _fu(b);
        (a, b) = lens.excludedFees(hid, 0);
        _fu(a);
        _fu(b);
        (a, b) = lens.leftOutCredit(hid, 0);
        _fu(a);
        _fu(b);
        _f(r.centre);
    }

    function _settle() internal {
        address v = address(vault);
        (int256 c0,) = lens.series(v);
        uint256 s0 = vault.totalSupply();
        uint256 e0 = vault.balanceOf(v);
        uint256 cardsBefore = lens.cards(v);
        vault.accrue();
        if (lens.cards(v) == cardsBefore) return;
        (int256 c1,) = lens.series(v);
        nCards++;
        _recordCard(c0, c1, s0, vault.totalSupply(), e0, vault.balanceOf(v));
        if (vault.fired() && !vault.parked()) _fire();
    }

    /// A keeper parks a fired vault at once; the fees its ranges held are booked as they are collected.
    function _fire() internal {
        firedAtRace = nCards;
        _snapshotFees();
        vault.fire();
        _bookFees();
        phase = 0;
    }

    function _nearEdge() internal view returns (bool) {
        ScoredVault.Position memory p = vault.position(0);
        if (p.liquidity == 0) return true;
        int24 t = _spotTick();
        if (t < p.tickLower || t >= p.tickUpper) return true;
        return t - p.tickLower <= band || p.tickUpper - t <= band;
    }

    function _commitErr(bytes memory e) internal {
        bytes4 sel;
        if (e.length >= 4) sel = bytes4(e);
        if (sel == RaceLib.AnchorFar.selector) nFar++;
        else if (sel == RaceLib.AnchorYoung.selector) nYoung++;
        else if (sel == RaceLib.RaceOpen.selector) nOpenErr++;
        else nCommitOther++;
    }

    function _maybeCommit() internal {
        if (kind == K_FIXED) {
            if (_now() < lastCommitTs + fixedEvery) return;
        } else if (kind == K_HONEST || kind == K_WASH || kind == K_FLASH || kind == K_GRIEF) {
            if (!_nearEdge()) return;
        }
        vm.prank(CURATOR);
        try vault.commit(-W, W) {
            nCommits++;
            phase = 1;
            lastCommitTs = _now();
        } catch (bytes memory e) {
            _commitErr(e);
        }
    }

    function _uncollected() internal view returns (uint256 f0, uint256 f1) {
        for (uint256 k; k < 2; k++) {
            (uint256 g0, uint256 g1) = _vaultFees(hid, address(vault), k);
            f0 += g0;
            f1 += g1;
        }
    }

    function _snapshotFees() internal {
        (pending0, pending1) = _uncollected();
        uint256 supply = vault.totalSupply();
        pendingDepositor0 = pending0 * aliceShares / supply;
        pendingDepositor1 = pending1 * aliceShares / supply;
    }

    function _bookFees() internal {
        gross0 += pending0;
        gross1 += pending1;
        depositorFees0 += pendingDepositor0;
        depositorFees1 += pendingDepositor1;
    }

    function _collectAll() internal {
        _snapshotFees();
        _bookFees();
    }

    function _tryWindow() internal {
        (bool pending, bool open,, uint256 lapseBlock) = vault.window();
        if (!pending) {
            phase = 0;
            return;
        }
        if (_bn() >= lapseBlock) {
            try vault.lapse() {
                nLapse++;
            } catch {}
            phase = 0;
            return;
        }
        if (!open || kind == K_LAPSE) return;
        VaultPlanner.Move memory m = planner.plan(address(vault));
        if (!m.ok) {
            nRefused++;
            return;
        }
        if (m.bidOnly) nBid++;
        _snapshotFees();
        vm.prank(CURATOR);
        try vault.execute() returns (ScoredVault.ExecOut memory) {
            _bookFees();
            nExec++;
            phase = 0;
            _onExecuted();
        } catch {
            nRefused++;
        }
    }

    function _onExecuted() internal virtual {
        nextAttack = _now() + 1;
    }

    function _advanceTo(uint256 ts) internal {
        if (phase == 1) {
            while (_now() + BS <= ts && phase == 1) {
                _setTime(_now() + BS);
                _tryWindow();
            }
        }
        if (_now() < ts) _setTime(ts);
    }

    function _maybeRecentreOthers() internal {
        int24 t = _spotTick();
        int24 mid = (concLo + concHi) / 2;
        int24 d = t > mid ? t - mid : mid - t;
        if (d < CONC_DRIFT) return;
        _lpd(hkey, concLo, concHi, -int256(uint256(concL)), S_CONC);
        int24 c = _floorSp(t);
        concLo = c - CONC_HALF;
        concHi = c + CONC_HALF;
        _lp(hkey, concLo, concHi, concL, S_CONC);
    }

    function _snapWallet() internal view returns (uint256 w0, uint256 w1) {
        w0 = MockERC20(Currency.unwrap(currency0)).balanceOf(address(this));
        w1 = MockERC20(Currency.unwrap(currency1)).balanceOf(address(this));
    }

    function _attackDelta(uint256 b0, uint256 b1) internal {
        (uint256 a0, uint256 a1) = _snapWallet();
        if (a0 < b0) attackSpend0 += b0 - a0;
        else attackRecv0 += a0 - b0;
        if (a1 < b1) attackSpend1 += b1 - a1;
        else attackRecv1 += a1 - b1;
    }

    function _during(RefereeLens.Race memory r) internal {
        if (kind == K_WASH || kind == K_FLASH) {
            if (_now() < nextAttack) return;
            nextAttack = _now() + attackEvery;
            ScoredVault.Position memory p = vault.position(0);
            if (p.liquidity == 0) return;
            int24 t = _spotTick();
            int24 target;
            if (p.tickUpper > r.twinTicks[1]) target = t + 120 > p.tickUpper - 60 ? p.tickUpper - 60 : t + 120;
            else target = t - 120 < p.tickLower + 60 ? p.tickLower + 60 : t - 120;
            if (target == t || target <= p.tickLower || target >= p.tickUpper) return;
            if (kind == K_WASH) _washOnce(t, target);
            else _flashWash(t, target, p);
            return;
        }
        if (kind == K_GRIEF && griefed != r.start && _now() >= r.start + 12 hours) {
            griefed = r.start;
            _grief(r);
        }
    }

    function _washOnce(int24 t, int24 target) internal {
        (uint160 sNow,,,) = manager.getSlot0(hid);
        (uint256 b0, uint256 b1) = _snapWallet();
        t;
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(target));
        _swTo(hkey, hid, sNow);
        _attackDelta(b0, b1);
        washCount++;
    }

    function _flashWash(int24 t, int24 target, ScoredVault.Position memory p) internal {
        (uint160 sNow,,,) = manager.getSlot0(hid);
        (uint256 b0, uint256 b1) = _snapWallet();
        uint256 shares = vault.totalSupply() * flashLambda;
        _snapshotFees();
        try vault.deposit(shares, type(uint256).max, type(uint256).max) {
            _bookFees();
        } catch {
            nFlashRefused++;
            return;
        }
        uint128 lj = uint128(uint256(p.liquidity) * (flashLambda + 1) * 2);
        int24 lo = _floorSp(t < target ? t : target) - 180;
        int24 hi = _floorSp(t > target ? t : target) + 180;
        _lp(hkey, lo, hi, lj, S_FLASH);
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(target));
        _swTo(hkey, hid, sNow);
        _lpd(hkey, lo, hi, -int256(uint256(lj)), S_FLASH);
        _collectAll();
        vault.withdraw(shares, 0, 0);
        _attackDelta(b0, b1);
        washCount++;
    }

    function _grief(RefereeLens.Race memory r) internal {
        ScoredVault.Position memory p = vault.position(0);
        int24 tlo = r.twinTicks[0];
        int24 thi = r.twinTicks[1];
        if (r.twinL[0] == 0 || thi <= tlo) return;
        int24 regLo;
        int24 regHi;
        if (tlo < p.tickLower) (regLo, regHi) = (tlo, thi < p.tickLower ? thi : p.tickLower);
        else if (thi > p.tickUpper) (regLo, regHi) = (tlo > p.tickUpper ? tlo : p.tickUpper, thi);
        else return;
        if (regHi - regLo < 240) return;
        int24 mid = _floorSp((regLo + regHi) / 2);
        (uint160 sBack,,,) = manager.getSlot0(hid);
        (uint256 b0, uint256 b1) = _snapWallet();
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(mid));
        uint128 lj = flashX * LV;
        _lp(hkey, mid - 120, mid + 120, lj, S_FLASH);
        for (uint256 j; j < griefRounds; j++) {
            _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(mid + 60));
            _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(mid - 60));
        }
        _swTo(hkey, hid, TickMath.getSqrtPriceAtTick(mid));
        _lpd(hkey, mid - 120, mid + 120, -int256(uint256(lj)), S_FLASH);
        _swTo(hkey, hid, sBack);
        _attackDelta(b0, b1);
        washCount++;
    }

    function _afterLeg() internal {
        RefereeLens.Race memory r = _vaultRace();
        if (r.flags & Layout.F_OPEN != 0 && _now() >= r.end) {
            _settle();
            r = _vaultRace();
        }
        if (vault.parked()) return;
        if (phase != 0) {
            _tryWindow();
            return;
        }
        if (kind == K_HOLD) return;
        if (r.flags & Layout.F_OPEN != 0) {
            if (r.start != lastBlockedRace && (kind == K_HONEST || kind == K_WASH || kind == K_FLASH || kind == K_GRIEF) && _nearEdge()) {
                lastBlockedRace = r.start;
                nRaceBlocked++;
            }
            _during(r);
        }
    }

    function _idleBeforeSwap() internal {
        RefereeLens.Race memory r = _vaultRace();
        if (r.flags & Layout.F_OPEN != 0 && _now() >= r.end) {
            _settle();
            r = _vaultRace();
        }
        if (r.flags & Layout.F_OPEN != 0 || vault.parked()) return;
        if (kind == K_ORACLE) _commitOracle();
        else if (kind == K_ORACLE2) _commitOracle2();
        else _maybeCommit();
    }

    uint256 curLeg;
    uint256 oracleLook;

    function _ceilSp(int24 t) internal pure returns (int24) {
        int24 f = _floorSp(t);
        return f == t ? f : f + 60;
    }

    function _oracleOffsets() internal view returns (int24 lo, int24 hi) {
        int24 t = _spotTick();
        int24 mn = t;
        int24 mx = t;
        uint256 horizon = _now() + 1 days + oracleLook;
        for (uint256 j = curLeg; j < nLegs; j++) {
            (uint256 ts, uint160 sq) = _leg(j);
            if (ts > horizon) break;
            int24 tk = TickMath.getTickAtSqrtPrice(sq);
            if (tk < mn) mn = tk;
            if (tk > mx) mx = tk;
        }
        int24 c = _floorSp(t);
        lo = _floorSp(mn - 120) - c;
        hi = _ceilSp(mx + 120) - c;
        if (lo >= 0) lo = -60;
        if (hi <= 0) hi = 60;
        if (hi - lo > 2400) {
            int24 mid = (lo + hi) / 2;
            mid = _floorSp(mid);
            lo = mid - 1200;
            hi = mid + 1200;
            if (lo >= 0) {
                lo = -60;
                hi = lo + 2400;
            }
            if (hi <= 0) {
                hi = 60;
                lo = hi - 2400;
            }
        }
    }

    function _commitOracle2() internal {
        ScoredVault.Position memory p = vault.position(0);
        int24 t = _spotTick();
        int24 mn = t;
        int24 mx = t;
        uint256 horizon = _now() + 1 days + oracleLook;
        for (uint256 j = curLeg; j < nLegs; j++) {
            (uint256 ts, uint160 sq) = _leg(j);
            if (ts > horizon) break;
            int24 tk = TickMath.getTickAtSqrtPrice(sq);
            if (tk < mn) mn = tk;
            if (tk > mx) mx = tk;
        }
        if (p.liquidity != 0 && mn >= p.tickLower + 60 && mx < p.tickUpper - 60) return;
        vm.prank(CURATOR);
        try vault.commit(-W, W) {
            nCommits++;
            phase = 1;
            lastCommitTs = _now();
        } catch (bytes memory e) {
            _commitErr(e);
        }
    }

    function _commitOracle() internal {
        (int24 lo, int24 hi) = _oracleOffsets();
        vm.prank(CURATOR);
        try vault.commit(lo, hi) {
            nCommits++;
            phase = 1;
            lastCommitTs = _now();
        } catch (bytes memory e) {
            _commitErr(e);
        }
    }

    function _trackInRange(uint256 ts) internal {
        if (lastLegTs != 0) {
            uint256 dt = ts - lastLegTs;
            secsTotal += dt;
            ScoredVault.Position memory p = vault.position(0);
            int24 t = _spotTick();
            if (p.liquidity == 0 || t < p.tickLower || t >= p.tickUpper) secsOut += dt;
        }
        lastLegTs = ts;
    }

    function _step(uint256 i) internal {
        curLeg = i;
        (uint256 ts, uint160 sq) = _leg(i);
        _trackInRange(ts);
        _advanceTo(ts);
        if (phase == 1) _tryWindow();
        if (phase == 0 && kind != K_HOLD) _idleBeforeSwap();
        _maybeRecentreOthers();
        _swTo(hkey, hid, sq);
        _afterLeg();
    }

    function test_run() public {
        _load();
        _setup();
        uint256 n = nLegs;
        for (uint256 i; i < n; i++) {
            uint256 fmp;
            assembly {
                fmp := mload(0x40)
            }
            _step(i);
            assembly {
                mstore(0x40, fmp)
            }
        }
        _finish();
    }

    function _finish() internal {
        RefereeLens.Race memory r = _vaultRace();
        if (r.flags & Layout.F_OPEN != 0 && _now() >= r.end) _settle();
        _collectAll();
        (uint160 sp, int24 t,,) = manager.getSlot0(hid);
        uint256 sup = vault.totalSupply();
        uint256 escrow = vault.balanceOf(address(vault));
        uint256 curShares = vault.balanceOf(CURATOR);
        (uint256 e0, uint256 e1) = _expectedExit(aliceShares);
        (uint256 u0, uint256 u1) = _expectedExit(sup);
        (int256 mark, int256 lastCum) = vault.payState();
        (int256 cum, int256 smark) = lens.series(address(vault));
        lineBuf = string.concat("label=", label, ",kind=", vm.toString(kind));
        vm.writeLine(sumPath, lineBuf);
        lineBuf = string.concat("legs=", vm.toString(nLegs), ",t0=", vm.toString(T0), ",tEnd=", vm.toString(_now()));
        vm.writeLine(sumPath, lineBuf);
        _sumKV("sqrtEnd", uint256(sp));
        _sumKVi("tickEnd", t);
        _sumKV("totalSupply", sup);
        _sumKV("escrowShares", escrow);
        _sumKV("curatorShares", curShares);
        _sumKV("curatorSeed", curatorSeed);
        _sumKV("aliceShares", aliceShares);
        _sumKV("aliceOut0", e0);
        _sumKV("aliceOut1", e1);
        _sumKV("aliceIn0", aliceIn0);
        _sumKV("aliceIn1", aliceIn1);
        _sumKV("vaultOut0", u0);
        _sumKV("vaultOut1", u1);
        _sumKV("gross0", gross0);
        _sumKV("gross1", gross1);
        _sumKV("depositorFees0", depositorFees0);
        _sumKV("depositorFees1", depositorFees1);
        _sumFeeGrowth();
        _sumKVi("payMark", mark);
        _sumKVi("payLastCum", lastCum);
        _sumKVi("seriesCum", cum);
        _sumKVi("seriesMark", smark);
        _sumKV("nCards", nCards);
        _sumKV("nCommits", nCommits);
        _sumKV("nAnchorFar", nFar);
        _sumKV("nAnchorYoung", nYoung);
        _sumKV("nRaceOpenErr", nOpenErr);
        _sumKV("nCommitOtherErr", nCommitOther);
        _sumKV("nExec", nExec);
        _sumKV("nRefused", nRefused);
        _sumKV("nLapse", nLapse);
        _sumKV("nBid", nBid);
        _sumKV("attackSpend0", attackSpend0);
        _sumKV("attackSpend1", attackSpend1);
        _sumKV("attackRecv0", attackRecv0);
        _sumKV("attackRecv1", attackRecv1);
        _sumKV("washCount", washCount);
        _sumKV("nFlashRefused", nFlashRefused);
        _sumKV("nRaceBlocked", nRaceBlocked);
        _sumKV("secsOut", secsOut);
        _sumKV("secsTotal", secsTotal);
        _sumKV("gasLeft", gasleft());
        _sumKV("P0", uint256(P0));
        _sumKV("firedAtRace", firedAtRace);
        if (kind != K_ORACLE) assertEq(firedAtRace, 0, "only the tightest-range foresight curator is ever fired here");
    }

    function _sumFeeGrowth() internal {
        (uint256 g0, uint256 g1) = manager.getFeeGrowthGlobals(hid);
        _sumKV("feeGrowth0Start", feeGrowth0Start);
        _sumKV("feeGrowth1Start", feeGrowth1Start);
        _sumKV("feeGrowth0End", g0);
        _sumKV("feeGrowth1End", g1);
    }

    function _sumKV(string memory k, uint256 v) internal {
        vm.writeLine(sumPath, string.concat(k, "=", vm.toString(v)));
    }

    function _sumKVi(string memory k, int256 v) internal {
        vm.writeLine(sumPath, string.concat(k, "=", vm.toString(v)));
    }
}
