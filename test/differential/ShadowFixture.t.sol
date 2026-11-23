// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/Test.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {RefereeLens} from "../../src/RefereeLens.sol";
import {RefereeReplay} from "../../src/RefereeReplay.sol";
import {RefereeReader} from "../../src/RefereeReader.sol";
import {Layout} from "../../src/libraries/Layout.sol";
import {MockArrakisAdapter} from "../mocks/MockArrakisAdapter.sol";
import {MockVaultFactory} from "../mocks/MockFactories.sol";
import {RefereeBase} from "../utils/RefereeBase.sol";
import {NaiveShadow} from "./NaiveShadow.sol";

contract ShadowFixtureTest is RefereeBase {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    int24 constant A_LO = -960;
    int24 constant A_HI = 960;
    uint128 constant L_A = 204_208e12;
    uint128 constant L_DUST = 1_677e12;
    uint256 constant WASH = 40;

    PoolKey mkey;
    PoolId mid;
    NaiveShadow shadow;
    uint128 twinL;

    function setUp() public {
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
        own[0] = _newOwner();
        own[0].launch(P0);
        (mkey, mid) = initPool(currency0, currency1, IHooks(address(0)), 3000, SP, P0);
        _lp(hkey, minU, maxU, L_DUST, S_FULL);
        _lp(mkey, minU, maxU, L_DUST, S_FULL);
        _place(0, _one(A_LO, A_HI, L_A), 1, false);
        own[0].notifyHook();
        _raceOnce0();
        _move(0, _one(1200, 2400, 1e17), 1, false);
        own[0].notifyHook();
        RefereeLens.Race memory r = lens.race(hid, 0);
        assertEq(r.flags & (F_OPEN | F_UNSEASONED), F_OPEN, "a seasoned race against the range left");
        assertEq(r.twinTicks[0], A_LO);
        assertEq(r.twinTicks[1], A_HI);
        twinL = uint128(r.twinL[0]);
        _lp(mkey, A_LO, A_HI, twinL, S_TWIN);
        shadow = new NaiveShadow(manager, hid, A_LO, A_HI, twinL);
    }

    function _wash() internal returns (uint256 f0, uint256 f1) {
        for (uint256 i; i < WASH; i++) {
            _next(30);
            bool z = i % 2 == 0;
            _sw(hkey, z, -1e12);
            _sw(mkey, z, -1e12);
            assertTrue(_tick(hid) > A_LO && _tick(hid) < A_HI, "the wash stays inside the vacated range");
        }
        (f0, f1) = _posFees(hid, address(modifyLiquidityNoChecks), minU, maxU, S_FULL);
    }

    function test_naiveShadow_inflatedByWash() public {
        (uint256 f0, uint256 f1) = _wash();
        (uint256 c0, uint256 c1) = shadow.credit();
        uint256 x0 = c0 * 1000 / f0;
        uint256 x1 = c1 * 1000 / f1;
        console2.log("wash LP fees paid (token0 / token1)", f0, f1);
        console2.log("naive shadow credit (token0 / token1)", c0, c1);
        console2.log("inflation x1000 (token0 / token1)", x0, x1);
        console2.log("virtual over real liquidity in the range x1000", uint256(twinL) * 1000 / L_DUST);
        assertGe(x0, 121_000, "the naive shadow is credited about 122x the fees the wash paid");
        assertLe(x0, 122_500);
        assertGe(x1, 121_000);
        assertLe(x1, 122_500);
    }

    function test_twin_unmovedBySameWash() public {
        (uint256 f0, uint256 f1) = _wash();
        (uint256 t0, uint256 t1) = lens.twinTrade(hid, 0);
        (uint256 k0, uint256 k1) = lens.twinCons(hid, 0);
        (uint256 l0, uint256 l1) = lens.leftOutCredit(hid, 0);
        (uint256 m0, uint256 m1) = _collect(mkey, A_LO, A_HI, S_TWIN);
        console2.log("twin credit counted, trade (token0 / token1)", t0, t1);
        console2.log("twin credit counted, conservative", k0, k1);
        console2.log("left out at capped steps (trade share)", l0, l1);
        console2.log("a real LP holding the twin in the mirror pool", m0, m1);
        assertEq(t0 + t1, 0, "no wash step reaches the trade bound");
        assertLe(k0 + k1, (l0 + l1) * 3 / 2 + 80, "and each counts at most 1.5x its trade share, as a loss");
        assertEq(_flags(0) & F_THIN, F_THIN);
        assertLe(_absDiff(l0, m0), WASH, "the left-out credit is what a real LP there was paid");
        assertLe(_absDiff(l1, m1), WASH);
        assertLe(l0, f0, "never more than the fees the wash paid");
        assertLe(l1, f1);
        _next(HZN);
        hook.settle(address(own[0]));
        RefereeLens.Card memory c = lens.card(address(own[0]), lens.cards(address(own[0])) - 1);
        assertEq(c.flags & F_THIN, F_THIN);
        (int256 cum,) = lens.series(address(own[0]));
        assertLe(cum, 0, "the race can count no gain");
    }
}
