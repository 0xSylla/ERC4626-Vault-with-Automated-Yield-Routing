// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IStrategy} from "../../src/interfaces/IStrategy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title MockStrategy - Configurable mock strategy for testing
/// @notice Simulates a yield strategy with configurable APY and yield accrual
contract MockStrategy is IStrategy {
    using SafeERC20 for IERC20;

    address public override asset;
    address public vault;
    uint256 public override totalAssets;
    uint256 private _apy;

    constructor(address _asset, address _vault, uint256 initialAPY) {
        asset = _asset;
        vault = _vault;
        _apy = initialAPY;
    }

    function deposit(uint256 amount) external override {
        // Assets are already transferred to this contract by the vault
        totalAssets += amount;
    }

    function withdraw(uint256 amount) external override returns (uint256) {
        uint256 toWithdraw = amount > totalAssets ? totalAssets : amount;
        totalAssets -= toWithdraw;
        IERC20(asset).safeTransfer(vault, toWithdraw);
        return toWithdraw;
    }

    function getAPY() external view override returns (uint256) {
        return _apy;
    }

    // ─── Test Helpers ────────────────────────────────────────────────────

    /// @notice Simulate yield accrual by minting tokens and increasing totalAssets
    function simulateYield(uint256 yieldAmount) external {
        // The test must mint tokens to this contract first, then call this
        totalAssets += yieldAmount;
    }

    /// @notice Simulate a loss (e.g. impermanent loss, exploit)
    function simulateLoss(uint256 lossAmount) external {
        totalAssets = totalAssets > lossAmount ? totalAssets - lossAmount : 0;
    }

    /// @notice Change the reported APY
    function setAPY(uint256 newAPY) external {
        _apy = newAPY;
    }
}
