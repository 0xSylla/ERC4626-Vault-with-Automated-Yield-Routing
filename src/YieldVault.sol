// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC4626} from "@openzeppelin/contracts/token/ERC20/extensions/ERC4626.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IStrategy} from "./interfaces/IStrategy.sol";

/// @title YieldVault - ERC4626 Vault with Automated Yield Routing
/// @notice Splits deposits across multiple yield strategies and auto-rebalances to maximize APY
/// @dev Inherits OpenZeppelin ERC4626 for standard vault accounting, adds multi-strategy routing
contract YieldVault is ERC4626, Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using Math for uint256;

    // ─── Constants ───────────────────────────────────────────────────────
    uint256 public constant MAX_STRATEGIES = 5;
    uint256 public constant BPS = 10_000;

    // ─── Strategy Management ─────────────────────────────────────────────
    struct StrategyParams {
        bool active;
        uint256 allocationBps; // Target allocation in basis points
        uint256 debtRatio;     // Actual debt owed to strategy (in asset terms)
    }

    IStrategy[] public s_strategies;
    mapping(IStrategy => StrategyParams) public s_strategyParams;
    uint256 public s_totalAllocationBps; // Sum of all allocationBps, must equal BPS

    // ─── Idle Buffer ─────────────────────────────────────────────────────
    /// @notice Percentage of vault assets kept idle for cheap withdrawals (in bps)
    uint256 public s_idleBufferBps = 500; // 5% default

    // ─── Events ──────────────────────────────────────────────────────────
    event StrategyAdded(address indexed strategy, uint256 allocationBps);
    event StrategyRemoved(address indexed strategy);
    event AllocationUpdated(address indexed strategy, uint256 newAllocationBps);
    event Rebalanced(uint256 timestamp);
    event StrategyDeposit(address indexed strategy, uint256 amount);
    event StrategyWithdraw(address indexed strategy, uint256 amount);
    event IdleBufferUpdated(uint256 newBufferBps);

    // ─── Errors ──────────────────────────────────────────────────────────
    error YieldVault__StrategyAlreadyActive();
    error YieldVault__StrategyNotActive();
    error YieldVault__TooManyStrategies();
    error YieldVault__AllocationExceedsBps();
    error YieldVault__AllocationMismatch();
    error YieldVault__InvalidStrategy();
    error YieldVault__AssetMismatch();
    error YieldVault__ZeroAddress();
    error YieldVault__InvalidBufferBps();

    constructor(
        IERC20 _asset,
        string memory _name,
        string memory _symbol,
        address _owner
    ) ERC4626(_asset) ERC20(_name, _symbol) Ownable(_owner) {}

    // ═══════════════════════════════════════════════════════════════════════
    // STRATEGY MANAGEMENT (Owner only)
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Add a new yield strategy
    /// @param strategy The strategy contract address
    /// @param allocationBps Target allocation in basis points
    function addStrategy(IStrategy strategy, uint256 allocationBps) external onlyOwner {
        if (address(strategy) == address(0)) revert YieldVault__ZeroAddress();
        if (strategy.asset() != asset()) revert YieldVault__AssetMismatch();
        if (s_strategyParams[strategy].active) revert YieldVault__StrategyAlreadyActive();
        if (s_strategies.length >= MAX_STRATEGIES) revert YieldVault__TooManyStrategies();
        if (s_totalAllocationBps + allocationBps > BPS) revert YieldVault__AllocationExceedsBps();

        s_strategies.push(strategy);
        s_strategyParams[strategy] = StrategyParams({
            active: true,
            allocationBps: allocationBps,
            debtRatio: 0
        });
        s_totalAllocationBps += allocationBps;

        // Approve strategy to pull assets
        IERC20(asset()).forceApprove(address(strategy), type(uint256).max);

        emit StrategyAdded(address(strategy), allocationBps);
    }

    /// @notice Remove a strategy, withdrawing all its assets first
    /// @param strategyIndex Index of the strategy in the array
    function removeStrategy(uint256 strategyIndex) external onlyOwner {
        IStrategy strategy = s_strategies[strategyIndex];
        StrategyParams storage params = s_strategyParams[strategy];
        if (!params.active) revert YieldVault__StrategyNotActive();

        // Withdraw everything from the strategy
        uint256 stratAssets = strategy.totalAssets();
        if (stratAssets > 0) {
            strategy.withdraw(stratAssets);
        }

        s_totalAllocationBps -= params.allocationBps;
        params.active = false;
        params.allocationBps = 0;
        params.debtRatio = 0;

        // Remove from array (swap with last)
        uint256 lastIdx = s_strategies.length - 1;
        if (strategyIndex != lastIdx) {
            s_strategies[strategyIndex] = s_strategies[lastIdx];
        }
        s_strategies.pop();

        // Revoke approval
        IERC20(asset()).forceApprove(address(strategy), 0);

        emit StrategyRemoved(address(strategy));
    }

    /// @notice Update allocation weights for all strategies
    /// @param newAllocations New allocation bps for each strategy (must sum to <= BPS)
    function setAllocations(uint256[] calldata newAllocations) external onlyOwner {
        if (newAllocations.length != s_strategies.length) revert YieldVault__AllocationMismatch();

        uint256 total;
        for (uint256 i; i < newAllocations.length; i++) {
            total += newAllocations[i];
            s_strategyParams[s_strategies[i]].allocationBps = newAllocations[i];
            emit AllocationUpdated(address(s_strategies[i]), newAllocations[i]);
        }

        if (total > BPS) revert YieldVault__AllocationExceedsBps();
        s_totalAllocationBps = total;
    }

    /// @notice Set the idle buffer percentage
    function setIdleBuffer(uint256 newBufferBps) external onlyOwner {
        if (newBufferBps > 5000) revert YieldVault__InvalidBufferBps(); // Max 50%
        s_idleBufferBps = newBufferBps;
        emit IdleBufferUpdated(newBufferBps);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // REBALANCING
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Rebalance: redistribute assets across strategies to match target allocations
    /// @dev Withdraws from over-allocated strategies, deposits to under-allocated ones
    function rebalance() external onlyOwner nonReentrant {
        uint256 total = totalAssets();
        if (total == 0) return;

        uint256 targetIdle = (total * s_idleBufferBps) / BPS;
        uint256 deployable = total > targetIdle ? total - targetIdle : 0;

        // Phase 1: Calculate deltas and withdraw from over-allocated strategies
        int256[] memory deltas = new int256[](s_strategies.length);

        for (uint256 i; i < s_strategies.length; i++) {
            IStrategy strat = s_strategies[i];
            uint256 currentAssets = strat.totalAssets();
            uint256 targetAssets = (deployable * s_strategyParams[strat].allocationBps) / BPS;

            deltas[i] = int256(targetAssets) - int256(currentAssets);

            // Withdraw from over-allocated
            if (deltas[i] < 0) {
                uint256 withdrawAmt = uint256(-deltas[i]);
                strat.withdraw(withdrawAmt);
                s_strategyParams[strat].debtRatio = targetAssets;
                emit StrategyWithdraw(address(strat), withdrawAmt);
            }
        }

        // Phase 2: Deposit to under-allocated strategies
        for (uint256 i; i < s_strategies.length; i++) {
            if (deltas[i] > 0) {
                uint256 depositAmt = uint256(deltas[i]);
                uint256 available = IERC20(asset()).balanceOf(address(this));

                if (depositAmt > available) {
                    depositAmt = available;
                }

                if (depositAmt > 0) {
                    IStrategy strat = s_strategies[i];
                    IERC20(asset()).safeTransfer(address(strat), depositAmt);
                    strat.deposit(depositAmt);
                    s_strategyParams[strat].debtRatio += depositAmt;
                    emit StrategyDeposit(address(strat), depositAmt);
                }
            }
        }

        emit Rebalanced(block.timestamp);
    }

    /// @notice Auto-rebalance: shifts all deployable capital to the highest-APY strategy
    /// @dev This is the "automated yield routing" - finds best APY and concentrates there
    function rebalanceToHighestYield() external onlyOwner nonReentrant {
        uint256 len = s_strategies.length;
        if (len == 0) return;

        // Find highest APY strategy
        uint256 bestAPY;
        uint256 bestIdx;
        for (uint256 i; i < len; i++) {
            uint256 apy = s_strategies[i].getAPY();
            if (apy > bestAPY) {
                bestAPY = apy;
                bestIdx = i;
            }
        }

        // Set all allocation to the best strategy
        uint256[] memory newAllocations = new uint256[](len);
        newAllocations[bestIdx] = s_totalAllocationBps;

        for (uint256 i; i < len; i++) {
            s_strategyParams[s_strategies[i]].allocationBps = newAllocations[i];
        }

        // Now rebalance using standard logic
        _rebalanceInternal();

        emit Rebalanced(block.timestamp);
    }

    function _rebalanceInternal() internal {
        uint256 total = totalAssets();
        if (total == 0) return;

        uint256 targetIdle = (total * s_idleBufferBps) / BPS;
        uint256 deployable = total > targetIdle ? total - targetIdle : 0;

        // Phase 1: Withdraw from strategies that should have less
        for (uint256 i; i < s_strategies.length; i++) {
            IStrategy strat = s_strategies[i];
            uint256 currentAssets = strat.totalAssets();
            uint256 targetAssets = (deployable * s_strategyParams[strat].allocationBps) / BPS;

            if (currentAssets > targetAssets) {
                uint256 withdrawAmt = currentAssets - targetAssets;
                strat.withdraw(withdrawAmt);
                s_strategyParams[strat].debtRatio = targetAssets;
                emit StrategyWithdraw(address(strat), withdrawAmt);
            }
        }

        // Phase 2: Deposit to strategies that should have more
        for (uint256 i; i < s_strategies.length; i++) {
            IStrategy strat = s_strategies[i];
            uint256 currentAssets = strat.totalAssets();
            uint256 targetAssets = (deployable * s_strategyParams[strat].allocationBps) / BPS;

            if (targetAssets > currentAssets) {
                uint256 depositAmt = targetAssets - currentAssets;
                uint256 available = IERC20(asset()).balanceOf(address(this));
                if (depositAmt > available) depositAmt = available;

                if (depositAmt > 0) {
                    IERC20(asset()).safeTransfer(address(strat), depositAmt);
                    strat.deposit(depositAmt);
                    s_strategyParams[strat].debtRatio = targetAssets;
                    emit StrategyDeposit(address(strat), depositAmt);
                }
            }
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // ERC4626 OVERRIDES - Correct accounting across all strategies
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Total assets = idle balance + sum of all strategy assets
    function totalAssets() public view override returns (uint256) {
        uint256 idle = IERC20(asset()).balanceOf(address(this));
        uint256 deployed;
        for (uint256 i; i < s_strategies.length; i++) {
            deployed += s_strategies[i].totalAssets();
        }
        return idle + deployed;
    }

    /// @dev After deposit, push funds into strategies proportionally
    function _deposit(address caller, address receiver, uint256 assets, uint256 shares) internal override {
        // Standard ERC4626 deposit (pulls tokens from caller, mints shares)
        super._deposit(caller, receiver, assets, shares);

        // Deploy to strategies if any are active
        if (s_strategies.length > 0 && s_totalAllocationBps > 0) {
            _deployToStrategies(assets);
        }
    }

    /// @dev Before withdraw, pull funds from strategies if idle balance is insufficient
    function _withdraw(
        address caller,
        address receiver,
        address owner,
        uint256 assets,
        uint256 shares
    ) internal override {
        uint256 idle = IERC20(asset()).balanceOf(address(this));

        if (idle < assets) {
            _pullFromStrategies(assets - idle);
        }

        super._withdraw(caller, receiver, owner, assets, shares);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // INTERNAL HELPERS
    // ═══════════════════════════════════════════════════════════════════════

    /// @dev Deploy assets to strategies based on their allocation weights
    function _deployToStrategies(uint256 amount) internal {
        uint256 totalBps = s_totalAllocationBps;
        if (totalBps == 0) return;

        for (uint256 i; i < s_strategies.length; i++) {
            IStrategy strat = s_strategies[i];
            StrategyParams storage params = s_strategyParams[strat];
            if (!params.active || params.allocationBps == 0) continue;

            uint256 share = (amount * params.allocationBps) / totalBps;
            if (share == 0) continue;

            // Keep idle buffer in the vault
            uint256 totalAfterDeposit = totalAssets();
            uint256 targetIdle = (totalAfterDeposit * s_idleBufferBps) / BPS;
            uint256 currentIdle = IERC20(asset()).balanceOf(address(this));

            if (currentIdle <= targetIdle) break;

            uint256 maxDeploy = currentIdle - targetIdle;
            if (share > maxDeploy) share = maxDeploy;
            if (share == 0) continue;

            IERC20(asset()).safeTransfer(address(strat), share);
            strat.deposit(share);
            params.debtRatio += share;

            emit StrategyDeposit(address(strat), share);
        }
    }

    /// @dev Pull assets from strategies to cover a shortfall, starting with lowest APY
    function _pullFromStrategies(uint256 needed) internal {
        uint256 remaining = needed;

        // Sort by APY ascending (withdraw from lowest-yielding first)
        // Simple selection: iterate and withdraw proportionally
        for (uint256 i; i < s_strategies.length && remaining > 0; i++) {
            // Find strategy with lowest APY among those with assets
            uint256 lowestAPY = type(uint256).max;
            uint256 lowestIdx;
            bool found;

            for (uint256 j; j < s_strategies.length; j++) {
                uint256 apy = s_strategies[j].getAPY();
                uint256 available = s_strategies[j].totalAssets();
                if (available > 0 && apy < lowestAPY) {
                    // Check we haven't already exhausted this one in this pass
                    lowestAPY = apy;
                    lowestIdx = j;
                    found = true;
                }
            }

            if (!found) break;

            IStrategy strat = s_strategies[lowestIdx];
            uint256 available = strat.totalAssets();
            uint256 toWithdraw = remaining > available ? available : remaining;

            uint256 withdrawn = strat.withdraw(toWithdraw);
            s_strategyParams[strat].debtRatio = strat.totalAssets();
            remaining -= withdrawn;

            emit StrategyWithdraw(address(strat), withdrawn);
        }
    }

    // ═══════════════════════════════════════════════════════════════════════
    // VIEW HELPERS
    // ═══════════════════════════════════════════════════════════════════════

    /// @notice Get number of active strategies
    function getStrategyCount() external view returns (uint256) {
        return s_strategies.length;
    }

    /// @notice Get all strategy addresses and their current allocations
    function getStrategies()
        external
        view
        returns (address[] memory addrs, uint256[] memory allocations, uint256[] memory assets, uint256[] memory apys)
    {
        uint256 len = s_strategies.length;
        addrs = new address[](len);
        allocations = new uint256[](len);
        assets = new uint256[](len);
        apys = new uint256[](len);

        for (uint256 i; i < len; i++) {
            addrs[i] = address(s_strategies[i]);
            allocations[i] = s_strategyParams[s_strategies[i]].allocationBps;
            assets[i] = s_strategies[i].totalAssets();
            apys[i] = s_strategies[i].getAPY();
        }
    }

    /// @notice Get the idle balance held in the vault
    function idleBalance() external view returns (uint256) {
        return IERC20(asset()).balanceOf(address(this));
    }
}
