// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IRefereeAdapter} from "../interfaces/IRefereeAdapter.sol";

interface IArrakisModule {
    struct Range {
        int24 tickLower;
        int24 tickUpper;
    }

    /// @notice The module's position ranges.
    function getRanges() external view returns (Range[] memory);
    /// @notice The module's pool key.
    function poolKey() external view returns (Currency, Currency, uint24, int24, IHooks);
    /// @notice Whether the module's token order is the reverse of the pool's.
    function isInversed() external view returns (bool);
    /// @notice The manager's share of position fees, in pips.
    function managerFeePIPS() external view returns (uint256);
}

interface IArrakisModuleLinks {
    /// @notice The meta vault that owns this module.
    function metaVault() external view returns (address);
}

interface IArrakisMetaVault {
    /// @notice The meta vault's module.
    function module() external view returns (address);
}

interface IArrakisMetaVaultFactory {
    /// @notice Whether the factory deployed `vault` as a private meta vault.
    function isPrivateVault(address vault) external view returns (bool);
    /// @notice Whether the factory deployed `vault` as a public meta vault.
    function isPublicVault(address vault) external view returns (bool);
}

interface IArrakisModuleV2 {
    /// @notice Whether a V2 module earmarks every position fee for `claimFees`.
    function feeClaim() external view returns (bool);
    /// @notice Token0 fees a V2 module holds for `claimFees`.
    function accumulatedFee0() external view returns (uint256);
    /// @notice Token1 fees a V2 module holds for `claimFees`.
    function accumulatedFee1() external view returns (uint256);
}

contract ArrakisAdapter is IRefereeAdapter {
    uint256 internal constant PIPS = 1e6;

    /// @notice Arrakis's meta-vault factory, the proof a module runs Arrakis's code.
    IArrakisMetaVaultFactory public immutable arrakisFactory;

    constructor(IArrakisMetaVaultFactory f) {
        arrakisFactory = f;
    }

    /// @notice A module whose meta vault the Arrakis meta-vault factory deployed (private or public) and whose meta
    ///         vault points back to it, so its views run Arrakis's code.
    function accepts(address module) external view returns (bool) {
        if (module.code.length == 0 || address(arrakisFactory).code.length == 0) return false;
        address mv;
        try IArrakisModuleLinks(module).metaVault() returns (address v) {
            mv = v;
        } catch {
            return false;
        }
        if (mv.code.length == 0) return false;
        try IArrakisMetaVault(mv).module() returns (address m) {
            if (m != module) return false;
        } catch {
            return false;
        }
        try arrakisFactory.isPrivateVault(mv) returns (bool a) {
            if (a) return true;
        } catch {}
        try arrakisFactory.isPublicVault(mv) returns (bool b) {
            return b;
        } catch {
            return false;
        }
    }

    /// @notice The module's ranges from `getRanges()`, each a PoolManager position of the module with salt 0.
    function positions(address module) external view returns (address, PositionRef[] memory r) {
        IArrakisModule.Range[] memory g = IArrakisModule(module).getRanges();
        r = new PositionRef[](g.length);
        for (uint256 k; k < g.length; k++) {
            r[k] = PositionRef(g[k].tickLower, g[k].tickUpper, bytes32(0));
        }
        return (module, r);
    }

    /// @notice The module's leftover balances in pool currency order (native by balance), less fees a V2 module
    ///         holds for `claimFees`, as its `totalUnderlying` counts them.
    function idle(address module) external view returns (uint256 amount0, uint256 amount1) {
        (Currency c0, Currency c1,,,) = IArrakisModule(module).poolKey();
        amount0 = _balance(c0, module);
        amount1 = _balance(c1, module);
        uint256 a0 = _accumulated(module, true);
        uint256 a1 = _accumulated(module, false);
        if (a0 == 0 && a1 == 0) return (amount0, amount1);
        if (IArrakisModule(module).isInversed()) (a0, a1) = (a1, a0);
        amount0 = amount0 > a0 ? amount0 - a0 : 0;
        amount1 = amount1 > a1 ? amount1 - a1 : 0;
    }

    /// @notice 1e6 minus `managerFeePIPS()`; zero while a V2 module earmarks every position fee for `claimFees`.
    function keptPips(address module) external view returns (uint24) {
        try IArrakisModuleV2(module).feeClaim() returns (bool on) {
            if (on) return 0;
        } catch {}
        uint256 f = IArrakisModule(module).managerFeePIPS();
        return f >= PIPS ? 0 : uint24(PIPS - f);
    }

    function _balance(Currency c, address who) internal view returns (uint256) {
        if (Currency.unwrap(c) == address(0)) return who.balance;
        return IERC20Minimal(Currency.unwrap(c)).balanceOf(who);
    }

    function _accumulated(address module, bool zero) internal view returns (uint256) {
        if (zero) {
            try IArrakisModuleV2(module).accumulatedFee0() returns (uint256 a) {
                return a;
            } catch {
                return 0;
            }
        }
        try IArrakisModuleV2(module).accumulatedFee1() returns (uint256 a) {
            return a;
        } catch {
            return 0;
        }
    }
}
