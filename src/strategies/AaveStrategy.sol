// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IStrategy} from "../interfaces/IStrategy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title IAavePool - Minimal Aave V3 Pool interface
interface IAavePool {
    function supply(address asset, uint256 amount, address onBehalfOf, uint16 referralCode) external;
    function withdraw(address asset, uint256 amount, address to) external returns (uint256);
}

/// @title IAToken - Minimal Aave aToken interface
interface IAToken {
    function balanceOf(address account) external view returns (uint256);
}

/// @title AaveStrategy - Deposits into Aave V3 lending pool
contract AaveStrategy is IStrategy {
    using SafeERC20 for IERC20;

    address public immutable override asset;
    address public immutable i_vault;
    IAavePool public immutable i_pool;
    IAToken public immutable i_aToken;

    error AaveStrategy__OnlyVault();

    modifier onlyVault() {
        if (msg.sender != i_vault) revert AaveStrategy__OnlyVault();
        _;
    }

    constructor(address _asset, address _vault, address _pool, address _aToken) {
        asset = _asset;
        i_vault = _vault;
        i_pool = IAavePool(_pool);
        i_aToken = IAToken(_aToken);

        IERC20(_asset).forceApprove(_pool, type(uint256).max);
    }

    function deposit(uint256 amount) external override onlyVault {
        IERC20(asset).safeTransferFrom(i_vault, address(this), amount);
        i_pool.supply(asset, amount, address(this), 0);
    }

    function withdraw(uint256 amount) external override onlyVault returns (uint256) {
        uint256 available = i_aToken.balanceOf(address(this));
        uint256 toWithdraw = amount > available ? available : amount;
        uint256 withdrawn = i_pool.withdraw(asset, toWithdraw, i_vault);
        return withdrawn;
    }

    function totalAssets() external view override returns (uint256) {
        return i_aToken.balanceOf(address(this));
    }

    function getAPY() external view override returns (uint256) {
        return _fetchAPY();
    }

    function _fetchAPY() internal view returns (uint256) {
        // Aave stores rates as ray (1e27). We'd convert to bps.
        // Real implementation would read from pool.getReserveData(asset).currentLiquidityRate
        return i_aToken.balanceOf(address(this)) > 0 ? 500 : 0; // 5% default
    }
}
