// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {YieldVault} from "../src/YieldVault.sol";
import {AaveStrategy} from "../src/strategies/AaveStrategy.sol";
import {CompoundStrategy} from "../src/strategies/CompoundStrategy.sol";
import {IStrategy} from "../src/interfaces/IStrategy.sol";

/// @title AddAaveStrategy - Register an Aave strategy with the vault
contract AddAaveStrategy is Script {
    function addAaveStrategy(
        address vault,
        address asset,
        address aavePool,
        address aToken,
        uint256 allocationBps,
        address account
    ) public returns (AaveStrategy) {
        vm.startBroadcast(account);
        AaveStrategy strat = new AaveStrategy(asset, vault, aavePool, aToken);
        YieldVault(vault).addStrategy(IStrategy(address(strat)), allocationBps);
        vm.stopBroadcast();

        console2.log("AaveStrategy deployed and registered:", address(strat));
        return strat;
    }
}

/// @title AddCompoundStrategy - Register a Compound strategy with the vault
contract AddCompoundStrategy is Script {
    function addCompoundStrategy(
        address vault,
        address asset,
        address comet,
        uint256 allocationBps,
        address account
    ) public returns (CompoundStrategy) {
        vm.startBroadcast(account);
        CompoundStrategy strat = new CompoundStrategy(asset, vault, comet);
        YieldVault(vault).addStrategy(IStrategy(address(strat)), allocationBps);
        vm.stopBroadcast();

        console2.log("CompoundStrategy deployed and registered:", address(strat));
        return strat;
    }
}

/// @title RebalanceVault - Trigger a manual rebalance on the vault
contract RebalanceVault is Script {
    function rebalanceVault(address vault, address account) public {
        vm.startBroadcast(account);
        YieldVault(vault).rebalance();
        vm.stopBroadcast();

        console2.log("Vault rebalanced at:", block.timestamp);
    }
}

/// @title RebalanceToHighestYield - Auto-route to best APY strategy
contract RebalanceToHighestYield is Script {
    function rebalanceToHighestYield(address vault, address account) public {
        vm.startBroadcast(account);
        YieldVault(vault).rebalanceToHighestYield();
        vm.stopBroadcast();

        console2.log("Vault rebalanced to highest yield at:", block.timestamp);
    }
}
