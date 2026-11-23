// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {ScoredVault} from "../../src/ScoredVault.sol";
import {VaultFactory} from "../../src/VaultFactory.sol";
import {AttackBase} from "../utils/AttackBase.sol";

contract HonestChaseTest is AttackBase {
    struct Chase {
        uint256 races;
        int256 cum;
        uint256 refused;
    }

    function _chase(uint24 fee, int24 sp, uint32 h, uint32 mw, int24 jump) internal returns (Chase memory x) {
        _bootEnv();
        minU = TickMath.minUsableTick(sp);
        maxU = TickMath.maxUsableTick(sp);
        PoolKey memory k = PoolKey(currency0, currency1, fee, sp, IHooks(address(hook)));
        VaultFactory.Params memory p = _params(k, -20 * sp, 20 * sp, 10e18);
        p.horizon = h;
        p.markWindow = mw;
        p.maxWidth = 40 * sp;
        p.sqrtPriceX96 = _sq(0);
        vault = _createWith(CURATOR, p, 0);
        hkey = vault.poolKey();
        hid = vault.poolId();
        _fund(CURATOR);
        _lp(hkey, minU, maxU, 20e18, S_FULL);
        _next(h + 1);
        int24 market = jump;
        _swTo(hkey, hid, _sq(market));
        _rotate(market);
        _next(h + 1);
        _swTo(hkey, hid, _sq(market) + 3);
        _next(1);
        while (vault.spanHi() + vault.maxStep() < market && x.races < 60) {
            ScoredVault.ExecOut memory o = _move(-2 * sp, 2 * sp, 10);
            assertLt(o.tickUpper, market + 1, "always bidding below the market");
            x.races++;
            _next(h + 1);
            _swTo(hkey, hid, _sq(market) + uint160(x.races + 3));
            _next(1);
            vault.accrue();
        }
        (x.cum,) = lens.series(address(vault));
        ScoredVault.ExecOut memory last = _move(-2 * sp, 2 * sp, 10);
        assertGe(last.tickUpper, market - sp, "in range again");
        assertLe(last.tickLower, market);
    }

    function _row(string memory s, uint24 fee, int24 sp, uint32 h, uint32 mw, int24 jump) internal {
        uint256 snap = vm.snapshotState();
        Chase memory x = _chase(fee, sp, h, mw, jump);
        vm.revertToStateAndDelete(snap);
        console2.log(s);
        console2.log("  races out of the market, days");
        console2.log(x.races, x.races * uint256(h) / 1 days);
        console2.logInt(x.cum);
    }

    function test_honestChasing_overSeveralRaces() public {
        _row("1 day, 30 bp, a move of 3,000 ticks", 3000, 60, 1 days, 30 minutes, 3000);
        _row("1 day, 30 bp, a move of 10,000 ticks", 3000, 60, 1 days, 30 minutes, 10_000);
    }

    function test_honestChasing_otherHorizons() public {
        _row("10 minutes, 5 bp, a move of 1,000 ticks", 500, 10, 10 minutes, 150, 1000);
        _row("7 days, 60 bp, a move of 10,000 ticks", 6000, 120, 7 days, 30 minutes, 10_000);
    }

    function _trend(int24 perRace, uint256 races) internal returns (int24 lag, uint256 inRange) {
        _world(3000, 60, 600, 20e18);
        (, int24 market) = _spot();
        for (uint256 i; i < races; i++) {
            market += perRace;
            _swTo(hkey, hid, _sq(market));
            _rotate(market);
            ScoredVault.ExecOut memory o = _move(-120, 120, 10);
            if (o.tickLower <= market && market < o.tickUpper) inRange++;
            _at(_vaultRace().end + 1);
            vault.accrue();
        }
        lag = market - vault.spanHi();
    }

    function test_honestChasing_aTrend() public {
        int24[3] memory t = [int24(300), 500, 1000];
        for (uint256 i; i < 3; i++) {
            uint256 s = vm.snapshotState();
            (int24 lag, uint256 inRange) = _trend(t[i], 10);
            vm.revertToStateAndDelete(s);
            console2.log("1 day, 30 bp: ticks a race, then races in range of 10");
            console2.logInt(t[i]);
            console2.log(inRange);
            console2.log("  market above the span after 10 races");
            console2.logInt(lag);
        }
    }
}
