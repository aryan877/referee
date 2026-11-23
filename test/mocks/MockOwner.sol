// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {IRefereeSource} from "../../src/interfaces/IRefereeSource.sol";
import {IRefereeVault} from "../../src/interfaces/IRefereeVault.sol";

interface IRefereeTouch {
    function recordMove(uint160 sqrtRef, uint256 valueBefore) external;
    function arm(int24 lowerOffset, int24 upperOffset, bool full, uint256 lapseBlock) external;
    function lapse() external;
}

contract MockOwner is IUnlockCallback, IRefereeSource, IRefereeVault {
    struct Range {
        int24 lowerTick;
        int24 upperTick;
    }

    IPoolManager public immutable pm;
    address public immutable funder;
    PoolKey internal key;
    PositionRef[] internal rs;
    address public curator;
    uint32 public horizon;
    uint32 public markWindow;
    uint256 public managerBalance0;
    uint256 public managerBalance1;
    uint256 public managerFeePIPS;
    address public pmOwnerOverride;
    bool public broken;

    constructor(IPoolManager m, address f, address cur, uint32 hz, uint32 mw) {
        pm = m;
        funder = f;
        curator = cur;
        horizon = hz;
        markWindow = mw;
    }

    function setKey(PoolKey memory k) external {
        key = k;
    }

    function setConfig(address cur, uint32 hz, uint32 mw) external {
        (curator, horizon, markWindow) = (cur, hz, mw);
    }

    function setManagerFee(uint256 pips) external {
        managerFeePIPS = pips;
    }

    function setManagerBalances(uint256 a, uint256 b) external {
        (managerBalance0, managerBalance1) = (a, b);
    }

    function setPmOwner(address o) external {
        pmOwnerOverride = o;
    }

    function setBroken(bool b) external {
        broken = b;
    }

    function setRanges(PositionRef[] calldata r) external {
        delete rs;
        for (uint256 k; k < r.length; k++) {
            rs.push(r[k]);
        }
    }

    function refereeConfig() external view returns (address, uint32, uint32) {
        return (curator, horizon, markWindow);
    }

    function launch(uint160 sqrtP) external {
        pm.initialize(key, sqrtP);
    }

    function notifyHook() external {
        (uint160 s,,,) = StateLibrary.getSlot0(pm, PoolIdLibrary.toId(key));
        IRefereeTouch(address(key.hooks)).recordMove(s, 0);
    }

    function armHook(int24 lo, int24 hi, bool full, uint256 lb) external {
        IRefereeTouch(address(key.hooks)).arm(lo, hi, full, lb);
    }

    function lapseHook() external {
        IRefereeTouch(address(key.hooks)).lapse();
    }

    function positions(address) external view returns (address, PositionRef[] memory) {
        require(!broken, "broken");
        return (pmOwnerOverride == address(0) ? address(this) : pmOwnerOverride, rs);
    }

    function idle(address) external view returns (uint256, uint256) {
        return (_bal(key.currency0) - managerBalance0, _bal(key.currency1) - managerBalance1);
    }

    function keptPips(address) external view returns (uint24) {
        return uint24(1e6 - managerFeePIPS);
    }

    function getRanges() external view returns (Range[] memory r) {
        require(!broken, "broken");
        r = new Range[](rs.length);
        for (uint256 k; k < rs.length; k++) {
            r[k] = Range(rs[k].tickLower, rs[k].tickUpper);
        }
    }

    function token0() external view returns (address) {
        return Currency.unwrap(key.currency0);
    }

    function token1() external view returns (address) {
        return Currency.unwrap(key.currency1);
    }

    function modify(int24 lo, int24 hi, int256 delta, bytes32 salt) external returns (BalanceDelta d) {
        d = abi.decode(pm.unlock(abi.encode(uint8(0), abi.encode(lo, hi, delta, salt))), (BalanceDelta));
    }

    function sweep() external {
        IERC20Minimal t0 = IERC20Minimal(Currency.unwrap(key.currency0));
        IERC20Minimal t1 = IERC20Minimal(Currency.unwrap(key.currency1));
        t0.transfer(funder, t0.balanceOf(address(this)));
        t1.transfer(funder, t1.balanceOf(address(this)));
    }

    function swapSelf(bool zfo, int256 amt) external returns (BalanceDelta d) {
        d = abi.decode(pm.unlock(abi.encode(uint8(1), abi.encode(zfo, amt))), (BalanceDelta));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        require(msg.sender == address(pm));
        (uint8 kind, bytes memory body) = abi.decode(raw, (uint8, bytes));
        BalanceDelta d;
        if (kind == 0) {
            (int24 lo, int24 hi, int256 delta, bytes32 salt) = abi.decode(body, (int24, int24, int256, bytes32));
            (d,) = pm.modifyLiquidity(
                key, ModifyLiquidityParams({tickLower: lo, tickUpper: hi, liquidityDelta: delta, salt: salt}), ""
            );
        } else {
            (bool zfo, int256 amt) = abi.decode(body, (bool, int256));
            d = pm.swap(
                key,
                SwapParams({
                    zeroForOne: zfo,
                    amountSpecified: amt,
                    sqrtPriceLimitX96: zfo ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                }),
                ""
            );
        }
        _square(key.currency0, d.amount0());
        _square(key.currency1, d.amount1());
        return abi.encode(d);
    }

    function _bal(Currency c) internal view returns (uint256) {
        return IERC20Minimal(Currency.unwrap(c)).balanceOf(address(this));
    }

    function _square(Currency c, int128 a) internal {
        IERC20Minimal t = IERC20Minimal(Currency.unwrap(c));
        if (a < 0) {
            uint256 amt = uint256(uint128(-a));
            uint256 b = t.balanceOf(address(this));
            if (b < amt) t.transferFrom(funder, address(this), amt - b);
            pm.sync(c);
            t.transfer(address(pm), amt);
            pm.settle();
        } else if (a > 0) {
            pm.take(c, address(this), uint256(uint128(a)));
        }
    }
}
