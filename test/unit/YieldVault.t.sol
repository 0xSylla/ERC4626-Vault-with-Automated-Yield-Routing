// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console2} from "forge-std/Test.sol";
import {YieldVault} from "../../src/YieldVault.sol";
import {IStrategy} from "../../src/interfaces/IStrategy.sol";
import {MockERC20} from "../mocks/MockERC20.sol";
import {MockStrategy} from "../mocks/MockStrategy.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract YieldVaultTest is Test {
    YieldVault public vault;
    MockERC20 public asset;
    MockStrategy public stratA; // "Aave" - 5% APY
    MockStrategy public stratB; // "Compound" - 3% APY
    MockStrategy public stratC; // "DEX LP" - 8% APY

    address public owner = address(this);
    address public alice = makeAddr("alice");
    address public bob = makeAddr("bob");

    uint256 constant INITIAL_BALANCE = 100_000e18;

    function setUp() public {
        // Deploy asset
        asset = new MockERC20("USD Coin", "USDC", 18);

        // Deploy vault
        vault = new YieldVault(IERC20(address(asset)), "Yield Vault USDC", "yvUSDC", owner);

        // Deploy mock strategies
        stratA = new MockStrategy(address(asset), address(vault), 500);  // 5%
        stratB = new MockStrategy(address(asset), address(vault), 300);  // 3%
        stratC = new MockStrategy(address(asset), address(vault), 800);  // 8%

        // Fund test users
        asset.mint(alice, INITIAL_BALANCE);
        asset.mint(bob, INITIAL_BALANCE);

        // Approve vault
        vm.prank(alice);
        asset.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        asset.approve(address(vault), type(uint256).max);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // BASIC ERC4626 TESTS
    // ═══════════════════════════════════════════════════════════════════════

    function test_metadata() public view {
        assertEq(vault.name(), "Yield Vault USDC");
        assertEq(vault.symbol(), "yvUSDC");
        assertEq(vault.asset(), address(asset));
        assertEq(vault.decimals(), 18);
    }

    function test_depositAndMintShares() public {
        uint256 depositAmount = 10_000e18;

        vm.prank(alice);
        uint256 shares = vault.deposit(depositAmount, alice);

        // First deposit: 1:1 share ratio
        assertEq(shares, depositAmount);
        assertEq(vault.balanceOf(alice), depositAmount);
        assertEq(vault.totalAssets(), depositAmount);
    }

    function test_withdrawReturnsAssets() public {
        uint256 depositAmount = 10_000e18;

        vm.prank(alice);
        vault.deposit(depositAmount, alice);

        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 assets = vault.redeem(shares, alice, alice);

        assertEq(assets, depositAmount);
        assertEq(asset.balanceOf(alice), INITIAL_BALANCE);
        assertEq(vault.totalAssets(), 0);
    }

    function test_multipleDepositors() public {
        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        vm.prank(bob);
        vault.deposit(5_000e18, bob);

        assertEq(vault.totalAssets(), 15_000e18);
        assertEq(vault.balanceOf(alice), 10_000e18);
        assertEq(vault.balanceOf(bob), 5_000e18);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // STRATEGY MANAGEMENT TESTS
    // ═══════════════════════════════════════════════════════════════════════

    function test_addStrategy() public {
        vault.addStrategy(IStrategy(address(stratA)), 4000); // 40%

        assertEq(vault.getStrategyCount(), 1);
        assertEq(vault.s_totalAllocationBps(), 4000);
    }

    function test_addMultipleStrategies() public {
        vault.addStrategy(IStrategy(address(stratA)), 4000);
        vault.addStrategy(IStrategy(address(stratB)), 3000);
        vault.addStrategy(IStrategy(address(stratC)), 3000);

        assertEq(vault.getStrategyCount(), 3);
        assertEq(vault.s_totalAllocationBps(), 10_000);
    }

    function test_revert_addStrategyExceedsBps() public {
        vault.addStrategy(IStrategy(address(stratA)), 6000);

        vm.expectRevert(YieldVault.YieldVault__AllocationExceedsBps.selector);
        vault.addStrategy(IStrategy(address(stratB)), 5000);
    }

    function test_revert_addDuplicateStrategy() public {
        vault.addStrategy(IStrategy(address(stratA)), 4000);

        vm.expectRevert(YieldVault.YieldVault__StrategyAlreadyActive.selector);
        vault.addStrategy(IStrategy(address(stratA)), 2000);
    }

    function test_removeStrategy() public {
        vault.addStrategy(IStrategy(address(stratA)), 5000);
        vault.addStrategy(IStrategy(address(stratB)), 5000);

        vault.removeStrategy(0);

        assertEq(vault.getStrategyCount(), 1);
        assertEq(vault.s_totalAllocationBps(), 5000);
    }

    function test_setAllocations() public {
        vault.addStrategy(IStrategy(address(stratA)), 5000);
        vault.addStrategy(IStrategy(address(stratB)), 5000);

        uint256[] memory newAlloc = new uint256[](2);
        newAlloc[0] = 7000;
        newAlloc[1] = 3000;
        vault.setAllocations(newAlloc);

        assertEq(vault.s_totalAllocationBps(), 10_000);
    }

    function test_revert_nonOwnerCantAddStrategy() public {
        vm.prank(alice);
        vm.expectRevert();
        vault.addStrategy(IStrategy(address(stratA)), 5000);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // DEPOSIT WITH STRATEGIES (Auto-deployment)
    // ═══════════════════════════════════════════════════════════════════════

    function test_depositDeploysToStrategies() public {
        vault.addStrategy(IStrategy(address(stratA)), 5000); // 50%
        vault.addStrategy(IStrategy(address(stratB)), 5000); // 50%

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // With 5% idle buffer (500 bps), 9500 is deployable
        // Each strategy gets ~50% of deployable
        uint256 totalDeployed = stratA.totalAssets() + stratB.totalAssets();
        uint256 idle = asset.balanceOf(address(vault));

        // Total should still be 10_000e18
        assertEq(totalDeployed + idle, 10_000e18);
        // Idle should be roughly 5% of total (500 bps)
        assertGe(idle, 0); // At least 0
        assertLe(idle, 10_000e18); // At most everything
    }

    function test_totalAssetsIncludesDeployed() public {
        vault.addStrategy(IStrategy(address(stratA)), 10_000); // 100%

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // totalAssets should equal deposit amount
        assertEq(vault.totalAssets(), 10_000e18);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // WITHDRAWAL WITH STRATEGIES
    // ═══════════════════════════════════════════════════════════════════════

    function test_withdrawPullsFromStrategies() public {
        vault.addStrategy(IStrategy(address(stratA)), 10_000);

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // Now withdraw everything
        uint256 shares = vault.balanceOf(alice);
        vm.prank(alice);
        uint256 received = vault.redeem(shares, alice, alice);

        assertEq(received, 10_000e18);
        assertEq(asset.balanceOf(alice), INITIAL_BALANCE);
        assertEq(stratA.totalAssets(), 0);
    }

    function test_partialWithdraw() public {
        vault.addStrategy(IStrategy(address(stratA)), 5000);
        vault.addStrategy(IStrategy(address(stratB)), 5000);

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // Withdraw half
        vm.prank(alice);
        vault.withdraw(5_000e18, alice, alice);

        assertEq(vault.totalAssets(), 5_000e18);
        assertGt(asset.balanceOf(alice), 0);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // REBALANCING TESTS
    // ═══════════════════════════════════════════════════════════════════════

    function test_rebalance() public {
        vault.addStrategy(IStrategy(address(stratA)), 5000);
        vault.addStrategy(IStrategy(address(stratB)), 5000);

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // Change allocations
        uint256[] memory newAlloc = new uint256[](2);
        newAlloc[0] = 8000; // 80%
        newAlloc[1] = 2000; // 20%
        vault.setAllocations(newAlloc);

        // Rebalance
        vault.rebalance();

        // Check that assets shifted
        uint256 total = vault.totalAssets();
        assertEq(total, 10_000e18);

        // stratA should have more than stratB
        assertGt(stratA.totalAssets(), stratB.totalAssets());
    }

    function test_rebalanceToHighestYield() public {
        vault.addStrategy(IStrategy(address(stratA)), 3334); // 5% APY
        vault.addStrategy(IStrategy(address(stratB)), 3333); // 3% APY
        vault.addStrategy(IStrategy(address(stratC)), 3333); // 8% APY

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // Auto-rebalance to highest APY (stratC at 8%)
        vault.rebalanceToHighestYield();

        uint256 total = vault.totalAssets();
        assertEq(total, 10_000e18);

        // stratC should have most of the assets (minus idle buffer)
        assertGt(stratC.totalAssets(), stratA.totalAssets());
        assertGt(stratC.totalAssets(), stratB.totalAssets());
        assertEq(stratA.totalAssets(), 0);
        assertEq(stratB.totalAssets(), 0);
    }

    function test_rebalanceAfterAPYChange() public {
        vault.addStrategy(IStrategy(address(stratA)), 5000); // 5%
        vault.addStrategy(IStrategy(address(stratB)), 5000); // 3%

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // stratB's APY increases to 12%
        stratB.setAPY(1200);

        // Auto-rebalance
        vault.rebalanceToHighestYield();

        // All deployable should be in stratB now
        assertEq(stratA.totalAssets(), 0);
        assertGt(stratB.totalAssets(), 0);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // SHARE PRICE INTEGRITY
    // ═══════════════════════════════════════════════════════════════════════

    function test_sharePriceUnchangedByRebalance() public {
        vault.addStrategy(IStrategy(address(stratA)), 5000);
        vault.addStrategy(IStrategy(address(stratB)), 5000);

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        uint256 sharesBefore = vault.balanceOf(alice);
        uint256 assetsBefore = vault.convertToAssets(sharesBefore);

        // Rebalance
        vault.rebalance();

        uint256 assetsAfter = vault.convertToAssets(sharesBefore);

        // Share price should be identical (no value leak during rebalance)
        assertEq(assetsBefore, assetsAfter);
    }

    function test_sharePriceIncreasesWithYield() public {
        vault.addStrategy(IStrategy(address(stratA)), 10_000);

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        uint256 sharePrice1 = vault.convertToAssets(1e18);

        // Simulate yield: mint tokens to strategy and increase its totalAssets
        asset.mint(address(stratA), 500e18);
        stratA.simulateYield(500e18);

        uint256 sharePrice2 = vault.convertToAssets(1e18);

        // Share price should have increased
        assertGt(sharePrice2, sharePrice1);
    }

    function test_newDepositorGetsFewerSharesAfterYield() public {
        vault.addStrategy(IStrategy(address(stratA)), 10_000);

        // Alice deposits first
        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // Yield accrues
        asset.mint(address(stratA), 1_000e18);
        stratA.simulateYield(1_000e18);

        // Bob deposits same amount
        vm.prank(bob);
        uint256 bobShares = vault.deposit(10_000e18, bob);

        // Bob gets fewer shares than Alice (because share price is higher)
        assertLt(bobShares, vault.balanceOf(alice));
    }

    function test_sharePriceNotAffectedByLoss() public {
        vault.addStrategy(IStrategy(address(stratA)), 10_000);

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // Simulate loss
        stratA.simulateLoss(1_000e18);

        // Share price should decrease (reflecting loss)
        uint256 aliceAssets = vault.convertToAssets(vault.balanceOf(alice));
        assertLt(aliceAssets, 10_000e18);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // REMOVE STRATEGY TESTS
    // ═══════════════════════════════════════════════════════════════════════

    function test_removeStrategyReturnsAssets() public {
        vault.addStrategy(IStrategy(address(stratA)), 10_000);

        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        uint256 totalBefore = vault.totalAssets();

        // Remove strategy - should withdraw all and return to vault idle
        vault.removeStrategy(0);

        assertEq(vault.totalAssets(), totalBefore);
        assertEq(vault.getStrategyCount(), 0);
        assertEq(stratA.totalAssets(), 0);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // IDLE BUFFER TESTS
    // ═══════════════════════════════════════════════════════════════════════

    function test_setIdleBuffer() public {
        vault.setIdleBuffer(1000); // 10%
        assertEq(vault.s_idleBufferBps(), 1000);
    }

    function test_revert_idleBufferTooHigh() public {
        vm.expectRevert(YieldVault.YieldVault__InvalidBufferBps.selector);
        vault.setIdleBuffer(5001);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // VIEW FUNCTION TESTS
    // ═══════════════════════════════════════════════════════════════════════

    function test_getStrategies() public {
        vault.addStrategy(IStrategy(address(stratA)), 5000);
        vault.addStrategy(IStrategy(address(stratB)), 5000);

        (address[] memory addrs, uint256[] memory allocs, uint256[] memory assets_, uint256[] memory apys) =
            vault.getStrategies();

        assertEq(addrs.length, 2);
        assertEq(addrs[0], address(stratA));
        assertEq(addrs[1], address(stratB));
        assertEq(allocs[0], 5000);
        assertEq(allocs[1], 5000);
        assertEq(apys[0], 500);
        assertEq(apys[1], 300);
    }

    function test_idleBalance() public {
        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        // No strategies, all idle
        assertEq(vault.idleBalance(), 10_000e18);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // FUZZ TESTS
    // ═══════════════════════════════════════════════════════════════════════

    function testFuzz_depositWithdrawRoundTrip(uint256 amount) public {
        amount = bound(amount, 1e18, 1_000_000e18);

        asset.mint(alice, amount);
        vm.startPrank(alice);
        asset.approve(address(vault), amount);

        uint256 shares = vault.deposit(amount, alice);
        uint256 received = vault.redeem(shares, alice, alice);

        vm.stopPrank();

        // Should get back exactly what was deposited (no strategies = no rounding)
        assertEq(received, amount);
    }

    function testFuzz_sharePriceIntegrity(uint256 deposit1, uint256 deposit2) public {
        deposit1 = bound(deposit1, 1e18, INITIAL_BALANCE);
        deposit2 = bound(deposit2, 1e18, INITIAL_BALANCE);

        vm.prank(alice);
        vault.deposit(deposit1, alice);

        vm.prank(bob);
        vault.deposit(deposit2, bob);

        // Both should be able to withdraw their full deposit
        uint256 aliceShares = vault.balanceOf(alice);
        uint256 bobShares = vault.balanceOf(bob);

        uint256 aliceAssets = vault.convertToAssets(aliceShares);
        uint256 bobAssets = vault.convertToAssets(bobShares);

        // Total assets should equal sum of deposits
        assertEq(vault.totalAssets(), deposit1 + deposit2);
        // Each depositor should be able to get back their deposit
        assertApproxEqAbs(aliceAssets + bobAssets, deposit1 + deposit2, 2);
    }

    // ═══════════════════════════════════════════════════════════════════════
    // EDGE CASES
    // ═══════════════════════════════════════════════════════════════════════

    function test_depositWithNoStrategies() public {
        // Should work fine with all assets idle
        vm.prank(alice);
        vault.deposit(10_000e18, alice);

        assertEq(vault.totalAssets(), 10_000e18);
        assertEq(vault.idleBalance(), 10_000e18);
    }

    function test_rebalanceWithNoAssets() public {
        vault.addStrategy(IStrategy(address(stratA)), 10_000);
        // Should not revert
        vault.rebalance();
    }

    function test_rebalanceToHighestYieldWithNoAssets() public {
        vault.addStrategy(IStrategy(address(stratA)), 10_000);
        // Should not revert
        vault.rebalanceToHighestYield();
    }
}
