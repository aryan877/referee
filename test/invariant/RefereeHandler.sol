// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {RefereeHook} from "../../src/core/RefereeHook.sol";
import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {ScoredVault} from "../../src/vault/ScoredVault.sol";
import {Layout} from "../../src/core/libraries/Layout.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {MockArrakisModule} from "../mocks/MockArrakisModule.sol";
import {PositionAdapter} from "../../src/periphery/PositionAdapter.sol";
import {PositionLP, IRefereeEnrol} from "../../script/PositionLP.sol";

interface ITransfer721 {
    function transferFrom(address from, address to, uint256 id) external;
}

contract RefereeHandler is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    address constant ALICE = address(0xA11CE);
    address constant BOB = address(0xB0B);
    address constant CURATOR = address(0xC0FFEE);
    uint256 constant Q128 = 1 << 128;

    IPoolManager public immutable pm;
    RefereeHook public immutable hook;
    RefereeLens public immutable lens;
    ScoredVault public immutable vault;
    PoolSwapTest public immutable router;
    MockArrakisModule public immutable module;
    MockArrakisModule public immutable module2;
    PoolKey internal key;
    PoolId public id;

    uint256 public hookSwapReverts;
    uint256 public swapChangedRaces;
    uint256 public exitMismatch;
    uint256 public exitReverted;
    uint256 public withdrawTouchedHook;
    uint256 public cardRewritten;
    uint256 public markDecreased;
    uint256 public flaggedGain;
    uint256 public lastCapFraction;
    uint256 public payAboveFees;
    uint256 public frozenCreditMoved;
    int256 public netPay;
    uint256 public gainAboveFiveFees;
    uint256 public fractionOutOfBounds;
    uint256 public depositTouchedHook;
    uint256 public snapshotMoved;
    uint256 public executeMovedTokens;
    uint256 public escrowMismatch;
    uint256 public mintAboveCap;
    uint256 public burnMoved;
    uint256 public commitInARace;
    uint256 public lapseBlockOff;
    uint256 public outsideMovedVault;
    uint256 public outsideWins;
    PositionLP public book;
    PositionAdapter public positions;
    address public posm;
    address public bookOwner;
    uint256 internal preSupply;
    mapping(bytes32 => uint256) public calls;

    mapping(address => bytes32[]) internal cardHash;
    mapping(address => int256) internal lastMark;
    uint256[3] internal frozenStart;
    bytes32[3] internal frozenHash;
    uint256[4] internal preLanes;
    uint256 internal preSnap;
    uint256 internal preLive;
    uint256 internal preExecuted;

    constructor(
        IPoolManager pm_,
        RefereeHook hook_,
        RefereeLens lens_,
        ScoredVault vault_,
        PoolSwapTest router_,
        MockArrakisModule m1,
        MockArrakisModule m2,
        PoolKey memory k
    ) {
        (pm, hook, lens, vault, router, module, module2, key) = (pm_, hook_, lens_, vault_, router_, m1, m2, k);
        id = k.toId();
        MockERC20(Currency.unwrap(k.currency0)).approve(address(router_), type(uint256).max);
        MockERC20(Currency.unwrap(k.currency1)).approve(address(router_), type(uint256).max);
    }

    function setBook(PositionLP lp, PositionAdapter a, address pm_) external {
        (book, positions, posm, bookOwner) = (lp, a, pm_, lp.owner());
    }

    function _vaultHash() internal view returns (bytes32) {
        bytes memory t = abi.encode(
            vault.totalSupply(),
            vault.balanceOf(address(vault)),
            vault.balanceOf(CURATOR),
            vault.balanceOf(ALICE),
            vault.balanceOf(BOB),
            vault.idle0(),
            vault.idle1(),
            lens.cards(address(vault))
        );
        (int256 pm1, int256 pl) = vault.payState();
        (int256 cum, int256 mk) = lens.series(address(vault));
        t = abi.encode(t, pm1, pl, cum, mk, vault.position(0), vault.position(1), vault.drawdown());
        t = abi.encode(t, vault.payKept(), vault.capacity());
        for (uint256 i; i < 14; i++) {
            (uint256 sh, uint256 fr, uint256 last, uint256 wk) = vault.tranche(i);
            t = abi.encode(t, sh, fr, last, wk);
        }
        return keccak256(t);
    }

    modifier outside() {
        bytes32 h = _vaultHash();
        _;
        if (_vaultHash() != h) outsideMovedVault++;
    }

    modifier act(bytes32 name) {
        calls[name]++;
        _pre();
        vm.recordLogs();
        _;
        _checkStep();
        if (lens.header(id).lapseArmed && lens.header(id).lapseBlock != uint256(vault.commitment().at) + 231) {
            lapseBlockOff++;
        }
    }

    function _pre() internal {
        (preLanes[0], preLanes[1]) = lens.realFees(id, 0);
        (preLanes[2], preLanes[3]) = lens.excludedFees(id, 0);
        (preSnap, preLive) = _snapWords();
        preExecuted = calls["executed"];
        preSupply = vault.totalSupply();
    }

    function _snapWords() internal view returns (uint256 a, uint256 b) {
        bytes32[] memory s = new bytes32[](2);
        uint256 sb = Layout.seatSlot(Layout.poolSlot(PoolId.unwrap(id)), 0);
        s[0] = bytes32(sb + Layout.SEAT_POSITIONS_WORD);
        s[1] = bytes32(sb + Layout.SEAT_LIQUIDITY_WORD);
        bytes32[] memory v = hook.extsload(s);
        return (uint256(v[0]), uint256(v[1]));
    }

    function _step(uint256 dt) internal {
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + 1 + dt);
    }

    function _blocks(uint256 n) internal {
        vm.roll(vm.getBlockNumber() + n);
        vm.warp(vm.getBlockTimestamp() + 2 * n);
    }

    function _tickNow() internal view returns (int24 t) {
        (, t,,) = pm.getSlot0(id);
    }

    function _fromHook(bytes memory err) internal view returns (bool) {
        if (err.length < 4 || bytes4(err) != CustomRevert.WrappedError.selector) return false;
        bytes memory body = new bytes(err.length - 4);
        for (uint256 i; i < body.length; i++) {
            body[i] = err[i + 4];
        }
        (address target,,,) = abi.decode(body, (address, bytes4, bytes, bytes));
        return target == address(hook);
    }

    function _lapseDue() internal view returns (bool) {
        RefereeLens.Header memory h = lens.header(id);
        return h.lapseArmed && vm.getBlockNumber() >= h.lapseBlock && h.observedBlock != vm.getBlockNumber();
    }

    function _raceSet(bool skip0) internal view returns (uint256[6] memory r) {
        for (uint256 i = skip0 ? 1 : 0; i < 3; i++) {
            RefereeLens.Race memory x = lens.race(id, i);
            r[2 * i] = x.flags & (Layout.F_OPEN | Layout.F_CLOSED);
            r[2 * i + 1] = x.start;
        }
    }

    function swap(uint256 seed) external act("swap") {
        _step(seed % 120);
        int24 t = _tickNow();
        bool z = (seed >> 8) % 2 == 0;
        if (t > 1500) z = true;
        if (t < -1500) z = false;
        int256 amt = -int256(1e15 + (seed >> 16) % ((seed >> 12) % 8 == 0 ? 2e18 : 2e17));
        bool skip0 = _lapseDue();
        uint256[6] memory before = _raceSet(skip0);
        try router.swap(
            key,
            SwapParams(z, amt, z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        ) {} catch (bytes memory err) {
            if (_fromHook(err)) hookSwapReverts++;
        }
        uint256[6] memory afterSwap = _raceSet(skip0);
        for (uint256 i; i < 6; i++) {
            if (before[i] != afterSwap[i]) swapChangedRaces++;
        }
    }

    function flash(uint256 seed) external act("flash") {
        _step(seed % 60);
        uint256 sh = 1e15 + (seed >> 8) % (vault.totalSupply() * 100);
        _logs();
        vm.startPrank(ALICE);
        try vault.deposit(sh, type(uint256).max, type(uint256).max) {
            vault.withdraw(sh, 0, 0);
        } catch {}
        vm.stopPrank();
    }

    function selfSwap(uint256 seed) external act("selfSwap") {
        _step(seed % 60);
        bool z = _tickNow() > 0;
        bool skip0 = _lapseDue();
        uint256[6] memory before = _raceSet(skip0);
        try module.swapSelf(z, -int256(1e14 + (seed >> 8) % 1e17)) {}
        catch (bytes memory err) {
            if (_fromHook(err)) hookSwapReverts++;
        }
        uint256[6] memory afterSwap = _raceSet(skip0);
        for (uint256 i; i < 6; i++) {
            if (before[i] != afterSwap[i]) swapChangedRaces++;
        }
    }

    function deposit(uint256 seed) external act("deposit") {
        _step(seed % 60);
        if (vault.totalSupply() > 40e18) return;
        address a = (seed >> 8) % 2 == 0 ? ALICE : BOB;
        RefereeLens.Race memory r = lens.race(id, 0);
        bool due = r.flags & Layout.F_OPEN != 0 && vm.getBlockTimestamp() >= r.end;
        vm.startStateDiffRecording();
        _logs();
        vm.prank(a);
        try vault.deposit(1e15 + (seed >> 16) % 3e18, type(uint256).max, type(uint256).max) {}
        catch {
            vm.getRecordedLogs();
        }
        Vm.AccountAccess[] memory acc = vm.stopAndReturnStateDiff();
        if (due) return;
        for (uint256 i; i < acc.length; i++) {
            for (uint256 j; j < acc[i].storageAccesses.length; j++) {
                Vm.StorageAccess memory x = acc[i].storageAccesses[j];
                if (x.account == address(hook) && x.isWrite) depositTouchedHook++;
            }
        }
    }

    function withdraw(uint256 seed) external act("withdraw") {
        _step(seed % 60);
        address[3] memory who = [ALICE, BOB, CURATOR];
        address a = who[(seed >> 8) % 3];
        uint256 b = vault.balanceOf(a);
        if (b == 0) return;
        uint256 sh = 1 + (seed >> 16) % b;
        RefereeLens.Race memory r = lens.race(id, 0);
        bool due = r.flags & Layout.F_OPEN != 0 && vm.getBlockTimestamp() >= r.end;
        _checkStep();
        uint256 snap = vm.snapshotState();
        try vault.accrue() {} catch {}
        if (vault.balanceOf(a) < sh) sh = vault.balanceOf(a);
        (uint256 e0, uint256 e1) = _expectedExit(sh);
        vm.revertToStateAndDelete(snap);
        vm.getRecordedLogs();
        vm.recordLogs();
        if (sh == 0) return;
        vm.startStateDiffRecording();
        _logs();
        vm.prank(a);
        try vault.withdraw(sh, 0, 0) returns (uint256 o0, uint256 o1) {
            if (o0 != e0 || o1 != e1) exitMismatch++;
        } catch {
            vm.getRecordedLogs();
            exitReverted++;
        }
        Vm.AccountAccess[] memory acc = vm.stopAndReturnStateDiff();
        if (due) return;
        for (uint256 i; i < acc.length; i++) {
            for (uint256 j; j < acc[i].storageAccesses.length; j++) {
                Vm.StorageAccess memory x = acc[i].storageAccesses[j];
                if (x.account == address(hook) && x.isWrite) withdrawTouchedHook++;
            }
        }
    }

    function _running() internal view returns (bool) {
        RefereeLens.Race memory r = lens.race(id, 0);
        return r.flags & Layout.F_OPEN != 0 && vm.getBlockTimestamp() < r.end;
    }

    function commit(uint256 seed) external act("commit") {
        _step(seed % 60);
        bool running = _running();
        uint256 at = vault.commitment().at;
        _logs();
        vm.prank(CURATOR);
        if (seed % 7 == 0) {
            try vault.commitFullRange() {}
            catch {
                vm.getRecordedLogs();
            }
        } else {
            bool narrow = (seed >> 24) % 3 != 0;
            int24 lo =
                narrow ? -int24(int256(60 + 60 * ((seed >> 8) % 3))) : -int24(int256(600 + 60 * ((seed >> 8) % 11)));
            int24 hi =
                narrow ? int24(int256(60 + 60 * ((seed >> 16) % 3))) : int24(int256(600 + 60 * ((seed >> 16) % 11)));
            try vault.commit(lo, hi) {}
            catch {
                vm.getRecordedLogs();
            }
        }
        if (running && vault.commitment().at != at) commitInARace++;
    }

    function _loss() internal {
        uint256 s = Layout.seriesSlot(address(vault));
        uint256 v = uint256(vm.load(address(hook), bytes32(s)));
        int256 cum = int120(uint120(v));
        vm.store(address(hook), bytes32(s), bytes32((v >> 120 << 120) | uint256(uint120(int120(cum - 1e16)))));
    }

    function _burnIn(uint256 esc, uint256 whale, uint256 out) internal returns (uint256) {
        if (whale != 0) {
            vm.prank(ALICE);
            try vault.deposit(whale, type(uint256).max, type(uint256).max) {} catch {}
        }
        if (out != 0) {
            vm.prank(CURATOR);
            try vault.withdraw(out, 0, 0) {} catch {}
        }
        _loss();
        try vault.accrue() {} catch {}
        return esc - vault.balanceOf(address(vault));
    }

    function _quiet() internal view returns (bool) {
        RefereeLens.Race memory r = lens.race(id, 0);
        (, int256 last) = vault.payState();
        (int256 cum,) = lens.series(address(vault));
        return last == cum && (r.flags & Layout.F_OPEN == 0 || vm.getBlockTimestamp() < r.end);
    }

    function clawTwin(uint256 seed) external act("clawTwin") {
        uint256 esc = vault.balanceOf(address(vault));
        if (esc == 0 || !_quiet()) return;
        uint256 whale = 1e18 + seed % (100 * vault.totalSupply());
        uint256 out = vault.balanceOf(CURATOR) * ((seed >> 128) % 7) / 8;
        uint256 snap = vm.snapshotState();
        uint256 a = _burnIn(esc, 0, 0);
        vm.revertToStateAndDelete(snap);
        snap = vm.snapshotState();
        uint256 b = _burnIn(esc, whale, out);
        vm.revertToStateAndDelete(snap);
        vm.getRecordedLogs();
        if (a != b) burnMoved++;
        if (a != 0) calls["burned"]++;
    }

    function execute(uint256 seed) external act("execute") {
        if (vault.commitment().state != 1) return;
        for (uint256 i; i < 16; i++) {
            (, bool open,, uint256 lapseBlock) = vault.window();
            if (open || vm.getBlockNumber() >= lapseBlock) break;
            _blocks(i == 0 ? 10 : 15);
        }
        seed;
        uint256 a0 = MockERC20(Currency.unwrap(key.currency0)).balanceOf(CURATOR);
        uint256 a1 = MockERC20(Currency.unwrap(key.currency1)).balanceOf(CURATOR);
        vm.prank(CURATOR);
        try vault.execute() {
            calls["executed"]++;
        } catch {}
        if (MockERC20(Currency.unwrap(key.currency0)).balanceOf(CURATOR) != a0) executeMovedTokens++;
        if (MockERC20(Currency.unwrap(key.currency1)).balanceOf(CURATOR) != a1) executeMovedTokens++;
    }

    function winRace(uint256 seed) external act("winRace") {
        if (lens.race(id, 0).flags & Layout.F_OPEN != 0 || vault.commitment().state != 0) return;
        _step(seed % 60);
        _logs();
        vm.prank(CURATOR);
        try vault.commit(-120, 120) {}
        catch {
            vm.getRecordedLogs();
            return;
        }
        for (uint256 i; i < 16; i++) {
            (, bool open,,) = vault.window();
            if (open) break;
            _blocks(i == 0 ? 10 : 15);
        }
        vm.prank(CURATOR);
        try vault.execute() {
            calls["executed"]++;
        } catch {
            return;
        }
        RefereeLens.Race memory r = lens.race(id, 0);
        for (uint256 i; i < 8; i++) {
            vm.roll(vm.getBlockNumber() + 1);
            vm.warp(vm.getBlockTimestamp() + (r.end - r.start) / 8);
            bool z = i % 2 == 0;
            try router.swap(
                key,
                SwapParams(
                    z,
                    -int256(1e15 + (seed >> (8 + i)) % 1e16),
                    z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                ),
                PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
                ""
            ) {} catch (bytes memory err) {
                if (_fromHook(err)) hookSwapReverts++;
            }
        }
        _checkStep();
        _pre();
        vm.recordLogs();
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(r.end + 1);
        _logs();
        try vault.accrue() {}
        catch {
            vm.getRecordedLogs();
        }
    }

    function redraw(uint256 seed) external act("redraw") {
        if (vault.commitment().state != 1) return;
        for (uint256 i; i < 16; i++) {
            (, bool open,, uint256 lb) = vault.window();
            if (open || vm.getBlockNumber() >= lb) break;
            _blocks(i == 0 ? 10 : 15);
        }
        (, bool isOpen, uint256 n,) = vault.window();
        if (isOpen && seed % 3 != 0) _pushTheWindow(seed, n);
        _blocks(31 + (seed >> 16) % 3);
        try vault.redraw() {
            calls["redrawn"]++;
        } catch {}
    }

    function _pushTheWindow(uint256 seed, uint256 n) internal {
        uint160 ref = vault.planner().openPrice(address(hook), id, n);
        uint256 pips = uint256(key.fee) + 1 + (seed >> 8) % 3000;
        uint160 target = (seed >> 4) % 2 == 0
            ? uint160(FullMath.mulDiv(ref, 2e6 + pips, 2e6))
            : uint160(FullMath.mulDivRoundingUp(ref, 2e6, 2e6 + pips));
        (uint160 now_,,,) = pm.getSlot0(id);
        if (target == now_) return;
        try router.swap(
            key,
            SwapParams(target < now_, -1e30, target),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        ) {} catch (bytes memory err) {
            if (_fromHook(err)) hookSwapReverts++;
        }
    }

    function lapse() external act("lapse") {
        ScoredVault.Commit memory w = vault.commitment();
        if (w.state == 0) return;
        uint256 lb = uint256(w.at) + 231;
        if (vm.getBlockNumber() < lb) _blocks(lb - vm.getBlockNumber());
        try vault.lapse() {
            calls["lapsed"]++;
        } catch {}
    }

    function settle(uint256 seed) external act("settle") {
        _step(seed % 600);
        if ((seed >> 4) % 2 == 0) {
            uint256 last;
            for (uint256 i; i < 3; i++) {
                RefereeLens.Race memory r = lens.race(id, i);
                if (r.flags & Layout.F_OPEN != 0 && r.end > last) last = r.end;
            }
            if (last >= vm.getBlockTimestamp()) vm.warp(last + 1);
        }
        uint256 k = seed % 4;
        if (k == 0) {
            _logs();
            try vault.accrue() {}
            catch {
                vm.getRecordedLogs();
            }
        } else if (k == 1) {
            _logs();
            try vault.releasePay() {}
            catch {
                vm.getRecordedLogs();
            }
        } else {
            try hook.settle(k == 2 ? address(vault) : address(module)) {} catch {}
        }
    }

    function warp(uint256 seed) external act("warp") {
        vm.roll(vm.getBlockNumber() + 1 + (seed >> 8) % 5);
        vm.warp(vm.getBlockTimestamp() + 1 hours + seed % 2 days);
    }

    function moduleMove(uint256 seed) external act("moduleMove") outside {
        _step(seed % 60);
        MockArrakisModule m =
            (seed % 4 == 0 && PoolId.unwrap(lens.poolOf(address(module2))) == PoolId.unwrap(id)) ? module2 : module;
        MockArrakisModule.Range[] memory r = new MockArrakisModule.Range[](2);
        uint128[] memory l = new uint128[](2);
        if ((seed >> 4) % 5 == 0) {
            MockArrakisModule.Range[] memory cur = m.getRanges();
            if (cur.length == 2) {
                r = cur;
                uint256 f = 2 + (seed >> 8) % 5;
                for (uint256 k; k < 2; k++) {
                    (uint128 have,,) = pm.getPositionInfo(id, address(m), cur[k].tickLower, cur[k].tickUpper, 0);
                    l[k] = uint128(uint256(have) * f / 4);
                }
            }
        }
        if (l[0] == 0 || l[1] == 0) {
            int24 c = int24(int256(((seed >> 8) % 21) * 60)) - 600;
            int24 w = int24(int256(600 + ((seed >> 16) % 4) * 300));
            r[0] = MockArrakisModule.Range(c - w, c + w);
            r[1] = MockArrakisModule.Range(c - 300, c + 300);
            l[0] = uint128(4e18 + (seed >> 24) % 8e18);
            l[1] = uint128(2e18 + (seed >> 32) % 4e18);
        }
        m.place(r, l);
        if ((seed >> 40) % 4 != 0) {
            try hook.sync(address(m)) {} catch {}
        }
    }

    function sync(uint256 seed) external act("sync") {
        _step(seed % 60);
        address[3] memory o = [address(vault), address(module), address(module2)];
        try hook.sync(o[seed % 3]) {} catch {}
    }

    function bookMove(uint256 seed) external act("bookMove") outside {
        _step(seed % 60);
        (uint256 first,) = positions.book(bookOwner);
        int24 c = (_tickNow() / 60) * 60;
        int24 w = int24(int256(120 + ((seed >> 8) % 8) * 120));
        uint128 l = uint128(1e18 + (seed >> 16) % 8e18);
        vm.startPrank(bookOwner);
        if (first == 0) book.mint(key, c - w, c + w, l);
        else book.move(key, first, c - w, c + w, l);
        vm.stopPrank();
    }

    function bookSync(uint256 seed) external act("bookSync") outside {
        _step(1 + seed % 60);
        try hook.sync(bookOwner) {} catch {}
        try hook.settle(bookOwner) {} catch {}
        uint256 n = lens.cards(bookOwner);
        if (n != 0 && lens.card(bookOwner, n - 1).verdict == Layout.WIN) outsideWins++;
    }

    function bookEnrol(uint256 seed) external act("bookEnrol") outside {
        _step(1 + seed % 60);
        vm.prank(bookOwner);
        try book.enrol(IRefereeEnrol(address(hook)), key) {
            calls["bookEnrolled"]++;
        } catch {}
    }

    function bookTransfer(uint256 seed) external act("bookTransfer") outside {
        _step(seed % 60);
        (uint256 first,) = positions.book(bookOwner);
        if (first == 0) return;
        vm.prank(bookOwner);
        ITransfer721(posm).transferFrom(bookOwner, address(uint160(0xB00C + seed % 3)), first);
        try hook.evict(bookOwner) {} catch {}
    }

    function enrol(uint256 seed) external act("enrol") outside {
        _step(seed % 60);
        if (module2.getRanges().length == 0) {
            MockArrakisModule.Range[] memory r = new MockArrakisModule.Range[](2);
            r[0] = MockArrakisModule.Range(-1800, 1800);
            r[1] = MockArrakisModule.Range(-600, 600);
            uint128[] memory l = new uint128[](2);
            l[0] = 6e18;
            l[1] = 3e18;
            module2.place(r, l);
        }
        try hook.enrol(key, address(module2)) {
            calls["enrolled"]++;
        } catch {}
    }

    function _expectedExit(uint256 shares) internal view returns (uint256 e0, uint256 e1) {
        uint256 s = vault.totalSupply();
        (uint160 sp,,,) = pm.getSlot0(id);
        uint256 f0 = vault.idle0();
        uint256 f1 = vault.idle1();
        for (uint256 k; k < 2; k++) {
            ScoredVault.Position memory p = vault.position(k);
            if (p.liquidity == 0) continue;
            (uint256 a0, uint256 a1) =
                RangeMath.amountsInRange(sp, p.tickLower, p.tickUpper, uint128(FullMath.mulDiv(p.liquidity, shares, s)));
            (uint128 l, uint256 g0, uint256 g1) =
                pm.getPositionInfo(id, address(vault), p.tickLower, p.tickUpper, bytes32(k));
            (uint256 i0, uint256 i1) = pm.getFeeGrowthInside(id, p.tickLower, p.tickUpper);
            unchecked {
                f0 += FullMath.mulDiv(i0 - g0, l, Q128);
                f1 += FullMath.mulDiv(i1 - g1, l, Q128);
            }
            e0 += a0;
            e1 += a1;
        }
        e0 += FullMath.mulDiv(f0, shares, s);
        e1 += FullMath.mulDiv(f1, shares, s);
    }

    function _checkStep() internal {
        _logs();
        address[4] memory owners = [address(vault), address(module), address(module2), CURATOR];
        for (uint256 j; j < 3; j++) {
            _cards(owners[j]);
        }
        for (uint256 j; j < 4; j++) {
            (int256 cum, int256 mk) = lens.series(owners[j]);
            if (mk < lastMark[owners[j]] || mk < cum) markDecreased++;
            lastMark[owners[j]] = mk;
        }
        _frozen();
        (uint256 a, uint256 b) = _snapWords();
        if ((a != preSnap || b != preLive) && calls["executed"] == preExecuted) snapshotMoved++;
        uint256 esc;
        for (uint256 i; i < 14; i++) {
            (uint256 sh,,,) = vault.tranche(i);
            esc += sh;
        }
        if (esc != vault.balanceOf(address(vault))) escrowMismatch++;
    }

    function _bounds(int256 x) internal {
        if (x > 1e18 || x < -1e18) fractionOutOfBounds++;
    }

    function _closedGain(int256 delta) internal {
        uint160 p = TickMath.getSqrtPriceAtTick(lens.race(id, 0).centre);
        uint256 fiveFees = RangeMath.valueInToken1(5 * (preLanes[0] - preLanes[2]), 5 * (preLanes[1] - preLanes[3]), p);
        (uint256 a, uint256 b) = _snapWords();
        uint256 idle = uint256(
            hook.extsload(bytes32(Layout.seatSlot(Layout.poolSlot(PoolId.unwrap(id)), 0) + Layout.SEAT_IDLE_WORD))
        );
        uint256 d = RangeMath.valueAt(
            p,
            uint96(a),
            b,
            lens.seat(id, 0).nPos,
            uint128(idle) + preLanes[0] - preLanes[2],
            (idle >> 128) + preLanes[1] - preLanes[3]
        );
        lastCapFraction = FullMath.mulDiv(fiveFees, 1e18, d);
        if (uint256(delta) > lastCapFraction + 1) gainAboveFiveFees++;
    }

    function _logs() internal {
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; i++) {
            Vm.Log memory g = logs[i];
            if (g.topics.length == 0) continue;
            bytes32 t = g.topics[0];
            if (g.emitter == address(vault) && t == ScoredVault.PayAccrued.selector) {
                (uint256 v, uint256 sh) = abi.decode(g.data, (uint256, uint256));
                netPay += int256(v);
                if (v > lastCapFraction / 5 + 1) payAboveFees++;
                if (sh * 100 > preSupply) mintAboveCap++;
            } else if (g.emitter == address(vault) && t == ScoredVault.PayClawedBack.selector) {
                (uint256 v,) = abi.decode(g.data, (uint256, uint256));
                netPay -= int256(v);
            } else if (g.emitter == address(hook) && t == RefereeHook.RaceClosed.selector) {
                _closed(g.data);
            } else if (g.emitter == address(hook) && t == RefereeHook.RaceOpened.selector) {
                calls["raceOpened"]++;
            }
        }
    }

    function _closed(bytes memory data) internal {
        calls["raceClosed"]++;
        (uint256 seat, uint256 verdict, uint256 flags, int256 trade, int256 cons, int256 delta) =
            abi.decode(data, (uint256, uint256, uint256, int256, int256, int256));
        _bounds(trade);
        _bounds(cons);
        _bounds(delta);
        if (seat == 0 && delta > 0) {
            _closedGain(delta);
            calls["gain"]++;
        }
        bool clean = verdict == Layout.WIN && flags & Layout.GAIN_BLOCKING_FLAGS == 0;
        if (delta > 0 && (!clean || delta > cons)) flaggedGain++;
        if (delta < 0 && delta != cons) flaggedGain++;
        if (flags & Layout.F_VOID != 0 && (delta != 0 || verdict != Layout.NO_CALL)) flaggedGain++;
        if (clean) calls["cleanWin"]++;
        if (flags & Layout.GAIN_BLOCKING_FLAGS != 0) calls["flagged"]++;
    }

    function _cards(address o) internal {
        uint256 n = lens.cards(o);
        bytes32[] storage h = cardHash[o];
        if (n < h.length) cardRewritten++;
        for (uint256 i; i < n; i++) {
            bytes32 x = keccak256(abi.encode(lens.card(o, i)));
            if (i < h.length) {
                if (x != h[i]) cardRewritten++;
            } else {
                h.push(x);
            }
        }
    }

    function _frozen() internal {
        for (uint256 i; i < 3; i++) {
            RefereeLens.Race memory r = lens.race(id, i);
            if (r.flags & (Layout.F_OPEN | Layout.F_FROZEN) != (Layout.F_OPEN | Layout.F_FROZEN)) continue;
            (uint256 a, uint256 b) = lens.twinTrade(id, i);
            (uint256 c, uint256 d) = lens.twinCons(id, i);
            (uint256 e, uint256 f) = lens.realFees(id, i);
            (uint256 g, uint256 k) = lens.leftOutCredit(id, i);
            bytes32 x = keccak256(abi.encode(a, b, c, d, e, f, g, k, r.twinL));
            if (frozenStart[i] == r.start) {
                if (frozenHash[i] != x) frozenCreditMoved++;
            } else {
                (frozenStart[i], frozenHash[i]) = (r.start, x);
            }
        }
    }
}
