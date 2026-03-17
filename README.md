# ERC4626 Vault with Automated Yield Routing

A production-grade ERC4626-compliant vault that automatically routes capital across multiple DeFi yield sources (Aave V3, Compound V3, DEX LPs) and dynamically rebalances to maximize returns.

Built with Foundry. Deployed across Ethereum Mainnet, Sepolia, and Base L2.

## Architecture

```
                    +-----------------------+
                    |     YieldVault        |
                    |     (ERC4626)         |
                    |                       |
                    |  deposit() / redeem() |
                    +---+------+-------+----+
                        |      |       |
           +------------+      |       +-------------+
           |                   |                     |
    +------v------+   +-------v-------+   +---------v--------+
    | AaveStrategy|   |CompoundStrategy|   | DexLPStrategy    |
    | (Aave V3)   |   | (Compound V3) |   | (AMM LP)         |
    +-------------+   +---------------+   +------------------+
```

Users deposit into a single vault and receive shares. The vault autonomously deploys capital to underlying strategies based on configurable allocation weights, then rebalances to chase the highest yield — all behind a standard ERC4626 interface.

## Key Features

**Automated Yield Routing** — `rebalanceToHighestYield()` scans all registered strategies, identifies the best APY, and concentrates capital there in a single transaction.

**Dual Rebalancing Modes**
- *Weighted allocation*: distributes capital according to target basis-point weights per strategy
- *Highest-yield concentration*: routes 100% of deployable capital to the top-performing strategy

**Smart Withdrawal Ordering** — withdrawals pull from the lowest-APY strategy first, preserving capital in higher-yielding positions.

**Idle Buffer** — a configurable cash reserve (default 5%, max 50%) kept in the vault for gas-efficient withdrawals without touching external protocols.

**Strategy-Agnostic Design** — any contract implementing the minimal `IStrategy` interface (deposit, withdraw, totalAssets, getAPY, asset) can be plugged in. The vault supports up to 5 concurrent strategies.

**Multi-Chain Deployment** — `HelperConfig` provides verified protocol addresses for Ethereum Mainnet, Sepolia, Base, and local Anvil, with one-command deployment via Makefile.

## Security

- ReentrancyGuard on all state-changing rebalance paths
- Ownable access control for strategy management
- SafeERC20 for all token transfers
- Zero-address and asset-mismatch validation on strategy registration
- Vault-only modifiers on strategy contracts prevent unauthorized capital movement

## Project Structure

```
src/
├── YieldVault.sol            — Core vault (ERC4626 + routing logic)
├── interfaces/
│   └── IStrategy.sol         — Minimal strategy interface
└── strategies/
    ├── AaveStrategy.sol      — Aave V3 lending integration
    ├── CompoundStrategy.sol  — Compound V3 (Comet) integration
    └── DexLPStrategy.sol     — Single-sided DEX LP integration

script/
├── DeployVault.s.sol         — Deployment with auto strategy registration
├── HelperConfig.s.sol        — Multi-chain address configuration
└── Interactions.s.sol        — Post-deploy operations (add strategy, rebalance)

test/
├── unit/YieldVault.t.sol     — 30+ tests including fuzz testing
└── mocks/
    ├── MockERC20.sol         — Mintable test token
    └── MockStrategy.sol      — Configurable yield/loss simulation
```

## Test Suite

The test suite covers ERC4626 compliance, strategy lifecycle, rebalancing correctness, share-price integrity, and edge cases.

```
Categories:
  - ERC4626 basics       — deposit, withdraw, redeem, multi-depositor accounting
  - Strategy management   — add, remove, duplicate rejection, allocation limits
  - Deposit routing       — auto-deployment to strategies on deposit
  - Withdrawal logic      — pull from strategies, partial redemptions
  - Rebalancing           — weighted rebalance, highest-yield routing, APY changes
  - Share price integrity — no value leak on rebalance, correct yield accrual, loss reflection
  - Fuzz tests            — deposit/withdraw round-trip, multi-depositor share price consistency
  - Edge cases            — zero assets, no strategies, empty vault rebalance
```

```bash
make test
```

## Quickstart

```bash
# Install dependencies
make install

# Build
make build

# Run tests
make test

# Start local node
make anvil

# Deploy locally
make deploy-anvil
```

## Deployment

```bash
# Copy and fill environment variables
cp .env.example .env

# Deploy to Sepolia (with Etherscan verification)
make deploy-sepolia

# Deploy to Base L2
make deploy-base

# Deploy to Mainnet
make deploy-mainnet
```

## Tech Stack

- **Solidity** ^0.8.24
- **Foundry** (Forge, Anvil, Cast)
- **OpenZeppelin** — ERC4626, ERC20, Ownable, ReentrancyGuard, SafeERC20
- **Aave V3** / **Compound V3** / **DEX AMM** integrations

## License

MIT
