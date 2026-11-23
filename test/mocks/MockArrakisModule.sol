// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {RangeMath} from "../../src/libraries/RangeMath.sol";

contract MockArrakisModule is IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    struct Range {
        int24 tickLower;
        int24 tickUpper;
    }

    address constant NATIVE_COIN = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;
    uint256 constant PIPS = 1e6;

    IPoolManager public immutable poolManager;
    bool public immutable isInversed;
    bool internal immutable v2;
    PoolKey internal key;
    Range[] internal ranges;
    uint256 public managerFeePIPS;
    bool internal claimOn;
    uint256 internal acc0;
    uint256 internal acc1;

    constructor(IPoolManager pm, PoolKey memory k, bool inversed, bool isV2, uint256 fee) {
        poolManager = pm;
        key = k;
        isInversed = inversed;
        v2 = isV2;
        managerFeePIPS = fee;
    }

    receive() external payable {}

    function metaVault() external view returns (address) {
        return address(this);
    }

    function module() external view returns (address) {
        return address(this);
    }

    function getRanges() external view returns (Range[] memory) {
        return ranges;
    }

    function poolKey() external view returns (Currency, Currency, uint24, int24, IHooks) {
        return (key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks);
    }

    function token0() external view returns (address) {
        return _tok(isInversed ? key.currency1 : key.currency0);
    }

    function token1() external view returns (address) {
        return _tok(isInversed ? key.currency0 : key.currency1);
    }

    function feeClaim() external view returns (bool) {
        if (!v2) revert();
        return claimOn;
    }

    function accumulatedFee0() external view returns (uint256) {
        if (!v2) revert();
        return acc0;
    }

    function accumulatedFee1() external view returns (uint256) {
        if (!v2) revert();
        return acc1;
    }

    function managerBalance0() external view returns (uint256) {
        (,, uint256 f0, uint256 f1) = _underlying();
        return FullMath.mulDivRoundingUp(isInversed ? f1 : f0, managerFeePIPS, PIPS);
    }

    function managerBalance1() external view returns (uint256) {
        (,, uint256 f0, uint256 f1) = _underlying();
        return FullMath.mulDivRoundingUp(isInversed ? f0 : f1, managerFeePIPS, PIPS);
    }

    function totalUnderlying() external view returns (uint256 amount0, uint256 amount1) {
        uint256 fees0;
        uint256 fees1;
        (amount0, amount1, fees0, fees1) = _underlying();
        if (claimOn) {
            amount0 -= fees0;
            amount1 -= fees1;
        } else {
            amount0 -= FullMath.mulDivRoundingUp(fees0, managerFeePIPS, PIPS);
            amount1 -= FullMath.mulDivRoundingUp(fees1, managerFeePIPS, PIPS);
        }
        if (isInversed) (amount0, amount1) = (amount1, amount0);
    }

    function setManagerFee(uint256 f) external {
        managerFeePIPS = f;
    }

    function setFeeClaim(bool on, uint256 a0, uint256 a1) external {
        (claimOn, acc0, acc1) = (on, a0, a1);
    }

    function place(Range[] calldata r, uint128[] calldata l) external {
        bytes memory data = abi.encode(uint8(0), abi.encode(r, l));
        poolManager.unlock(data);
    }

    function swapSelf(bool zfo, int256 amt) external {
        poolManager.unlock(abi.encode(uint8(1), abi.encode(zfo, amt)));
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory) {
        (uint8 kind, bytes memory body) = abi.decode(raw, (uint8, bytes));
        if (kind == 0) {
            (Range[] memory r, uint128[] memory l) = abi.decode(body, (Range[], uint128[]));
            for (uint256 k; k < ranges.length; k++) {
                (uint128 have,,) = poolManager.getPositionInfo(
                    key.toId(), address(this), ranges[k].tickLower, ranges[k].tickUpper, bytes32(0)
                );
                if (have != 0) _modify(ranges[k], -int256(uint256(have)));
            }
            delete ranges;
            for (uint256 k; k < r.length; k++) {
                ranges.push(r[k]);
                _modify(r[k], int256(uint256(l[k])));
            }
        } else {
            (bool zfo, int256 amt) = abi.decode(body, (bool, int256));
            poolManager.swap(
                key,
                SwapParams({
                    zeroForOne: zfo,
                    amountSpecified: amt,
                    sqrtPriceLimitX96: zfo ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                }),
                ""
            );
        }
        _square(key.currency0);
        _square(key.currency1);
        return "";
    }

    function _modify(Range memory r, int256 d) internal {
        poolManager.modifyLiquidity(
            key, ModifyLiquidityParams({tickLower: r.tickLower, tickUpper: r.tickUpper, liquidityDelta: d, salt: 0}), ""
        );
    }

    function _square(Currency c) internal {
        int256 d = poolManager.currencyDelta(address(this), c);
        if (d < 0) {
            if (c.isAddressZero()) {
                poolManager.settle{value: uint256(-d)}();
            } else {
                poolManager.sync(c);
                IERC20Minimal(Currency.unwrap(c)).transfer(address(poolManager), uint256(-d));
                poolManager.settle();
            }
        } else if (d > 0) {
            poolManager.take(c, address(this), uint256(d));
        }
    }

    function _tok(Currency c) internal pure returns (address) {
        return c.isAddressZero() ? NATIVE_COIN : Currency.unwrap(c);
    }

    function _bal(Currency c) internal view returns (uint256) {
        return c.isAddressZero() ? address(this).balance : IERC20Minimal(Currency.unwrap(c)).balanceOf(address(this));
    }

    function _underlying() internal view returns (uint256 a0, uint256 a1, uint256 f0, uint256 f1) {
        uint256 c0 = isInversed ? acc1 : acc0;
        uint256 c1 = isInversed ? acc0 : acc1;
        a0 = _bal(key.currency0);
        a1 = _bal(key.currency1);
        a0 = a0 > c0 ? a0 - c0 : 0;
        a1 = a1 > c1 ? a1 - c1 : 0;
        for (uint256 k; k < ranges.length; k++) {
            (uint256 p0, uint256 p1, uint256 e0, uint256 e1) = _range(ranges[k]);
            a0 += p0 + e0;
            a1 += p1 + e1;
            f0 += e0;
            f1 += e1;
        }
    }

    function _range(Range memory r) internal view returns (uint256 p0, uint256 p1, uint256 f0, uint256 f1) {
        PoolId id = key.toId();
        (uint160 sp,,,) = poolManager.getSlot0(id);
        (uint128 l, uint256 g0, uint256 g1) =
            poolManager.getPositionInfo(id, address(this), r.tickLower, r.tickUpper, bytes32(0));
        (p0, p1) = RangeMath.amounts(sp, r.tickLower, r.tickUpper, l);
        (uint256 i0, uint256 i1) = poolManager.getFeeGrowthInside(id, r.tickLower, r.tickUpper);
        unchecked {
            f0 = FullMath.mulDiv(i0 - g0, l, 1 << 128);
            f1 = FullMath.mulDiv(i1 - g1, l, 1 << 128);
        }
    }
}
