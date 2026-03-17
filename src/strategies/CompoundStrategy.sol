// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IStrategy} from "../interfaces/IStrategy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title IComet - Minimal Compound V3 (Comet) interface
interface IComet {
    function supply(address asset, uint256 amount) external;
    function withdraw(address asset, uint256 amount) external;
    function balanceOf(address account) external view returns (uint256);
    function getSupplyRate(uint256 utilization) external view returns (uint64);
    function getUtilization() external view returns (uint256);
}

/// @title CompoundStrategy - Deposits into Compound V3 (Comet)
contract CompoundStrategy is IStrategy {
    using SafeERC20 for IERC20;

    address public immutable override asset;
    address public immutable i_vault;
    IComet public immutable i_comet;

    error CompoundStrategy__OnlyVault();

    modifier onlyVault() {
        if (msg.sender != i_vault) revert CompoundStrategy__OnlyVault();
        _;
    }

    constructor(address _asset, address _vault, address _comet) {
        asset = _asset;
        i_vault = _vault;
        i_comet = IComet(_comet);

        IERC20(_asset).forceApprove(_comet, type(uint256).max);
    }

    function deposit(uint256 amount) external override onlyVault {
        IERC20(asset).safeTransferFrom(i_vault, address(this), amount);
        i_comet.supply(asset, amount);
    }

    function withdraw(uint256 amount) external override onlyVault returns (uint256) {
        uint256 available = i_comet.balanceOf(address(this));
        uint256 toWithdraw = amount > available ? available : amount;
        i_comet.withdraw(asset, toWithdraw);
        IERC20(asset).safeTransfer(i_vault, toWithdraw);
        return toWithdraw;
    }

    function totalAssets() external view override returns (uint256) {
        return i_comet.balanceOf(address(this));
    }

    function getAPY() external view override returns (uint256) {
        return _fetchAPY();
    }

    function _fetchAPY() internal view returns (uint256) {
        // Compound V3 supply rate is per-second. Convert to annual bps:
        uint256 utilization = i_comet.getUtilization();
        uint64 supplyRate = i_comet.getSupplyRate(utilization);
        return (uint256(supplyRate) * 365 days * 10000) / 1e18;
    }
}
