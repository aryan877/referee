// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {IRefereeSource} from "./interfaces/IRefereeSource.sol";
import {IRefereeVault} from "./interfaces/IRefereeVault.sol";
import {IRefereeHook} from "./interfaces/IRefereeHook.sol";
import {IVaultFactory} from "./interfaces/IVaultFactory.sol";
import {Layout as L} from "./libraries/Layout.sol";
import {RangeMath as M} from "./libraries/RangeMath.sol";
import {DrawLib as D} from "./libraries/DrawLib.sol";
import {PayMath} from "./libraries/PayMath.sol";
import {VaultPlanner} from "./VaultPlanner.sol";

contract ScoredVault is IUnlockCallback, IRefereeSource, IRefereeVault {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    error BadConfig();
    error BadRange();
    error NotDeployer();
    error NotCurator();
    error NotManager();
    error AlreadyLaunched();
    error NotLaunched();
    error BadShares();
    error Slippage();
    error NoCommit();
    error NotOpen();
    error WindowClosed();
    error TooEarly();
    error TransferFailed();
    error Reentered();
    error Refused();
    error MarkWindow();
    error NotRefused();
    error CommitPending();

    struct Config {
        IPoolManager poolManager;
        address hook;
        VaultPlanner planner;
        address curator;
        Currency currency0;
        Currency currency1;
        uint24 fee;
        int24 tickSpacing;
        uint32 horizon;
        uint32 markWindow;
        int24 maxWidth;
    }

    struct Position {
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
    }

    struct Commit {
        uint40 at;
        uint32 nonce;
        int24 lowerOffset;
        int24 upperOffset;
        uint8 state;
        bool full;
    }

    struct PayState {
        int128 mark;
        int128 lastCum;
    }

    struct ExecOut {
        int24 tickLower;
        int24 tickUpper;
        uint128 liquidity;
        int24 sideLower;
        int24 sideUpper;
        uint128 sideLiquidity;
    }

    event Launched(int24 tickLower, int24 tickUpper, uint128 liquidity, uint256 shares);
    event Deposited(address indexed owner, uint256 shares, uint256 amount0, uint256 amount1);
    event Withdrawn(address indexed owner, uint256 shares, uint256 amount0, uint256 amount1);
    event Committed(bytes32 indexed id, uint256 commitBlock, int24 lowerOffset, int24 upperOffset, bool full);
    event Lapsed(bytes32 indexed id);
    event Redrawn(bytes32 indexed id, bytes32 indexed next);
    event Executed(bytes32 indexed id, uint256 nStar, ExecOut out);
    event PayAccrued(uint256 fraction, uint256 shares);
    event PayClawedBack(uint256 fraction, uint256 shares);
    event PayVested(uint256 shares);

    uint8 internal constant A_LAUNCH = 1;
    uint8 internal constant A_DEPOSIT = 2;
    uint8 internal constant A_WITHDRAW = 3;
    uint8 internal constant A_EXECUTE = 4;
    uint8 internal constant NONE = 0;
    uint8 internal constant PENDING = 1;
    uint256 public constant PAY_PIPS = PayMath.PAY_PIPS;
    uint256 internal constant DEAD_SHARES = 1e6;
    address internal constant DEAD = address(0xdEaD);
    uint256 internal constant PIPS = 1e6;
    uint256 internal constant TRANCHES = 14;
    uint256 internal constant MAX_MINT = 100;
    uint24 internal constant MIN_FEE = 500;
    uint256 internal constant STEP_DIV = 180;
    uint256 internal constant MIN_STEP = 40;
    uint256 internal constant MAX_STEP = 1000;
    uint256 internal constant SPAN_SHARE = 8;
    uint256 internal constant T_LOCK = 0x5e01;
    uint256 internal constant T_VAL = 0x5e02;

    IPoolManager public immutable poolManager;
    address public immutable hook;
    VaultPlanner public immutable planner;
    address public immutable curator;
    address public immutable deployer;
    Currency internal immutable currency0;
    Currency internal immutable currency1;
    uint24 internal immutable fee;
    int24 internal immutable tickSpacing;
    uint32 internal immutable horizon;
    uint32 internal immutable markWindow;
    int24 public immutable maxWidth;
    int24 public immutable maxStep;
    PoolId public immutable poolId;
    uint256 internal immutable hookBase;

    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    Position[2] internal pos;
    uint128 public idle0;
    uint128 public idle1;
    Commit internal latest;
    PayState internal pay;
    uint256[TRANCHES] internal trShares;
    uint256[TRANCHES] internal trMeta;
    uint256 internal cardsPaid;
    uint256 public commitSupply;
    int24 public spanLo;
    int24 public spanHi;

    constructor(Config memory c) {
        if (
            c.curator == address(0) || c.hook == address(0) || address(c.poolManager) == address(0)
                || address(c.planner) == address(0) || Currency.unwrap(c.currency0) >= Currency.unwrap(c.currency1)
                || c.fee < MIN_FEE || c.fee > LPFeeLibrary.MAX_LP_FEE || c.tickSpacing < TickMath.MIN_TICK_SPACING
                || c.tickSpacing > TickMath.MAX_TICK_SPACING || c.horizon < L.MIN_HORIZON || c.horizon > L.MAX_HORIZON
                || c.markWindow > c.horizon / 4 || (c.markWindow < L.MIN_MARK_WINDOW && c.markWindow < c.horizon / 4)
                || c.maxWidth < 2 * c.tickSpacing || c.maxWidth % c.tickSpacing != 0
        ) revert BadConfig();
        poolManager = c.poolManager;
        hook = c.hook;
        planner = c.planner;
        curator = c.curator;
        deployer = msg.sender;
        currency0 = c.currency0;
        currency1 = c.currency1;
        fee = c.fee;
        tickSpacing = c.tickSpacing;
        horizon = c.horizon;
        markWindow = c.markWindow;
        maxWidth = c.maxWidth;
        uint256 step = c.horizon / STEP_DIV;
        if (step < MIN_STEP) step = MIN_STEP;
        if (step > MAX_STEP) step = MAX_STEP;
        uint256 two = 2 * uint256(int256(c.tickSpacing));
        maxStep = int24(int256(step > two ? step : two));
        PoolId id = PoolKey(c.currency0, c.currency1, c.fee, c.tickSpacing, IHooks(c.hook)).toId();
        poolId = id;
        hookBase = L.base(PoolId.unwrap(id));
    }

    modifier locked() {
        _enter();
        _;
        assembly ("memory-safe") {
            tstore(T_LOCK, 0)
        }
    }

    function _enter() internal {
        bytes4 err = Reentered.selector;
        assembly ("memory-safe") {
            if tload(T_LOCK) {
                mstore(0, err)
                revert(0, 4)
            }
            tstore(T_LOCK, 1)
            tstore(T_VAL, callvalue())
        }
    }

    /// @notice The pool this vault launches and holds positions in.
    function poolKey() public view returns (PoolKey memory) {
        return PoolKey(currency0, currency1, fee, tickSpacing, IHooks(hook));
    }

    /// @notice The curator, the race horizon in seconds and the mark window in seconds, read by the referee.
    function refereeConfig() external view returns (address, uint32, uint32) {
        return (curator, horizon, markWindow);
    }

    /// @notice The vault's base range (salt 0) and one-sided range (salt 1), when they hold liquidity.
    function positions(address) external view returns (address, PositionRef[] memory r) {
        uint256 n = (pos[0].liquidity != 0 ? 1 : 0) + (pos[1].liquidity != 0 ? 1 : 0);
        r = new PositionRef[](n);
        uint256 j;
        for (uint256 k; k < 2; k++) {
            Position memory p = pos[k];
            if (p.liquidity != 0) r[j++] = PositionRef(p.tickLower, p.tickUpper, bytes32(k));
        }
        return (address(this), r);
    }

    /// @notice The vault's ERC-6909 claims on the pool's two currencies.
    function idle(address) external view returns (uint256, uint256) {
        return (idle0, idle1);
    }

    /// @notice Depositors keep every fee; pay is minted separately.
    function keptPips(address) external pure returns (uint24) {
        return uint24(PIPS);
    }

    /// @notice One of the vault's two positions.
    function position(uint256 k) external view returns (Position memory) {
        return pos[k];
    }

    /// @notice The latest commit and its state (0 none, 1 pending).
    function commitment() external view returns (Commit memory) {
        return latest;
    }

    /// @notice Whether a commit is pending: from the commit, across any queued fresh draw, until the move or the lapse
    ///         block.
    function commitPending() public view returns (bool) {
        Commit memory c = latest;
        return c.state == PENDING && block.number < uint256(c.at) + D.LAPSE;
    }

    /// @notice Id of the latest commit; its draw reads only parent hashes and this id.
    function commitId() public view returns (bytes32) {
        return D.commitId(address(this), latest.nonce, latest.at);
    }

    /// @notice The pay mark and the series level last seen.
    function payState() external view returns (int256 mark, int256 lastCum) {
        return (pay.mark, pay.lastCum);
    }

    /// @notice One weekly pay tranche: unvested shares, their pay fraction, last vesting time and week.
    function tranche(uint256 i) external view returns (uint256 shares, uint256 fraction, uint256 last, uint256 week) {
        uint256 m = trMeta[i];
        return (trShares[i], uint128(m), uint32(m >> 128), uint16(m >> 160));
    }

    /// @notice Whether a commit is pending, whether its window is open, its drawn block and the block from which it
    ///         lapses.
    function window() external view returns (bool pending, bool open, uint256 nStar, uint256 lapseBlock) {
        return planner.window(address(this));
    }

    receive() external payable {}

    /// @notice Deployer (the factory) only, once: initializes the pool (the referee starts watching this vault), seeds the first
    ///         range from `payer`, who holds the shares, and starts its record.
    function launch(address payer, uint160 sqrtPriceX96, int24 tickLower, int24 tickUpper, uint128 liquidity)
        external
        payable
        locked
        returns (uint256 shares)
    {
        uint256 base = address(this).balance - msg.value;
        if (msg.sender != deployer) revert NotDeployer();
        if (totalSupply != 0) revert AlreadyLaunched();
        if (
            liquidity <= 2 * DEAD_SHARES || tickLower >= tickUpper || tickLower % tickSpacing != 0
                || tickUpper % tickSpacing != 0 || tickLower < TickMath.minUsableTick(tickSpacing)
                || tickUpper > TickMath.maxUsableTick(tickSpacing)
        ) revert BadRange();
        poolManager.initialize(poolKey(), sqrtPriceX96);
        latest.at = uint40(block.number);
        pos[0] = Position(tickLower, tickUpper, 0);
        (spanLo, spanHi) = (tickLower, tickUpper);
        poolManager.unlock(abi.encode(A_LAUNCH, abi.encode(payer, liquidity)));
        shares = liquidity - DEAD_SHARES;
        totalSupply = liquidity;
        commitSupply = liquidity;
        balanceOf[DEAD] = DEAD_SHARES;
        balanceOf[payer] = shares;
        IRefereeHook(hook).recordMove(sqrtPriceX96, 0);
        _refund(payer, base);
        emit Launched(tickLower, tickUpper, liquidity, shares);
    }

    /// @notice Mints `shares` for a pro rata slice of every position and of the claims, rounded up, after settling a due
    ///         race and accruing pay; a running race is scored with the vault at its size at the move and needs nothing
    ///         from it. Refused while a commit is pending (`commitPending`), from the start of a race's mark window
    ///         until it closes, and with spot past 1 + min(fee / 4, 0.6%) / 2 in square-root price from this block's
    ///         opening price. A price held across a block boundary passes that check: `max0` and `max1` must come from
    ///         a fresh quote.
    function deposit(uint256 shares, uint256 max0, uint256 max1)
        external
        payable
        locked
        returns (uint256 amount0, uint256 amount1)
    {
        uint256 base = address(this).balance - msg.value;
        if (shares == 0) revert BadShares();
        if (totalSupply == 0) revert NotLaunched();
        if (commitPending()) revert CommitPending();
        (uint160 sp,,,) = poolManager.getSlot0(poolId);
        if (!planner.guard(sp, planner.openPrice(hook, poolId, block.number), fee / 4)) revert Refused();
        (int256 cum, uint256 markStart) = _settleDue();
        if (markStart != 0 && block.timestamp >= markStart) revert MarkWindow();
        _payFrom(cum);
        uint256 s = totalSupply;
        (amount0, amount1) = abi.decode(
            poolManager.unlock(abi.encode(A_DEPOSIT, abi.encode(msg.sender, shares, s, max0, max1))), (uint256, uint256)
        );
        balanceOf[msg.sender] += shares;
        totalSupply = s + shares;
        _refund(msg.sender, base);
        emit Deposited(msg.sender, shares, amount0, amount1);
    }

    /// @notice Burns `shares` for a pro rata slice of every position, its fees and the claims, rounded down, after
    ///         settling a due race and accruing pay; the referee is only called inside `try`, so it cannot block it.
    function withdraw(uint256 shares, uint256 min0, uint256 min1)
        external
        locked
        returns (uint256 amount0, uint256 amount1)
    {
        uint256 b = balanceOf[msg.sender];
        if (shares == 0 || shares > b) revert BadShares();
        try this.accrueFor() {} catch {}
        b = balanceOf[msg.sender];
        if (shares > b) revert BadShares();
        uint256 s = totalSupply;
        balanceOf[msg.sender] = b - shares;
        totalSupply = s - shares;
        if (s - shares < commitSupply) commitSupply = s - shares;
        (amount0, amount1) = abi.decode(
            poolManager.unlock(abi.encode(A_WITHDRAW, abi.encode(msg.sender, shares, s))), (uint256, uint256)
        );
        if (amount0 < min0 || amount1 < min1) revert Slippage();
        emit Withdrawn(msg.sender, shares, amount0, amount1);
    }

    /// @notice Curator only: commits a move to [centre + lowerOffset, centre + upperOffset], centred on its window's
    ///         opening price. Only with no race and no pending commit: a vault moves at most once per race.
    function commit(int24 lowerOffset, int24 upperOffset) external locked {
        _commit(lowerOffset, upperOffset, false);
    }

    /// @notice Curator only: commits a move to full range, under the same rules as any other commit.
    function commitFullRange() external locked {
        _commit(0, 0, true);
    }

    /// @notice Anyone, from the lapse block fixed at commit: opens the armed lapse race now if no swap at or after
    ///         that block opened it first, and frees the vault for a new commit.
    function lapse() external locked {
        Commit memory c = latest;
        if (c.state == NONE) revert NoCommit();
        if (block.number < uint256(c.at) + D.LAPSE) revert TooEarly();
        IRefereeHook(hook).lapse();
        latest.state = NONE;
        emit Lapsed(_id(c));
    }

    /// @notice A commit queues a fresh draw instead of lapsing only when, from the last block of its drawn window until
    ///         its lapse block, the referee's ring of block-open prices shows its reference within 120 ticks of the
    ///         commit tick and every block of the window after the drawn one opening too far from that reference for
    ///         the execute guards to pass at any price in that block; any other commit lapses exactly as today. Anyone
    ///         may call it; the fresh draw counts from this block, the offsets and commit tick stay, and the lapse
    ///         block moves with it (`VaultPlanner.refused`).
    function redraw() external locked {
        Commit memory c = latest;
        if (!planner.refused(address(this))) revert NotRefused();
        uint32 nonce = c.nonce + 1;
        latest = Commit(uint40(block.number), nonce, c.lowerOffset, c.upperOffset, PENDING, c.full);
        IRefereeHook(hook).rearm(block.number + D.LAPSE);
        emit Redrawn(_id(c), D.commitId(address(this), nonce, block.number));
    }

    /// @notice Curator only, in the drawn window: burns everything, mints the committed range centred on the window's
    ///         reference with what fits at spot, puts the rest in the side range and notifies; no token leaves the vault.
    ///         With spot past `maxStep` from the span of its last holding (a range under an eighth of its value does not
    ///         count) it only bids: the committed width ending that step from the span, nothing else placed; a full-range
    ///         commit is refused there.
    ///         Reverts `Refused`, changing nothing, if spot is past a factor 1 + min(fee, 0.6%) / 2 in square-root price from
    ///         the reference, or past 1 + min(fee / 4, 0.6%) / 2 from this block's opening price, or the reference is more
    ///         than 120 ticks from the commit tick.
    function execute() external locked returns (ExecOut memory o) {
        if (msg.sender != curator) revert NotCurator();
        Commit memory c = latest;
        if (c.state == NONE) revert NoCommit();
        if (block.number >= uint256(c.at) + D.LAPSE) revert WindowClosed();
        VaultPlanner.Move memory m = planner.plan(address(this));
        if (m.nStar == 0) revert NotOpen();
        if (block.number > m.nStar + D.WINDOW) revert WindowClosed();
        if (!m.ok) revert Refused();
        latest.state = NONE;
        o = abi.decode(
            poolManager.unlock(abi.encode(A_EXECUTE, abi.encode(m.tickLower, m.tickUpper, m.refTick, m.bid))), (ExecOut)
        );
        IRefereeHook(hook).recordMove(m.sRef, m.vPre);
        emit Executed(_id(c), m.nStar, o);
    }

    /// @notice Anyone: closes the vault's race past its horizon and accrues pay or claws it back.
    function accrue() external locked {
        _accrue();
    }

    /// @notice The vault's own call from `withdraw`: settles and accrues inside `try`, so it cannot block an exit.
    function accrueFor() external {
        if (msg.sender != address(this)) revert NotManager();
        _accrue();
    }

    /// @notice Anyone: settles and accrues first, then moves vested pay shares to the curator.
    function releasePay() external locked {
        _accrue();
        _release(block.timestamp);
    }

    function unlockCallback(bytes calldata raw) external returns (bytes memory r) {
        if (msg.sender != address(poolManager)) revert NotManager();
        (uint8 act, bytes memory data) = abi.decode(raw, (uint8, bytes));
        address to;
        uint256 h0;
        uint256 h1;
        if (act == A_WITHDRAW) {
            (to, h0, h1) = _cbWithdraw(data);
            r = abi.encode(h0, h1);
        } else if (act == A_DEPOSIT) {
            r = _cbDeposit(data);
        } else if (act == A_EXECUTE) {
            r = abi.encode(_cbExecute(data));
        } else {
            (address payer, uint128 l) = abi.decode(data, (address, uint128));
            _modify(0, int256(uint256(l)));
            pos[0].liquidity = l;
            _payLaunch(payer, currency0);
            _payLaunch(payer, currency1);
            return "";
        }
        _settleClaims(to, h0, h1);
    }

    function _cbWithdraw(bytes memory data) internal returns (address, uint256, uint256) {
        (address to, uint256 shares, uint256 s) = abi.decode(data, (address, uint256, uint256));
        uint256[4] memory a;
        for (uint256 k; k < 2; k++) {
            Position memory p = pos[k];
            if (p.liquidity == 0) continue;
            uint128 d = uint128(FullMath.mulDiv(p.liquidity, shares, s));
            (BalanceDelta cd, BalanceDelta fd) = _modify(k, -int256(uint256(d)));
            a[0] += uint256(int256(cd.amount0()) - int256(fd.amount0()));
            a[1] += uint256(int256(cd.amount1()) - int256(fd.amount1()));
            a[2] += uint256(int256(fd.amount0()));
            a[3] += uint256(int256(fd.amount1()));
            pos[k].liquidity = p.liquidity - d;
        }
        uint256 o0 = a[0] + FullMath.mulDiv(uint256(idle0) + a[2], shares, s);
        uint256 o1 = a[1] + FullMath.mulDiv(uint256(idle1) + a[3], shares, s);
        return (to, o0, o1);
    }

    function _cbDeposit(bytes memory data) internal returns (bytes memory) {
        (address payer, uint256 shares, uint256 s, uint256 max0, uint256 max1) =
            abi.decode(data, (address, uint256, uint256, uint256, uint256));
        uint256[4] memory a;
        for (uint256 k; k < 2; k++) {
            Position memory p = pos[k];
            if (p.liquidity == 0) continue;
            uint256 d = FullMath.mulDivRoundingUp(p.liquidity, shares, s);
            if (d + p.liquidity > type(uint128).max) revert BadShares();
            (BalanceDelta cd, BalanceDelta fd) = _modify(k, int256(d));
            a[0] += uint256(int256(fd.amount0()) - int256(cd.amount0()));
            a[1] += uint256(int256(fd.amount1()) - int256(cd.amount1()));
            a[2] += uint256(int256(fd.amount0()));
            a[3] += uint256(int256(fd.amount1()));
            pos[k].liquidity = uint128(p.liquidity + d);
        }
        uint256 i0 = a[0] + FullMath.mulDivRoundingUp(uint256(idle0) + a[2], shares, s);
        uint256 i1 = a[1] + FullMath.mulDivRoundingUp(uint256(idle1) + a[3], shares, s);
        if (i0 > max0 || i1 > max1) revert Slippage();
        _payIn(payer, currency0, i0);
        _payIn(payer, currency1, i1);
        return abi.encode(i0, i1);
    }

    function _cbExecute(bytes memory data) internal returns (ExecOut memory o) {
        int24 ref;
        bool bid;
        (o.tickLower, o.tickUpper, ref, bid) = abi.decode(data, (int24, int24, int24, bool));
        (uint160 s, int24 t,,) = poolManager.getSlot0(poolId);
        (uint256 x0, uint256 x1) = _burnAll();
        pos[0] = Position(o.tickLower, o.tickUpper, 0);
        _mint(o, s, [t, ref], bid, x0, x1);
    }

    function _mint(ExecOut memory o, uint160 s, int24[2] memory ticks, bool bid, uint256 x0, uint256 x1) internal {
        uint256 total = M.value1(x0, x1, s);
        o.liquidity = planner.liquidityAt(s, o.tickLower, o.tickUpper, x0, x1);
        if (o.liquidity != 0) {
            pos[0].liquidity = o.liquidity;
            (BalanceDelta md,) = _modify(0, int256(uint256(o.liquidity)));
            x0 = uint256(int256(x0) + md.amount0());
            x1 = uint256(int256(x1) + md.amount1());
        }
        uint256 rest = M.value1(x0, x1, s);
        uint256 left = bid ? rest : _placeSide(o, ticks, x0, x1, s);
        _setSpan(o, (total - rest) * SPAN_SHARE >= total, (rest - left) * SPAN_SHARE >= total);
    }

    function _placeSide(ExecOut memory o, int24[2] memory ticks, uint256 x0, uint256 x1, uint160 s)
        internal
        returns (uint256)
    {
        (o.sideLower, o.sideUpper, o.sideLiquidity) =
            planner.side(tickSpacing, ticks[0], ticks[1], o.tickLower, o.tickUpper, x0, x1, o.liquidity);
        if (o.sideLiquidity != 0) {
            pos[1] = Position(o.sideLower, o.sideUpper, o.sideLiquidity);
            (BalanceDelta d,) = _modify(1, int256(uint256(o.sideLiquidity)));
            x0 = uint256(int256(x0) + d.amount0());
            x1 = uint256(int256(x1) + d.amount1());
        }
        return M.value1(x0, x1, s);
    }

    function _setSpan(ExecOut memory o, bool mainCounts, bool sideCounts) internal {
        bool a = o.liquidity != 0 && mainCounts;
        bool b = o.sideLiquidity != 0 && sideCounts;
        if (!a && !b) return;
        spanLo = a && (!b || o.tickLower < o.sideLower) ? o.tickLower : o.sideLower;
        spanHi = a && (!b || o.tickUpper > o.sideUpper) ? o.tickUpper : o.sideUpper;
    }

    function _burnAll() internal returns (uint256 x0, uint256 x1) {
        x0 = idle0;
        x1 = idle1;
        if (x0 != 0) poolManager.burn(address(this), currency0.toId(), x0);
        if (x1 != 0) poolManager.burn(address(this), currency1.toId(), x1);
        (idle0, idle1) = (0, 0);
        for (uint256 k; k < 2; k++) {
            uint128 l = pos[k].liquidity;
            if (l == 0) continue;
            (BalanceDelta cd,) = _modify(k, -int256(uint256(l)));
            x0 += uint256(int256(cd.amount0()));
            x1 += uint256(int256(cd.amount1()));
            pos[k].liquidity = 0;
        }
    }

    function _commit(int24 lo, int24 hi, bool full) internal {
        if (msg.sender != curator) revert NotCurator();
        if (totalSupply == 0) revert NotLaunched();
        (int256 cum,) = _settleDue();
        if (
            !full
                && (
                    lo >= 0 || hi <= 0 || lo % tickSpacing != 0 || hi % tickSpacing != 0
                        || int256(hi) - int256(lo) > int256(maxWidth)
                )
        ) revert BadRange();
        _payFrom(cum);
        commitSupply = totalSupply;
        uint32 nonce = latest.nonce + 1;
        latest = Commit(uint40(block.number), nonce, lo, hi, PENDING, full);
        IRefereeHook(hook).arm(lo, hi, full, block.number + D.LAPSE);
        emit Committed(D.commitId(address(this), nonce, block.number), block.number, lo, hi, full);
    }

    function _id(Commit memory c) internal view returns (bytes32) {
        return D.commitId(address(this), c.nonce, c.at);
    }

    function _modify(uint256 k, int256 delta) internal returns (BalanceDelta, BalanceDelta) {
        Position memory p = pos[k];
        return poolManager.modifyLiquidity(
            poolKey(),
            ModifyLiquidityParams({
                tickLower: p.tickLower,
                tickUpper: p.tickUpper,
                liquidityDelta: delta,
                salt: bytes32(k)
            }),
            ""
        );
    }

    function _settleClaims(address to, uint256 h0, uint256 h1) internal {
        idle0 = uint128(_claims(currency0, h0, idle0));
        idle1 = uint128(_claims(currency1, h1, idle1));
        _payOut(currency0, to, h0);
        _payOut(currency1, to, h1);
    }

    function _claims(Currency c, uint256 h, uint256 i) internal returns (uint256) {
        int256 d = poolManager.currencyDelta(address(this), c) - int256(h);
        if (d > 0) poolManager.mint(address(this), c.toId(), uint256(d));
        else if (d < 0) poolManager.burn(address(this), c.toId(), uint256(-d));
        return uint256(int256(i) + d);
    }

    function _payLaunch(address payer, Currency c) internal {
        int256 d = poolManager.currencyDelta(address(this), c);
        if (d < 0) _payIn(payer, c, uint256(-d));
    }

    function _payIn(address payer, Currency c, uint256 amt) internal {
        if (amt == 0) return;
        if (c.isAddressZero()) {
            uint256 b;
            assembly ("memory-safe") {
                b := tload(T_VAL)
            }
            if (amt > b) revert TransferFailed();
            assembly ("memory-safe") {
                tstore(T_VAL, sub(b, amt))
            }
            poolManager.settle{value: amt}();
            return;
        }
        poolManager.sync(c);
        address token = Currency.unwrap(c);
        if (totalSupply == 0) {
            IVaultFactory(deployer).pull(token, payer, address(poolManager), amt);
        } else {
            (bool ok, bytes memory r) =
                token.call(abi.encodeCall(IERC20Minimal.transferFrom, (payer, address(poolManager), amt)));
            if (!ok || (r.length != 0 && !abi.decode(r, (bool))) || token.code.length == 0) revert TransferFailed();
        }
        if (poolManager.settle() < amt) revert TransferFailed();
    }

    function _payOut(Currency c, address to, uint256 amt) internal {
        if (amt == 0) return;
        try poolManager.take(c, to, amt) {}
        catch {
            poolManager.mint(to, c.toId(), amt);
        }
    }

    function _refund(address to, uint256 base) internal {
        uint256 b = address(this).balance;
        if (b <= base) return;
        (bool ok,) = to.call{value: b - base}("");
        if (!ok) revert TransferFailed();
    }

    function _slots() internal view returns (bytes32[] memory s) {
        s = new bytes32[](2);
        s[0] = bytes32(hookBase + L.O_RACE);
        s[1] = bytes32(L.series(address(this)));
    }

    function _settleDue() internal returns (int256 cum, uint256 markStart) {
        bytes32[] memory s = _slots();
        bytes32[] memory v = IRefereeHook(hook).sloads(s);
        uint256 r0 = uint256(v[0]);
        if ((r0 >> L.R_FLAGS) & L.F_OPEN != 0) {
            if (block.timestamp >= uint40(r0 >> L.R_END)) {
                IRefereeHook(hook).settle(address(this));
                v = IRefereeHook(hook).sloads(s);
            } else {
                markStart = uint40(r0 >> L.R_MARK_START);
            }
        }
        cum = int120(uint120(uint256(v[1])));
    }

    function _accrue() internal {
        (int256 cum,) = _settleDue();
        _payFrom(cum);
    }

    function _payFrom(int256 cum) internal {
        PayState memory ps = pay;
        int256 mark = ps.mark;
        int256 last = ps.lastCum;
        if (cum == last) return;
        (uint256 until, uint256 n) = planner.clawUntil(hook, address(this), cardsPaid);
        cardsPaid = n;
        uint256 got = _clawback(PayMath.clawWant(last, cum), until);
        (int256 m, uint256 v) = PayMath.next(mark, cum, got);
        if (v != 0) _mintPay(v);
        pay = PayState(int128(m), int128(cum));
    }

    function _mintPay(uint256 v) internal {
        uint256 sup = totalSupply < commitSupply ? totalSupply : commitSupply;
        uint256 sh = FullMath.mulDiv(sup, v, PayMath.ONE - v);
        if (sh > sup / MAX_MINT) sh = sup / MAX_MINT;
        if (sh == 0) return;
        uint256 w = block.timestamp / 1 weeks;
        uint256 i = w % TRANCHES;
        uint256 rem = trShares[i];
        uint256 m = trMeta[i];
        bool same = rem != 0 && uint16(m >> 160) == w;
        uint256 paid = FullMath.mulDivRoundingUp(sh, PayMath.ONE, sup + sh);
        if (paid > v) paid = v;
        totalSupply += sh;
        balanceOf[address(this)] += sh;
        if (!same) {
            if (rem != 0) _vest(rem);
            (rem, m) = (0, (((w + 1) * 1 weeks) << 128) | (w << 160));
        }
        trShares[i] = rem + sh;
        trMeta[i] = m + paid;
        emit PayAccrued(paid, sh);
    }

    function _release(uint256 until) internal {
        (uint256[TRANCHES] memory s2, uint256[TRANCHES] memory m2, uint256 total) =
            planner.vest(trShares, trMeta, until);
        _setTranches(s2, m2);
        if (total != 0) _vest(total);
    }

    function _setTranches(uint256[TRANCHES] memory s2, uint256[TRANCHES] memory m2) internal {
        for (uint256 i; i < TRANCHES; i++) {
            if (s2[i] != trShares[i]) trShares[i] = s2[i];
            if (m2[i] != trMeta[i]) trMeta[i] = m2[i];
        }
    }

    function _clawback(uint256 want, uint256 until) internal returns (uint256 got) {
        if (want == 0) return 0;
        _release(until);
        uint256 burned;
        uint256[TRANCHES] memory s2;
        uint256[TRANCHES] memory m2;
        (s2, m2, got, burned) = planner.claw(trShares, trMeta, want, until);
        _setTranches(s2, m2);
        if (burned != 0) {
            balanceOf[address(this)] -= burned;
            totalSupply -= burned;
            emit PayClawedBack(got, burned);
        }
    }

    function _vest(uint256 amt) internal {
        balanceOf[address(this)] -= amt;
        balanceOf[curator] += amt;
        emit PayVested(amt);
    }
}
