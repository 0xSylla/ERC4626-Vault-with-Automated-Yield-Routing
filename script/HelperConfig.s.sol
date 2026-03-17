// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script} from "forge-std/Script.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";


abstract contract CodeConstants {
    uint256 public constant ETH_MAINNET_CHAIN_ID = 1;
    uint256 public constant ETH_SEPOLIA_CHAIN_ID = 11155111;
    uint256 public constant BASE_CHAIN_ID = 8453;
    uint256 public constant LOCAL_CHAIN_ID = 31337;

    // Default Anvil key
    uint256 public constant DEFAULT_ANVIL_KEY = 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
}

contract HelperConfig is CodeConstants, Script {
    struct NetworkConfig {
        address asset; // Underlying asset (e.g. USDC)
        address aavePool; // Aave V3 Pool
        address aToken; // Aave aToken for the asset
        address compoundComet; // Compound V3 Comet
        address account; // Deployer account
    }

    mapping(uint256 chainId => NetworkConfig) private s_networkConfigs;
    NetworkConfig private s_localConfig;
    bool private s_localConfigSet;

    constructor() {
        s_networkConfigs[ETH_MAINNET_CHAIN_ID] = getMainnetConfig();
        s_networkConfigs[ETH_SEPOLIA_CHAIN_ID] = getSepoliaConfig();
        s_networkConfigs[BASE_CHAIN_ID] = getBaseConfig();
    }

    function getConfig() public returns (NetworkConfig memory) {
        return getConfigByChainId(block.chainid);
    }

    function getConfigByChainId(uint256 chainId) public returns (NetworkConfig memory) {
        if (chainId == LOCAL_CHAIN_ID) {
            return getOrCreateAnvilConfig();
        } else {
            return s_networkConfigs[chainId];
        }
    }

    function setConfig(uint256 chainId, NetworkConfig memory config) public {
        s_networkConfigs[chainId] = config;
    }

    function getMainnetConfig() internal pure returns (NetworkConfig memory) {
        return NetworkConfig({
            asset: 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48, // USDC
            aavePool: 0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2, // Aave V3 Pool
            aToken: 0x98C23E9d8f34FEFb1B7BD6a91B7FF122F4e16F5c, // aUSDC
            compoundComet: 0xc3d688B66703497DAA19211EEdff47f25384cdc3, // USDC Comet
            account: address(0) // Set via .env PRIVATE_KEY
        });
    }

    function getSepoliaConfig() internal pure returns (NetworkConfig memory) {
        return NetworkConfig({
            asset: 0x94a9D9AC8a22534E3FaCa9F4e7F2E2cf85d5E4C8, // Sepolia USDC
            aavePool: 0x6Ae43d3271ff6888e7Fc43Fd7321a503ff738951, // Aave V3 Sepolia Pool
            aToken: 0x16dA4541aD1807f4443d92D26044C1147406EB80, // Sepolia aUSDC
            compoundComet: 0xAec1F48e02Cfb822Be958B68C7957156EB3F0b6e, // Sepolia USDC Comet
            account: address(0)
        });
    }

    function getBaseConfig() internal pure returns (NetworkConfig memory) {
        return NetworkConfig({
            asset: 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913, // Base USDC
            aavePool: 0xA238Dd80C259a72e81d7e4664a9801593F98d1c5, // Aave V3 Base Pool
            aToken: 0x4e65fE4DbA92790696d040ac24Aa414708F5c0AB, // Base aUSDC
            compoundComet: 0xb125E6687d4313864e53df431d5425969c15Eb2F, // Base USDC Comet
            account: address(0)
        });
    }

    function getOrCreateAnvilConfig() internal returns (NetworkConfig memory) {
        if (s_localConfigSet) {
            return s_localConfig;
        }

        // Deploy mock asset
        vm.startBroadcast(DEFAULT_ANVIL_KEY);
        MockERC20 mockAsset = new MockERC20("USD Coin", "USDC", 6);
        vm.stopBroadcast();

        s_localConfig = NetworkConfig({
            asset: address(mockAsset),
            aavePool: address(0), // Not used in local tests (MockStrategy handles this)
            aToken: address(0),
            compoundComet: address(0),
            account: vm.addr(DEFAULT_ANVIL_KEY)
        });
        s_localConfigSet = true;

        return s_localConfig;
    }
}
