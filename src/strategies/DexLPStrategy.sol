// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IStrategy} from "../interfaces/IStrategy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title ILPRouter - Minimal DEX LP router for single-sided liquidity
interface ILPRouter {
    function addLiquiditySingle(address token, uint256 amount, address to)
        external
        returns (uint256 lpAmount);
    function removeLiquiditySingle(address token, uint256 lpAmount, address to)
        external
        returns (uint256 tokenAmount);
}

/// @title ILPToken - LP token interface
interface ILPToken {
    function balanceOf(address account) external view returns (uint256);
}

/// @title ILPPriceFeed - Returns the value of LP tokens in underlying terms
interface ILPPriceFeed {
    function lpToUnderlying(uint256 lpAmount) external view returns (uint256);
    function getAPY() external view returns (uint256);
}

/// @title DexLPStrategy - Provides single-sided liquidity to a DEX pool
contract DexLPStrategy is IStrategy {
    using SafeERC20 for IERC20;

    address public immutable override asset;
    address public immutable vault;
    ILPRouter public immutable router;
    ILPToken public immutable lpToken;
    ILPPriceFeed public immutable priceFeed;

    error OnlyVault();

    modifier onlyVault() {
        if (msg.sender != vault) revert OnlyVault();
        _;
    }

    constructor(address _asset, address _vault, address _router, address _lpToken, address _priceFeed) {
        asset = _asset;
        vault = _vault;
        router = ILPRouter(_router);
        lpToken = ILPToken(_lpToken);
        priceFeed = ILPPriceFeed(_priceFeed);

        IERC20(_asset).forceApprove(_router, type(uint256).max);
    }

    function deposit(uint256 amount) external override onlyVault {
        IERC20(asset).safeTransferFrom(vault, address(this), amount);
        router.addLiquiditySingle(asset, amount, address(this));
    }

    function withdraw(uint256 amount) external override onlyVault returns (uint256) {
        uint256 totalUnderlying = totalAssets();
        uint256 toWithdraw = amount > totalUnderlying ? totalUnderlying : amount;

        // Calculate proportional LP tokens to burn
        uint256 lpBal = lpToken.balanceOf(address(this));
        uint256 lpToRemove = totalUnderlying > 0 ? (lpBal * toWithdraw) / totalUnderlying : 0;

        if (lpToRemove == 0) return 0;

        uint256 received = router.removeLiquiditySingle(asset, lpToRemove, vault);
        return received;
    }

    function totalAssets() public view override returns (uint256) {
        uint256 lpBal = lpToken.balanceOf(address(this));
        if (lpBal == 0) return 0;
        return priceFeed.lpToUnderlying(lpBal);
    }

    function getAPY() external view override returns (uint256) {
        return priceFeed.getAPY();
    }
}
