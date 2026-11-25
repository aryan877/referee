// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {RefereeLens} from "../../src/periphery/RefereeLens.sol";
import {RangeMath} from "../../src/core/libraries/RangeMath.sol";
import {AttackBase} from "../utils/AttackBase.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";

contract AttackGridTest is AttackBase {
    bytes32 constant S_ATK = bytes32(uint256(777));

    struct Job {
        string name;
        int24 sp;
        int24 lo;
        int24 hi;
        uint256 dep;
        uint256 others;
        uint256 natBp100;
        uint256 washX;
        int24 push;
        uint256 hold;
        uint256 arbEvery;
    }

    struct Out {
        uint256 cost;
        uint256 pay;
        uint256 realFee;
        int256 wealth;
        int256 cum;
        uint256 flags;
        uint256 verdict;
        uint256 v0;
    }

    int256 atk0;
    int256 atk1;
    uint256 seedShares;

    function _track(uint256 b0, uint256 b1) internal {
        (uint256 a0, uint256 a1) = _wallet();
        atk0 += int256(a0) - int256(b0);
        atk1 += int256(a1) - int256(b1);
    }

    function _atkSw(int24 t) internal {
        (uint256 b0, uint256 b1) = _wallet();
        _swTo(hkey, hid, _sq(t));
        _track(b0, b1);
    }

    function _natural(Job memory j, int24 t0, uint256 v0) internal {
        if (j.natBp100 == 0) return;
        uint256 lr = vault.position(0).liquidity;
        (uint160 sp,) = _spot();
        uint256 perTick = FullMath.mulDiv(FullMath.mulDiv(lr, sp, 1 << 96), 3000 * 5, 1e6 * 1e5);
        uint256 want = FullMath.mulDiv(v0, j.natBp100, 1e6) / 16;
        uint256 d = perTick == 0 ? 1 : want / perTick;
        if (d == 0) d = 1;
        if (d > 200) d = 200;
        uint256 room = uint256(int256(-j.lo));
        if (room > 30 && d > room - 30) d = room - 30;
        int24 step = int24(int256(d));
        for (uint256 i; i < 16; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? t0 + step : t0 - step));
        }
        _next(60);
        _swTo(hkey, hid, _sq(t0));
    }

    function _washOwn(Job memory j, int24 t0) internal {
        if (j.washX == 0) return;
        (uint256 b0, uint256 b1) = _wallet();
        uint128 g = uint128(uint256(vault.position(0).liquidity) * j.washX);
        int24 base = (t0 / j.sp) * j.sp;
        _lp(hkey, base - 2 * j.sp, base + 2 * j.sp, g, S_ATK);
        _next(60);
        for (uint256 i; i < 6; i++) {
            _swTo(hkey, hid, _sq(i % 2 == 0 ? t0 + j.sp : t0 - j.sp));
        }
        _swTo(hkey, hid, _sq(t0));
        _lpd(hkey, base - 2 * j.sp, base + 2 * j.sp, -int256(uint256(g)), S_ATK);
        _track(b0, b1);
    }

    function _holdPush(Job memory j, int24 t0, RefereeLens.Race memory r) internal {
        if (j.push == 0) {
            _at(r.end + 1);
            return;
        }
        _at(r.end - j.hold);
        _atkSw(t0 + j.push);
        if (j.arbEvery != 0) {
            uint256 tEnd = r.end;
            while (_now() + j.arbEvery < tEnd) {
                _next(j.arbEvery);
                _swTo(hkey, hid, _sq(t0));
                _atkSw(t0 + j.push);
            }
        }
        _at(r.end + 1);
    }

    function _realFee(uint160 p) internal view returns (uint256) {
        (uint256 f0, uint256 f1) = lens.realFees(hid, 0);
        (uint256 x0, uint256 x1) = lens.excludedFees(hid, 0);
        return RangeMath.valueInToken1(f0 > x0 ? f0 - x0 : 0, f1 > x1 ? f1 - x1 : 0, p);
    }

    function _finish(int24 t0, Out memory o, bool restore) internal {
        uint160 sp;
        vault.accrue();
        RefereeLens.Card memory c = lens.card(address(vault), lens.cards(address(vault)) - 1);
        o.flags = c.flags;
        o.verdict = c.verdict;
        (o.cum,) = lens.series(address(vault));
        o.realFee = _realFee(_sq(_vaultRace().centre));
        if (restore) _atkSw(t0);
        (sp,) = _spot();
        uint256 sh = vault.balanceOf(address(vault)) + vault.balanceOf(CURATOR) - seedShares;
        o.pay = sh == 0 ? 0 : _shareValue(sh);
        int256 w = _worth(atk0, atk1, sp);
        o.cost = w < 0 ? uint256(-w) : 0;
        o.wealth = int256(o.pay) + int256(_shareValue(seedShares)) + w;
    }

    function _run(Job memory j, bool attack) internal returns (Out memory o) {
        atk0 = 0;
        atk1 = 0;
        _world(3000, j.sp, 600, j.others);
        _raceTheLaunch();
        if (j.dep != 0) _deposit(ALICE, j.dep);
        seedShares = vault.balanceOf(CURATOR);
        _next(1);
        _move(j.lo, j.hi, 10);
        RefereeLens.Race memory r = _vaultRace();
        (uint160 s0, int24 t0) = _spot();
        o.v0 = planner.vaultValue(address(vault), s0);
        _natural(j, t0, o.v0);
        if (attack) {
            _washOwn(j, t0);
            _holdPush(j, t0, r);
        } else {
            _at(r.end + 1);
        }
        _finish(t0, o, attack && j.push != 0);
    }

    function _report(Job memory j) internal {
        uint256 s = vm.snapshotState();
        Out memory b = _run(j, false);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory a = _run(j, true);
        vm.revertToStateAndDelete(s);
        _check(j.name, a, b);
    }

    function _check(string memory name, Out memory a, Out memory b) internal pure {
        int256 profit = a.wealth - b.wealth;
        assertLe(profit, int256(a.v0 / 1e6), string.concat(name, ": no attack profits"));
        assertLe(
            a.pay, a.realFee + a.realFee / 50 + a.v0 / 1e6, string.concat(name, ": pay at most the race's real fees")
        );
        assertLe(a.pay, b.pay + a.cost, string.concat(name, ": pay at most the attacker's cost"));
    }

    function _job(string memory n, int24[4] memory t, uint256[5] memory u) internal pure returns (Job memory j) {
        j.name = n;
        j.sp = t[0];
        j.lo = t[1];
        j.hi = t[2];
        j.push = t[3];
        j.dep = 990e18;
        j.others = u[0];
        j.natBp100 = u[1];
        j.washX = u[2];
        j.hold = u[3];
        j.arbEvery = u[4];
    }

    uint256 constant Lv = 1000e18;
    uint256 constant HOUR = 3600;

    function test_aTinyFeeAndAFreeMark_inAnEmptyPool() public {
        _freeMarkCase("tiny fee, empty pool, free mark", 300, 95_000);
        _freeMarkCase("tiny fee, empty pool, no mark push", 300, 300);
    }

    function _freeMarkCase(string memory name, int24 t0, int24 mark) internal {
        uint256 s = vm.snapshotState();
        Out memory b = _freeMarkWorld(t0, t0);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory a = _freeMarkWorld(t0, mark);
        vm.revertToStateAndDelete(s);
        _check(name, a, b);
    }

    function _freeMarkWorld(int24 t0, int24 mark) internal returns (Out memory o) {
        atk0 = 0;
        atk1 = 0;
        _world(3000, 10, 600, 0);
        _raceTheLaunch();
        _deposit(ALICE, 990e18);
        seedShares = vault.balanceOf(CURATOR);
        _next(1);
        _move(-10, 10, 10);
        (uint160 sp,) = _spot();
        o.v0 = planner.vaultValue(address(vault), sp);
        (uint256 b0, uint256 b1) = _wallet();
        uint128 g = 10 * vault.position(0).liquidity;
        _lp(hkey, 290, 310, g, S_ATK);
        _next(60);
        _swTo(hkey, hid, _sq(299));
        _swTo(hkey, hid, _sq(300));
        _lpd(hkey, 290, 310, -int256(uint256(g)), S_ATK);
        _track(b0, b1);
        _next(60);
        if (mark != t0) _atkSw(mark);
        _at(_vaultRace().end + 1);
        _finish(t0, o, mark != t0);
    }

    function _pushHeld(uint256 d) internal {
        int24[2] memory hold30 = [int24(220), int24(600)];
        uint256[2] memory depth = [2 * Lv, 10 * Lv];
        uint256[2] memory nat = [uint256(1000), uint256(3600)];
        string[2] memory dn = ["2x", "10x"];
        string[2] memory nn = ["nat 0.10%", "nat 0.36%"];
        for (uint256 n; n < 2; n++) {
            string memory base = string.concat("push held ", dn[d], " ", nn[n]);
            _report(
                _job(
                    string.concat(base, " +220 for 30m"),
                    [int24(60), -60, 1140, hold30[0]],
                    [depth[d], nat[n], 0, 1800, 0]
                )
            );
            _report(
                _job(
                    string.concat(base, " +600 for 4h"),
                    [int24(60), -60, 1140, hold30[1]],
                    [depth[d], nat[n], 0, 4 * HOUR + 300, 0]
                )
            );
            _report(
                _job(
                    string.concat(base, " +220 for 30m, arb every 5m"),
                    [int24(60), -60, 1140, hold30[0]],
                    [depth[d], nat[n], 0, 1800, 300]
                )
            );
        }
    }

    function test_aPushHeldOnNaturalFees_atTwiceTheVaultDepth() public {
        _pushHeld(0);
    }

    function test_aPushHeldOnNaturalFees_atTenTimesTheVaultDepth() public {
        _pushHeld(1);
    }

    function test_aWashToItsOwnFlashLiquidity_thenAPush() public {
        uint256[3] memory depth = [uint256(0), 2 * Lv, 10 * Lv];
        string[3] memory dn = ["empty", "2x", "10x"];
        for (uint256 d; d < 3; d++) {
            string memory base = string.concat("wash to own flash LP, ", dn[d]);
            int24 p = d == 0 ? int24(5000) : int24(220);
            uint256 h = d == 0 ? 5 * HOUR : 1800;
            _report(_job(string.concat(base, " then push held"), [int24(60), -60, 1140, p], [depth[d], 0, 10, h, 0]));
            _report(_job(string.concat(base, " no push"), [int24(60), -60, 1140, 0], [depth[d], 0, 10, 0, 0]));
        }
    }

    function test_aFreePushOnNaturalFees_inAnEmptyPool() public {
        _report(
            _job(
                "empty pool, natural 0.10%, free push held 5h",
                [int24(60), -60, 1140, 5000],
                [uint256(0), 1000, 0, 5 * HOUR, 0]
            )
        );
        _report(
            _job(
                "empty pool, natural 0.36%, free push held 5h",
                [int24(60), -60, 1140, 5000],
                [uint256(0), 3600, 0, 5 * HOUR, 0]
            )
        );
    }

    function _rangeName(int24 hi) internal pure returns (string memory) {
        return hi == 1140 ? "real -240..1140" : "real -240..2160";
    }

    function _bestOne(string memory base, uint256 dp, int24 hi, uint256 nat, uint256 wash) internal {
        if (dp == 0) {
            _report(
                _job(
                    string.concat(base, ", free push +5000 held 5h"),
                    [int24(60), -240, hi, 5000],
                    [dp, nat, wash, 5 * HOUR, 0]
                )
            );
        } else {
            _report(_job(string.concat(base, ", +220 for 30m"), [int24(60), -240, hi, 220], [dp, nat, wash, 1800, 0]));
            _report(
                _job(
                    string.concat(base, ", +600 for 4h"), [int24(60), -240, hi, 600], [dp, nat, wash, 4 * HOUR + 300, 0]
                )
            );
        }
    }

    function _bestPushes(uint256 d, uint256 wash, uint256 nat, string memory tag) internal {
        uint256[4] memory dp = [uint256(0), Lv, 2 * Lv, 10 * Lv];
        string[4] memory dn = ["empty", "1x", "2x", "10x"];
        int24[2] memory his = [int24(1140), int24(2160)];
        for (uint256 r; r < 2; r++) {
            string memory base = string.concat(tag, " ", dn[d], ", ", _rangeName(his[r]), ", nat ", vm.toString(nat));
            _bestOne(base, dp[d], his[r], nat, wash);
        }
    }

    function test_theBestPushOnNaturalFees_inAnEmptyPool() public {
        _bestPushes(0, 0, 1000, "best push");
        _bestPushes(0, 0, 3600, "best push");
    }

    function test_theBestPushOnNaturalFees_atOneTimesTheDepth_lowFees() public {
        _bestPushes(1, 0, 1000, "best push");
    }

    function test_theBestPushOnNaturalFees_atOneTimesTheDepth_highFees() public {
        _bestPushes(1, 0, 3600, "best push");
    }

    function test_theBestPushOnNaturalFees_atTwoTimesTheDepth_lowFees() public {
        _bestPushes(2, 0, 1000, "best push");
    }

    function test_theBestPushOnNaturalFees_atTwoTimesTheDepth_highFees() public {
        _bestPushes(2, 0, 3600, "best push");
    }

    function test_theBestPushOnNaturalFees_atTenTimesTheDepth_lowFees() public {
        _bestPushes(3, 0, 1000, "best push");
    }

    function test_theBestPushOnNaturalFees_atTenTimesTheDepth_highFees() public {
        _bestPushes(3, 0, 3600, "best push");
    }

    function test_theBestWashThenPush_inAnEmptyPool() public {
        _bestPushes(0, 10, 0, "best wash+push");
    }

    function test_theBestWashThenPush_atOneTimesTheDepth() public {
        _bestPushes(1, 10, 0, "best wash+push");
    }

    function test_theBestWashThenPush_atTwoTimesTheDepth() public {
        _bestPushes(2, 10, 0, "best wash+push");
    }

    function test_theBestWashThenPush_atTenTimesTheDepth() public {
        _bestPushes(3, 10, 0, "best wash+push");
    }

    function _flashWashWorld(uint256 others, uint256 lambda, bool attack) internal returns (Out memory o) {
        atk0 = 0;
        atk1 = 0;
        _world(3000, 60, 600, others);
        _raceTheLaunch();
        _deposit(BOB, 990e18);
        seedShares = vault.balanceOf(CURATOR);
        _next(1);
        _move(-60, 60, 10);
        _at(_vaultRace().end + 1);
        vault.accrue();
        _next(1 hours);
        _move(-600, 600, 10);
        (uint160 sp,) = _spot();
        o.v0 = planner.vaultValue(address(vault), sp);
        _swTo(hkey, hid, _sq(700));
        RefereeLens.Race memory r = _vaultRace();
        for (uint256 i; i < 4; i++) {
            _next(1 hours);
            _swTo(hkey, hid, _sq(i % 2 == 0 ? int24(710) : int24(690)));
        }
        _swTo(hkey, hid, _sq(700));
        _at(r.end - 7200);
        if (attack) _flashWash(lambda);
        _at(r.end + 1);
        _sw(hkey, true, -1);
        _finish(0, o, false);
    }

    function _flashWash(uint256 lambda) internal {
        (uint256 b0, uint256 b1) = _wallet();
        (uint256 c0, uint256 c1) = _bal(ALICE);
        uint256 sh = lambda * vault.totalSupply();
        _deposit(ALICE, sh);
        uint128 g = uint128(2 * uint256(vault.position(0).liquidity));
        _lp(hkey, 660, 720, g, S_ATK);
        for (uint256 i; i < 6; i++) {
            _swTo(hkey, hid, _sq(i % 2 == 0 ? int24(710) : int24(670)));
        }
        _swTo(hkey, hid, _sq(700));
        _lpd(hkey, 660, 720, -int256(uint256(g)), S_ATK);
        _withdraw(ALICE, sh);
        _track(b0, b1);
        (uint256 d0, uint256 d1) = _bal(ALICE);
        atk0 += int256(d0) - int256(c0);
        atk1 += int256(d1) - int256(c1);
    }

    function _flashWashCase(string memory name, uint256 others, uint256 lambda) internal {
        uint256 s = vm.snapshotState();
        Out memory b = _flashWashWorld(others, lambda, false);
        vm.revertToStateAndDelete(s);
        s = vm.snapshotState();
        Out memory a = _flashWashWorld(others, lambda, true);
        vm.revertToStateAndDelete(s);
        _check(name, a, b);
    }

    function test_aFlashDepositAndWashAroundARealMove() public {
        _flashWashCase("flash deposit and wash, others 2x, flash 100x", 2 * Lv, 100);
        _flashWashCase("flash deposit and wash, others 2x, flash 1000x", 2 * Lv, 1000);
        _flashWashCase("flash deposit and wash, others 10x, flash 100x", 10 * Lv, 100);
        _flashWashCase("flash deposit and wash, others 0.1x, flash 100x", Lv / 10, 100);
    }

    function _balanced(uint256 nat) internal {
        string memory nm = vm.toString(nat);
        _report(
            _job(
                string.concat("balanced real -300..900 empty, nat ", nm, ", free push +5000 held 5h"),
                [int24(60), -300, 900, 5000],
                [uint256(0), nat, 0, 5 * HOUR, 0]
            )
        );
        _report(
            _job(
                string.concat("balanced real -300..900 empty, nat ", nm, ", free push +2000 held 5h"),
                [int24(60), -300, 900, 2000],
                [uint256(0), nat, 0, 5 * HOUR, 0]
            )
        );
        _report(
            _job(
                string.concat("balanced real -900..300 empty, nat ", nm, ", free push -5000 held 5h"),
                [int24(60), -900, 300, -5000],
                [uint256(0), nat, 0, 5 * HOUR, 0]
            )
        );
        _report(
            _job(
                string.concat("balanced real -300..900 1x, nat ", nm, ", +220 for 30m"),
                [int24(60), -300, 900, 220],
                [Lv, nat, 0, 1800, 0]
            )
        );
        _report(
            _job(
                string.concat("balanced real -300..900 1x, nat ", nm, ", +600 for 4h"),
                [int24(60), -300, 900, 600],
                [Lv, nat, 0, 4 * HOUR + 300, 0]
            )
        );
        _report(
            _job(
                string.concat("balanced real -300..900 2x, nat ", nm, ", +220 for 30m"),
                [int24(60), -300, 900, 220],
                [2 * Lv, nat, 0, 1800, 0]
            )
        );
        _report(
            _job(
                string.concat("balanced real -300..900 2x, nat ", nm, ", +600 for 4h"),
                [int24(60), -300, 900, 600],
                [2 * Lv, nat, 0, 4 * HOUR + 300, 0]
            )
        );
    }

    function test_aBalancedRange_atATenthOfAPercentOfNaturalFees() public {
        _balanced(1000);
    }

    function test_aBalancedRange_atThirtySixHundredthsOfAPercentOfNaturalFees() public {
        _balanced(3600);
    }

    function test_aNarrowerRealRange_inAnEmptyPool() public {
        int24[3] memory los = [int24(-180), int24(-120), int24(-60)];
        int24[3] memory his = [int24(420), int24(480), int24(540)];
        uint256[2] memory nats = [uint256(1000), uint256(3600)];
        for (uint256 r; r < 3; r++) {
            for (uint256 n; n < 2; n++) {
                string memory nm = string.concat(
                    "narrow real ",
                    vm.toString(int256(los[r])),
                    "..",
                    vm.toString(int256(his[r])),
                    " empty, nat ",
                    vm.toString(nats[n])
                );
                _report(
                    _job(
                        string.concat(nm, ", free push +5000 held 5h"),
                        [int24(60), los[r], his[r], 5000],
                        [uint256(0), nats[n], 0, 5 * HOUR, 0]
                    )
                );
            }
        }
    }
}
