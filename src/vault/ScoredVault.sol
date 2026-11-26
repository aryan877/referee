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
import {IRefereeSource} from "../interfaces/IRefereeSource.sol";
import {IRefereeVault} from "../interfaces/IRefereeVault.sol";
import {IScoredVault} from "../interfaces/IScoredVault.sol";
import {IRefereeHook} from "../interfaces/IRefereeHook.sol";
import {IVaultFactory} from "../interfaces/IVaultFactory.sol";
import {Layout} from "../core/libraries/Layout.sol";
import {RangeMath} from "../core/libraries/RangeMath.sol";
import {DrawLib} from "./libraries/DrawLib.sol";
import {PayMath} from "./libraries/PayMath.sol";
import {Transient} from "../core/libraries/Transient.sol";
import {VaultPlanner} from "./VaultPlanner.sol";

contract ScoredVault is IUnlockCallback, IRefereeSource, IRefereeVault, IScoredVault {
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
    error Fired();
    error NotFired();
    error OverCap();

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

    /// @notice The pool launched with the first range and its shares.
    event Launched(int24 tickLower, int24 tickUpper, uint128 liquidity, uint256 shares);
    /// @notice `owner` minted `shares` for `amount0` and `amount1`.
    event Deposited(address indexed owner, uint256 shares, uint256 amount0, uint256 amount1);
    /// @notice `owner` burned `shares` for `amount0` and `amount1`.
    event Withdrawn(address indexed owner, uint256 shares, uint256 amount0, uint256 amount1);
    /// @notice The curator committed a move, `full` for full range; its draw counts from `commitBlock`.
    event Committed(bytes32 indexed id, uint256 commitBlock, int24 lowerOffset, int24 upperOffset, bool full);
    /// @notice A commit lapsed: its window passed without a move.
    event Lapsed(bytes32 indexed id);
    /// @notice A commit whose window the price refused got a fresh draw under the id `next`.
    event Redrawn(bytes32 indexed id, bytes32 indexed next);
    /// @notice The committed move ran in drawn block `nStar`.
    event Executed(bytes32 indexed id, uint256 nStar, ExecOut out);
    /// @notice Pay of `fraction` of the vault (1e18) was minted as `shares` into this week's tranche.
    event PayAccrued(uint256 fraction, uint256 shares);
    /// @notice A loss clawed back `fraction` of the vault by burning `shares` of unvested pay.
    event PayClawedBack(uint256 fraction, uint256 shares);
    /// @notice `shares` of pay vested to the curator.
    event PayVested(uint256 shares);
    /// @notice The curator was fired at `drawdown` below its record's best; both ranges now sit idle as these claims.
    event CuratorFired(uint256 drawdown, uint256 idle0, uint256 idle1);

    uint8 internal constant ACTION_LAUNCH = 1;
    uint8 internal constant ACTION_DEPOSIT = 2;
    uint8 internal constant ACTION_WITHDRAW = 3;
    uint8 internal constant ACTION_EXECUTE = 4;
    uint8 internal constant ACTION_PARK = 5;
    uint8 internal constant COMMIT_NONE = 0;
    uint8 internal constant COMMIT_PENDING = 1;
    /// @notice The curator's share of a counted gain, in pips.
    uint256 public constant PAY_PIPS = PayMath.PAY_PIPS;
    /// @notice The drawdown at which the curator is fired: 3% of the holding (1e18 is the whole holding).
    uint256 public constant FIRE_DRAWDOWN = 3e16;
    /// @notice Capacity per launch share: an unproven curator manages at most ten times its own seed.
    uint256 public constant CAP_PER_SEED = 10;
    /// @notice Capacity per pay share kept: a counted gain opens twenty times its size in capacity.
    uint256 public constant CAP_PER_PAY = 100;
    uint256 internal constant DEAD_SHARES = 1e6;
    address internal constant DEAD = address(0xdEaD);
    uint256 internal constant PIPS = 1e6;
    uint256 internal constant TRANCHES = 14;
    uint256 internal constant PAY_CAP_DIVISOR = 100;
    uint24 internal constant MIN_FEE = 500;
    uint256 internal constant HORIZON_PER_STEP_TICK = 180;
    uint256 internal constant MIN_STEP = 40;
    uint256 internal constant MAX_STEP = 1000;
    uint256 internal constant SPAN_DUST_DIVISOR = 8;
    uint256 internal constant TS_LOCK = 0x5e01;
    uint256 internal constant TS_VALUE = 0x5e02;

    /// @notice The Uniswap v4 PoolManager.
    IPoolManager public immutable poolManager;
    /// @notice The Referee hook that scores this vault.
    address public immutable hook;
    /// @notice The read-only planner that holds the vault's guards and schedules.
    VaultPlanner public immutable planner;
    /// @notice The only address that may commit and execute moves; paid in vested shares.
    address public immutable curator;
    /// @notice The factory that deployed and launched the vault.
    address public immutable deployer;
    Currency internal immutable currency0;
    Currency internal immutable currency1;
    uint24 internal immutable fee;
    int24 internal immutable tickSpacing;
    uint32 internal immutable horizon;
    uint32 internal immutable markWindow;
    /// @notice Widest committed range, in ticks.
    int24 public immutable maxWidth;
    /// @notice Farthest, in ticks, spot may be from the span of the last holding before a move only bids.
    int24 public immutable maxStep;
    /// @notice The pool the vault launched.
    PoolId public immutable poolId;
    uint256 internal immutable hookPool;

    /// @notice Shares outstanding, including dead shares and unvested pay held by the vault.
    uint256 public totalSupply;
    /// @notice Shares by holder; shares are not transferable.
    mapping(address => uint256) public balanceOf;
    Position[2] internal ranges;
    /// @notice The vault's ERC-6909 claim on currency0.
    uint128 public idle0;
    /// @notice The vault's ERC-6909 claim on currency1.
    uint128 public idle1;
    Commit internal lastCommit;
    PayState internal payMarks;
    uint256[TRANCHES] internal trancheShares;
    uint256[TRANCHES] internal trancheMeta;
    uint256 internal cardsSeen;
    /// @notice The supply at the last commit, less exits since: pay is minted on at most this.
    uint256 public commitSupply;
    /// @notice Lower tick of the span of the last holding.
    int24 public spanLo;
    /// @notice Upper tick of the span of the last holding.
    int24 public spanHi;
    /// @notice How far the curator's record sits below its best, 1e18 the whole holding: a loss adds its loss against the
    ///         twin's fair share, at most 1% a race; a counted gain takes it back down, never below zero; a lapse adds
    ///         nothing. Frozen once it reaches `FIRE_DRAWDOWN`.
    uint64 public drawdown;
    /// @notice Whether `fire` has burned both ranges into idle claims.
    bool public parked;
    uint128 internal capBase;
    /// @notice Pay shares minted less pay shares clawed back: vesting keeps them, a claw-back takes them away.
    uint128 public payKept;

    constructor(Config memory c) {
        if (
            c.curator == address(0) || c.hook == address(0) || address(c.poolManager) == address(0)
                || address(c.planner) == address(0) || Currency.unwrap(c.currency0) >= Currency.unwrap(c.currency1)
                || c.fee < MIN_FEE || c.fee > LPFeeLibrary.MAX_LP_FEE || c.tickSpacing < TickMath.MIN_TICK_SPACING
                || c.tickSpacing > TickMath.MAX_TICK_SPACING || !Layout.validWindows(c.horizon, c.markWindow)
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
        uint256 step = c.horizon / HORIZON_PER_STEP_TICK;
        if (step < MIN_STEP) step = MIN_STEP;
        if (step > MAX_STEP) step = MAX_STEP;
        uint256 twoSpacings = 2 * uint256(int256(c.tickSpacing));
        maxStep = int24(int256(step > twoSpacings ? step : twoSpacings));
        PoolId id = PoolKey(c.currency0, c.currency1, c.fee, c.tickSpacing, IHooks(c.hook)).toId();
        poolId = id;
        hookPool = Layout.poolSlot(PoolId.unwrap(id));
    }

    modifier locked() {
        _enter();
        _;
        Transient.store(TS_LOCK, 0);
    }

    function _enter() internal {
        if (Transient.load(TS_LOCK) != 0) revert Reentered();
        Transient.store(TS_LOCK, 1);
        Transient.store(TS_VALUE, msg.value);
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
    function positions(address) external view returns (address, PositionRef[] memory refs) {
        uint256 n = (ranges[0].liquidity != 0 ? 1 : 0) + (ranges[1].liquidity != 0 ? 1 : 0);
        refs = new PositionRef[](n);
        uint256 j;
        for (uint256 k; k < 2; k++) {
            Position memory p = ranges[k];
            if (p.liquidity != 0) refs[j++] = PositionRef(p.tickLower, p.tickUpper, bytes32(k));
        }
        return (address(this), refs);
    }

    /// @notice The vault's ERC-6909 claims on the pool's two currencies.
    function idle(address) external view returns (uint256, uint256) {
        return (idle0, idle1);
    }

    /// @notice Depositors keep every fee; payMarks is minted separately.
    function keptPips(address) external pure returns (uint24) {
        return uint24(PIPS);
    }

    /// @notice One of the vault's two positions.
    function position(uint256 k) external view returns (Position memory) {
        return ranges[k];
    }

    /// @notice The lastCommit commit and its state (0 none, 1 pending).
    function commitment() external view returns (Commit memory) {
        return lastCommit;
    }

    /// @notice Whether the curator is fired: its record is `FIRE_DRAWDOWN` below its best. Commits and deposits are
    ///         refused from then on, and nothing undoes it.
    function fired() public view returns (bool) {
        return drawdown >= FIRE_DRAWDOWN;
    }

    /// @notice The most shares a deposit may take the supply to: ten times the launch shares plus a hundred for each pay
    ///         share the curator has earned and kept. Exits never read it.
    function capacity() public view returns (uint256) {
        return uint256(capBase) + CAP_PER_PAY * uint256(payKept);
    }

    /// @notice Whether a commit is pending: from the commit, across any queued fresh draw, until the move or the lapse
    ///         block.
    function commitPending() public view returns (bool) {
        Commit memory c = lastCommit;
        return c.state == COMMIT_PENDING && block.number < uint256(c.at) + DrawLib.LAPSE;
    }

    /// @notice Id of the lastCommit commit; its draw reads only parent hashes and this id.
    function commitId() public view returns (bytes32) {
        return DrawLib.commitId(address(this), lastCommit.nonce, lastCommit.at);
    }

    /// @notice The payMarks mark and the series level last seen.
    function payState() external view returns (int256 mark, int256 lastCum) {
        return (payMarks.mark, payMarks.lastCum);
    }

    /// @notice One weekly payMarks tranche: unvested shares, their payMarks fraction, last vesting time and week.
    function tranche(uint256 i) external view returns (uint256 shares, uint256 fraction, uint256 last, uint256 week) {
        uint256 meta = trancheMeta[i];
        return (trancheShares[i], uint128(meta), uint32(meta >> 128), uint16(meta >> 160));
    }

    /// @notice Whether a commit is pending, whether its window is open, its drawn block and the block from which it
    ///         lapses.
    function window() external view returns (bool pending, bool open, uint256 drawnBlock, uint256 lapseBlock) {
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
        uint256 balanceBefore = address(this).balance - msg.value;
        if (msg.sender != deployer) revert NotDeployer();
        if (totalSupply != 0) revert AlreadyLaunched();
        if (
            liquidity <= 2 * DEAD_SHARES || tickLower >= tickUpper || tickLower % tickSpacing != 0
                || tickUpper % tickSpacing != 0 || tickLower < TickMath.minUsableTick(tickSpacing)
                || tickUpper > TickMath.maxUsableTick(tickSpacing)
        ) revert BadRange();
        poolManager.initialize(poolKey(), sqrtPriceX96);
        lastCommit.at = uint40(block.number);
        ranges[0] = Position(tickLower, tickUpper, 0);
        (spanLo, spanHi) = (tickLower, tickUpper);
        poolManager.unlock(abi.encode(ACTION_LAUNCH, abi.encode(payer, liquidity)));
        shares = liquidity - DEAD_SHARES;
        totalSupply = liquidity;
        commitSupply = liquidity;
        uint256 cap = CAP_PER_SEED * uint256(liquidity);
        capBase = cap > type(uint128).max ? type(uint128).max : uint128(cap);
        balanceOf[DEAD] = DEAD_SHARES;
        balanceOf[payer] = shares;
        IRefereeHook(hook).recordMove(sqrtPriceX96, 0);
        _refund(payer, balanceBefore);
        emit Launched(tickLower, tickUpper, liquidity, shares);
    }

    /// @notice Mints `shares` for a pro rata slice of every position and of the claims, rounded up, after settling a due
    ///         race and accruing payMarks; a running race is scored with the vault at its size at the move and needs nothing
    ///         from it. Refused while a commit is pending (`commitPending`), from the start of a race's mark window
    ///         until it closes, and with spot past 1 + min(fee / 4, 0.6%) / 2 in square-root price from this block's
    ///         opening price. A price held across a block boundary passes that check: `max0` and `max1` must come from
    ///         a fresh quote. Refused once the curator is fired, and past `capacity`.
    function deposit(uint256 shares, uint256 max0, uint256 max1)
        external
        payable
        locked
        returns (uint256 amount0, uint256 amount1)
    {
        uint256 balanceBefore = address(this).balance - msg.value;
        if (shares == 0) revert BadShares();
        if (totalSupply == 0) revert NotLaunched();
        if (commitPending()) revert CommitPending();
        (uint160 sqrtPrice,,,) = poolManager.getSlot0(poolId);
        if (!planner.guard(sqrtPrice, planner.openPrice(hook, poolId, block.number), fee / 4)) revert Refused();
        (int256 cum, uint256 markStart) = _settleDue();
        if (markStart != 0 && block.timestamp >= markStart) revert MarkWindow();
        _payFrom(cum);
        if (fired()) revert Fired();
        uint256 supply = totalSupply;
        if (supply + shares > capacity()) revert OverCap();
        (amount0, amount1) = abi.decode(
            poolManager.unlock(abi.encode(ACTION_DEPOSIT, abi.encode(msg.sender, shares, supply, max0, max1))),
            (uint256, uint256)
        );
        balanceOf[msg.sender] += shares;
        totalSupply = supply + shares;
        _refund(msg.sender, balanceBefore);
        emit Deposited(msg.sender, shares, amount0, amount1);
    }

    /// @notice Burns `shares` for a pro rata slice of every position, its fees and the claims, rounded down, after
    ///         settling a due race and accruing payMarks; the referee is only called inside `try`, so it cannot block it.
    function withdraw(uint256 shares, uint256 min0, uint256 min1)
        external
        locked
        returns (uint256 amount0, uint256 amount1)
    {
        uint256 balance = balanceOf[msg.sender];
        if (shares == 0 || shares > balance) revert BadShares();
        try this.accrueFor() {} catch {}
        balance = balanceOf[msg.sender];
        if (shares > balance) revert BadShares();
        uint256 supply = totalSupply;
        balanceOf[msg.sender] = balance - shares;
        totalSupply = supply - shares;
        if (supply - shares < commitSupply) commitSupply = supply - shares;
        (amount0, amount1) = abi.decode(
            poolManager.unlock(abi.encode(ACTION_WITHDRAW, abi.encode(msg.sender, shares, supply))), (uint256, uint256)
        );
        if (amount0 < min0 || amount1 < min1) revert Slippage();
        emit Withdrawn(msg.sender, shares, amount0, amount1);
    }

    /// @notice Curator only: commits a move to [centre + lowerOffset, centre + upperOffset], centred on its window's
    ///         opening price. Only with no race and no pending commit: a vault moves at most once per race. Refused once
    ///         the curator is fired.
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
        Commit memory committed = lastCommit;
        if (committed.state == COMMIT_NONE) revert NoCommit();
        if (block.number < uint256(committed.at) + DrawLib.LAPSE) revert TooEarly();
        IRefereeHook(hook).lapse();
        lastCommit.state = COMMIT_NONE;
        emit Lapsed(_idOf(committed));
    }

    /// @notice A commit queues a fresh draw instead of lapsing only when, from the last block of its drawn window until
    ///         its lapse block, the referee's ring of block-open prices shows its reference within 120 ticks of the
    ///         commit tick and every block of the window after the drawn one opening too far from that reference for
    ///         the execute guards to pass at any price in that block; any other commit lapses exactly as today. Anyone
    ///         may call it; the fresh draw counts from this block, the offsets and commit tick stay, and the lapse
    ///         block moves with it (`VaultPlanner.refused`).
    function redraw() external locked {
        Commit memory committed = lastCommit;
        if (!planner.refused(address(this))) revert NotRefused();
        uint32 nonce = committed.nonce + 1;
        lastCommit = Commit(
            uint40(block.number), nonce, committed.lowerOffset, committed.upperOffset, COMMIT_PENDING, committed.full
        );
        IRefereeHook(hook).rearm(block.number + DrawLib.LAPSE);
        emit Redrawn(_idOf(committed), DrawLib.commitId(address(this), nonce, block.number));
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
        Commit memory committed = lastCommit;
        if (committed.state == COMMIT_NONE) revert NoCommit();
        if (block.number >= uint256(committed.at) + DrawLib.LAPSE) revert WindowClosed();
        VaultPlanner.Move memory move = planner.plan(address(this));
        if (move.drawnBlock == 0) revert NotOpen();
        if (block.number > move.drawnBlock + DrawLib.WINDOW) revert WindowClosed();
        if (!move.ok) revert Refused();
        lastCommit.state = COMMIT_NONE;
        o = abi.decode(
            poolManager.unlock(
                abi.encode(ACTION_EXECUTE, abi.encode(move.tickLower, move.tickUpper, move.refTick, move.bidOnly))
            ),
            (ExecOut)
        );
        IRefereeHook(hook).recordMove(move.sqrtRef, move.valueBefore);
        emit Executed(_idOf(committed), move.drawnBlock, o);
    }

    /// @notice Anyone: closes the vault's race past its horizon and accrues payMarks or claws it back.
    function accrue() external locked {
        _accrue();
    }

    /// @notice The vault's own call from `withdraw`: settles and accrues inside `try`, so it cannot block an exit.
    function accrueFor() external {
        if (msg.sender != address(this)) revert NotManager();
        _accrue();
    }

    /// @notice Anyone: settles and accrues first, then moves vested payMarks shares to the curator.
    function releasePay() external locked {
        _accrue();
        _release(block.timestamp);
    }

    /// @notice Anyone, once the curator is fired: settles and accrues, then burns both ranges and keeps everything as
    ///         ERC-6909 claims. Nothing places them again; every holder exits with its share of the claims. Once.
    function fire() external locked {
        _accrue();
        if (!fired() || parked) revert NotFired();
        parked = true;
        poolManager.unlock(abi.encode(ACTION_PARK, ""));
        emit CuratorFired(drawdown, idle0, idle1);
    }

    /// @notice The PoolManager's callback for the vault's launch, deposit, withdraw, move and parking.
    function unlockCallback(bytes calldata raw) external returns (bytes memory r) {
        if (msg.sender != address(poolManager)) revert NotManager();
        (uint8 action, bytes memory data) = abi.decode(raw, (uint8, bytes));
        address to;
        uint256 out0;
        uint256 out1;
        if (action == ACTION_WITHDRAW) {
            (to, out0, out1) = _onWithdraw(data);
            r = abi.encode(out0, out1);
        } else if (action == ACTION_DEPOSIT) {
            r = _onDeposit(data);
        } else if (action == ACTION_EXECUTE) {
            r = abi.encode(_onExecute(data));
        } else if (action == ACTION_PARK) {
            _burnAll();
        } else {
            (address payer, uint128 liquidity) = abi.decode(data, (address, uint128));
            _modify(0, int256(uint256(liquidity)));
            ranges[0].liquidity = liquidity;
            _payLaunch(payer, currency0);
            _payLaunch(payer, currency1);
            return "";
        }
        _settleClaims(to, out0, out1);
    }

    function _onWithdraw(bytes memory data) internal returns (address, uint256, uint256) {
        (address to, uint256 shares, uint256 supply) = abi.decode(data, (address, uint256, uint256));
        (uint256 principal0, uint256 principal1, uint256 fees0, uint256 fees1) = (0, 0, 0, 0);
        for (uint256 k; k < 2; k++) {
            Position memory p = ranges[k];
            if (p.liquidity == 0) continue;
            uint128 burned = uint128(FullMath.mulDiv(p.liquidity, shares, supply));
            (BalanceDelta callerDelta, BalanceDelta feesDelta) = _modify(k, -int256(uint256(burned)));
            principal0 += uint256(int256(callerDelta.amount0()) - int256(feesDelta.amount0()));
            principal1 += uint256(int256(callerDelta.amount1()) - int256(feesDelta.amount1()));
            fees0 += uint256(int256(feesDelta.amount0()));
            fees1 += uint256(int256(feesDelta.amount1()));
            ranges[k].liquidity = p.liquidity - burned;
        }
        uint256 out0 = principal0 + FullMath.mulDiv(uint256(idle0) + fees0, shares, supply);
        uint256 out1 = principal1 + FullMath.mulDiv(uint256(idle1) + fees1, shares, supply);
        return (to, out0, out1);
    }

    function _onDeposit(bytes memory data) internal returns (bytes memory) {
        (address payer, uint256 shares, uint256 supply, uint256 max0, uint256 max1) =
            abi.decode(data, (address, uint256, uint256, uint256, uint256));
        (uint256 principal0, uint256 principal1, uint256 fees0, uint256 fees1) = (0, 0, 0, 0);
        for (uint256 k; k < 2; k++) {
            Position memory p = ranges[k];
            if (p.liquidity == 0) continue;
            uint256 added = FullMath.mulDivRoundingUp(p.liquidity, shares, supply);
            if (added + p.liquidity > type(uint128).max) revert BadShares();
            (BalanceDelta callerDelta, BalanceDelta feesDelta) = _modify(k, int256(added));
            principal0 += uint256(int256(feesDelta.amount0()) - int256(callerDelta.amount0()));
            principal1 += uint256(int256(feesDelta.amount1()) - int256(callerDelta.amount1()));
            fees0 += uint256(int256(feesDelta.amount0()));
            fees1 += uint256(int256(feesDelta.amount1()));
            ranges[k].liquidity = uint128(p.liquidity + added);
        }
        uint256 in0 = principal0 + FullMath.mulDivRoundingUp(uint256(idle0) + fees0, shares, supply);
        uint256 in1 = principal1 + FullMath.mulDivRoundingUp(uint256(idle1) + fees1, shares, supply);
        if (in0 > max0 || in1 > max1) revert Slippage();
        _payIn(payer, currency0, in0);
        _payIn(payer, currency1, in1);
        return abi.encode(in0, in1);
    }

    function _onExecute(bytes memory data) internal returns (ExecOut memory o) {
        int24 refTick;
        bool bid;
        (o.tickLower, o.tickUpper, refTick, bid) = abi.decode(data, (int24, int24, int24, bool));
        (uint160 sqrtPrice, int24 tick,,) = poolManager.getSlot0(poolId);
        (uint256 amount0, uint256 amount1) = _burnAll();
        ranges[0] = Position(o.tickLower, o.tickUpper, 0);
        _mint(o, sqrtPrice, tick, refTick, bid, amount0, amount1);
    }

    function _mint(
        ExecOut memory o,
        uint160 sqrtPrice,
        int24 spotTick,
        int24 refTick,
        bool bid,
        uint256 amount0,
        uint256 amount1
    ) internal {
        uint256 total = RangeMath.valueInToken1(amount0, amount1, sqrtPrice);
        o.liquidity = planner.liquidityAt(sqrtPrice, o.tickLower, o.tickUpper, amount0, amount1);
        if (o.liquidity != 0) {
            ranges[0].liquidity = o.liquidity;
            (BalanceDelta minted,) = _modify(0, int256(uint256(o.liquidity)));
            amount0 = uint256(int256(amount0) + minted.amount0());
            amount1 = uint256(int256(amount1) + minted.amount1());
        }
        uint256 rest = RangeMath.valueInToken1(amount0, amount1, sqrtPrice);
        uint256 left = bid ? rest : _placeSide(o, spotTick, refTick, amount0, amount1, sqrtPrice);
        _setSpan(o, (total - rest) * SPAN_DUST_DIVISOR >= total, (rest - left) * SPAN_DUST_DIVISOR >= total);
    }

    function _placeSide(
        ExecOut memory o,
        int24 spotTick,
        int24 refTick,
        uint256 amount0,
        uint256 amount1,
        uint160 sqrtPrice
    ) internal returns (uint256) {
        (o.sideLower, o.sideUpper, o.sideLiquidity) =
            planner.side(tickSpacing, spotTick, refTick, o.tickLower, o.tickUpper, amount0, amount1, o.liquidity);
        if (o.sideLiquidity != 0) {
            ranges[1] = Position(o.sideLower, o.sideUpper, o.sideLiquidity);
            (BalanceDelta added,) = _modify(1, int256(uint256(o.sideLiquidity)));
            amount0 = uint256(int256(amount0) + added.amount0());
            amount1 = uint256(int256(amount1) + added.amount1());
        }
        return RangeMath.valueInToken1(amount0, amount1, sqrtPrice);
    }

    function _setSpan(ExecOut memory o, bool mainCounts, bool sideCounts) internal {
        bool main = o.liquidity != 0 && mainCounts;
        bool side = o.sideLiquidity != 0 && sideCounts;
        if (!main && !side) return;
        spanLo = main && (!side || o.tickLower < o.sideLower) ? o.tickLower : o.sideLower;
        spanHi = main && (!side || o.tickUpper > o.sideUpper) ? o.tickUpper : o.sideUpper;
    }

    function _burnAll() internal returns (uint256 amount0, uint256 amount1) {
        amount0 = idle0;
        amount1 = idle1;
        if (amount0 != 0) poolManager.burn(address(this), currency0.toId(), amount0);
        if (amount1 != 0) poolManager.burn(address(this), currency1.toId(), amount1);
        (idle0, idle1) = (0, 0);
        for (uint256 k; k < 2; k++) {
            uint128 liquidity = ranges[k].liquidity;
            if (liquidity == 0) continue;
            (BalanceDelta burned,) = _modify(k, -int256(uint256(liquidity)));
            amount0 += uint256(int256(burned.amount0()));
            amount1 += uint256(int256(burned.amount1()));
            ranges[k].liquidity = 0;
        }
    }

    function _commit(int24 lowerOffset, int24 upperOffset, bool full) internal {
        if (msg.sender != curator) revert NotCurator();
        if (totalSupply == 0) revert NotLaunched();
        (int256 cum,) = _settleDue();
        if (
            !full
                && (
                    lowerOffset >= 0 || upperOffset <= 0 || lowerOffset % tickSpacing != 0 || upperOffset % tickSpacing != 0
                        || int256(upperOffset) - int256(lowerOffset) > int256(maxWidth)
                )
        ) revert BadRange();
        _payFrom(cum);
        if (fired()) revert Fired();
        commitSupply = totalSupply;
        uint32 nonce = lastCommit.nonce + 1;
        lastCommit = Commit(uint40(block.number), nonce, lowerOffset, upperOffset, COMMIT_PENDING, full);
        IRefereeHook(hook).arm(lowerOffset, upperOffset, full, block.number + DrawLib.LAPSE);
        emit Committed(
            DrawLib.commitId(address(this), nonce, block.number), block.number, lowerOffset, upperOffset, full
        );
    }

    function _idOf(Commit memory committed) internal view returns (bytes32) {
        return DrawLib.commitId(address(this), committed.nonce, committed.at);
    }

    function _modify(uint256 k, int256 delta) internal returns (BalanceDelta, BalanceDelta) {
        Position memory p = ranges[k];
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

    function _settleClaims(address to, uint256 out0, uint256 out1) internal {
        idle0 = uint128(_claims(currency0, out0, idle0));
        idle1 = uint128(_claims(currency1, out1, idle1));
        _payOut(currency0, to, out0);
        _payOut(currency1, to, out1);
    }

    function _claims(Currency currency, uint256 owed, uint256 claims) internal returns (uint256) {
        int256 delta = poolManager.currencyDelta(address(this), currency) - int256(owed);
        if (delta > 0) poolManager.mint(address(this), currency.toId(), uint256(delta));
        else if (delta < 0) poolManager.burn(address(this), currency.toId(), uint256(-delta));
        return uint256(int256(claims) + delta);
    }

    function _payLaunch(address payer, Currency currency) internal {
        int256 delta = poolManager.currencyDelta(address(this), currency);
        if (delta < 0) _payIn(payer, currency, uint256(-delta));
    }

    function _payIn(address payer, Currency currency, uint256 amount) internal {
        if (amount == 0) return;
        if (currency.isAddressZero()) {
            uint256 value = Transient.load(TS_VALUE);
            if (amount > value) revert TransferFailed();
            Transient.store(TS_VALUE, value - amount);
            poolManager.settle{value: amount}();
            return;
        }
        poolManager.sync(currency);
        address token = Currency.unwrap(currency);
        if (totalSupply == 0) {
            IVaultFactory(deployer).pull(token, payer, address(poolManager), amount);
        } else {
            (bool ok, bytes memory ret) =
                token.call(abi.encodeCall(IERC20Minimal.transferFrom, (payer, address(poolManager), amount)));
            if (!ok || (ret.length != 0 && !abi.decode(ret, (bool))) || token.code.length == 0) revert TransferFailed();
        }
        if (poolManager.settle() < amount) revert TransferFailed();
    }

    function _payOut(Currency currency, address to, uint256 amount) internal {
        if (amount == 0) return;
        try poolManager.take(currency, to, amount) {}
        catch {
            poolManager.mint(to, currency.toId(), amount);
        }
    }

    function _refund(address to, uint256 balanceBefore) internal {
        uint256 balance = address(this).balance;
        if (balance <= balanceBefore) return;
        (bool ok,) = to.call{value: balance - balanceBefore}("");
        if (!ok) revert TransferFailed();
    }

    function _raceAndSeriesSlots() internal view returns (bytes32[] memory slots) {
        slots = new bytes32[](2);
        slots[0] = bytes32(hookPool + Layout.RACES_WORD);
        slots[1] = bytes32(Layout.seriesSlot(address(this)));
    }

    function _settleDue() internal returns (int256 cum, uint256 markStart) {
        bytes32[] memory slots = _raceAndSeriesSlots();
        bytes32[] memory words = IRefereeHook(hook).extsload(slots);
        uint256 raceWord = uint256(words[0]);
        if ((raceWord >> Layout.RACE_FLAGS_SHIFT) & Layout.F_OPEN != 0) {
            if (block.timestamp >= uint40(raceWord >> Layout.RACE_END_SHIFT)) {
                IRefereeHook(hook).settle(address(this));
                words = IRefereeHook(hook).extsload(slots);
            } else {
                markStart = uint40(raceWord >> Layout.RACE_MARK_START_SHIFT);
            }
        }
        cum = int120(uint120(uint256(words[1])));
    }

    function _accrue() internal {
        (int256 cum,) = _settleDue();
        _payFrom(cum);
    }

    function _payFrom(int256 cum) internal {
        PayState memory marks = payMarks;
        int256 mark = marks.mark;
        int256 last = marks.lastCum;
        if (cum == last) return;
        (uint256 until, uint256 cards, uint256 loss) = planner.clawUntil(hook, address(this), cardsSeen);
        cardsSeen = cards;
        _score(cum - last, loss);
        uint256 got = _clawback(PayMath.clawbackDue(last, cum), until);
        (int256 newMark, uint256 payFraction) = PayMath.nextMark(mark, cum, got);
        if (payFraction != 0) _mintPay(payFraction);
        payMarks = PayState(int128(newMark), int128(cum));
    }

    function _score(int256 moved, uint256 loss) internal {
        uint256 d = drawdown;
        if (d >= FIRE_DRAWDOWN) return;
        if (moved > 0) d = uint256(moved) < d ? d - uint256(moved) : 0;
        else d += loss;
        drawdown = uint64(d);
    }

    function _mintPay(uint256 fraction) internal {
        uint256 supply = totalSupply < commitSupply ? totalSupply : commitSupply;
        uint256 shares = FullMath.mulDiv(supply, fraction, PayMath.ONE - fraction);
        if (shares > supply / PAY_CAP_DIVISOR) shares = supply / PAY_CAP_DIVISOR;
        if (shares == 0) return;
        uint256 week = block.timestamp / 1 weeks;
        uint256 slot = week % TRANCHES;
        uint256 unvested = trancheShares[slot];
        uint256 meta = trancheMeta[slot];
        bool same = unvested != 0 && uint16(meta >> 160) == week;
        uint256 kept = payKept + shares;
        payKept = kept > type(uint128).max ? type(uint128).max : uint128(kept);
        uint256 paid = FullMath.mulDivRoundingUp(shares, PayMath.ONE, supply + shares);
        if (paid > fraction) paid = fraction;
        totalSupply += shares;
        balanceOf[address(this)] += shares;
        if (!same) {
            if (unvested != 0) _vest(unvested);
            (unvested, meta) = (0, (((week + 1) * 1 weeks) << 128) | (week << 160));
        }
        trancheShares[slot] = unvested + shares;
        trancheMeta[slot] = meta + paid;
        emit PayAccrued(paid, shares);
    }

    function _release(uint256 until) internal {
        (uint256[TRANCHES] memory shares, uint256[TRANCHES] memory meta, uint256 total) =
            planner.vest(trancheShares, trancheMeta, until);
        _setTranches(shares, meta);
        if (total != 0) _vest(total);
    }

    function _setTranches(uint256[TRANCHES] memory shares, uint256[TRANCHES] memory meta) internal {
        for (uint256 i; i < TRANCHES; i++) {
            if (shares[i] != trancheShares[i]) trancheShares[i] = shares[i];
            if (meta[i] != trancheMeta[i]) trancheMeta[i] = meta[i];
        }
    }

    function _clawback(uint256 want, uint256 until) internal returns (uint256 got) {
        if (want == 0) return 0;
        _release(until);
        uint256 burned;
        uint256[TRANCHES] memory shares;
        uint256[TRANCHES] memory meta;
        (shares, meta, got, burned) = planner.claw(trancheShares, trancheMeta, want, until);
        _setTranches(shares, meta);
        if (burned != 0) {
            balanceOf[address(this)] -= burned;
            totalSupply -= burned;
            payKept = burned < payKept ? payKept - uint128(burned) : 0;
            emit PayClawedBack(got, burned);
        }
    }

    function _vest(uint256 shares) internal {
        balanceOf[address(this)] -= shares;
        balanceOf[curator] += shares;
        emit PayVested(shares);
    }
}
