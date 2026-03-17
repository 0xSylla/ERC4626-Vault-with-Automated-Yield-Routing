// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title IStrategy - Interface for yield-generating strategies
/// @notice Each strategy wraps a single external protocol (Aave, Compound, DEX LP, etc.)
interface IStrategy {
    /// @notice Deposit assets into the strategy
    /// @param amount The amount of underlying asset to deposit
    function deposit(uint256 amount) external;

    /// @notice Withdraw assets from the strategy
    /// @param amount The amount of underlying asset to withdraw
    /// @return actualAmount The actual amount withdrawn (may differ due to slippage/fees)
    function withdraw(uint256 amount) external returns (uint256 actualAmount);

    /// @notice Total assets currently managed by this strategy (principal + yield)
    function totalAssets() external view returns (uint256);

    /// @notice Current annualized yield in basis points (e.g. 500 = 5.00%)
    function getAPY() external view returns (uint256);

    /// @notice The underlying asset this strategy operates on
    function asset() external view returns (address);
}
