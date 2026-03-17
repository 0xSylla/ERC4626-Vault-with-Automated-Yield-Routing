-include .env

.PHONY: all clean build test snapshot format anvil deploy

DEFAULT_ANVIL_KEY := 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80

all: clean build test

# Build & compile
build:; forge build
clean:; forge clean
test:; forge test
snapshot:; forge snapshot
format:; forge fmt

# Local node
anvil:; anvil -m 'test test test test test test test test test test test junk' --steps-tracing --block-time 1

# Deploy
deploy-sepolia:
	@forge script script/DeployVault.s.sol:DeployVault --rpc-url $(SEPOLIA_RPC_URL) --account defaultKey --broadcast --verify --etherscan-api-key $(ETHERSCAN_API_KEY) -vvvv

deploy-mainnet:
	@forge script script/DeployVault.s.sol:DeployVault --rpc-url $(MAINNET_RPC_URL) --account defaultKey --broadcast --verify --etherscan-api-key $(ETHERSCAN_API_KEY) -vvvv

deploy-base:
	@forge script script/DeployVault.s.sol:DeployVault --rpc-url $(BASE_RPC_URL) --account defaultKey --broadcast --verify --etherscan-api-key $(BASESCAN_API_KEY) -vvvv

deploy-anvil:
	@forge script script/DeployVault.s.sol:DeployVault --rpc-url http://localhost:8545 --private-key $(DEFAULT_ANVIL_KEY) --broadcast

# Install dependencies
install:
	forge install OpenZeppelin/openzeppelin-contracts --no-commit
	forge install foundry-rs/forge-std --no-commit
