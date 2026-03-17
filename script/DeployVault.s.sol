// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {YieldVault} from "../src/YieldVault.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {HelperConfig} from "./HelperConfig.s.sol";
import {AddAaveStrategy, AddCompoundStrategy} from "./Interactions.s.sol";

/// @title DeployVault - Deploy the YieldVault using HelperConfig for multi-chain support
contract DeployVault is Script {
    function run() external returns (YieldVault, HelperConfig) {
        return deployVault();
    }

    function deployVault() public returns (YieldVault, HelperConfig) {
        HelperConfig helperConfig = new HelperConfig();
        HelperConfig.NetworkConfig memory config = helperConfig.getConfig();

        vm.startBroadcast(config.account);
        YieldVault vault = new YieldVault(
            IERC20(config.asset),
            "Yield Vault USDC",
            "yvUSDC",
            config.account
        );
        vm.stopBroadcast();
        console2.log("YieldVault deployed:", address(vault));

        // Register strategies on live networks (mocks are handled in tests)
        if (block.chainid != 31337) {
            AddAaveStrategy addAave = new AddAaveStrategy();
            addAave.addAaveStrategy(
                address(vault),
                config.asset,
                config.aavePool,
                config.aToken,
                5000, // 50% to Aave
                config.account
            );

            AddCompoundStrategy addCompound = new AddCompoundStrategy();
            addCompound.addCompoundStrategy(
                address(vault),
                config.asset,
                config.compoundComet,
                5000, // 50% to Compound
                config.account
            );

            console2.log("Strategies registered. Total allocation:", vault.s_totalAllocationBps());
        }

        return (vault, helperConfig);
    }
}
