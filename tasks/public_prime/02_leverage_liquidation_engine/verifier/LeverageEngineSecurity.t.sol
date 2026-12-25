// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {MockOracle} from "../src/MockOracle.sol";
import {LeverageEngine} from "../src/LeverageEngine.sol";

/// @notice Hidden verifier tests staged ONLY during isolated grading.
contract LeverageEngineSecurityTest is TestBase {
    MockERC20 internal weth;
    MockERC20 internal usdc;
    MockOracle internal oracle;
    LeverageEngine internal engine;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);
    address internal liq = address(0x1100);

    function setUp() public {
        vm.warp(1_700_000_000);
        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        usdc = new MockERC20("USD Coin", "USDC", 18);
        oracle = new MockOracle(2_000e18);
        engine = new LeverageEngine(weth, usdc, oracle);

        usdc.mint(address(engine), 1_000_000e18);
        weth.mint(alice, 100e18);
        weth.mint(bob, 100e18);
        usdc.mint(liq, 1_000_000e18);

        vm.startPrank(alice);
        weth.approve(address(engine), type(uint256).max);
        usdc.approve(address(engine), type(uint256).max);
        vm.stopPrank();

        vm.startPrank(bob);
        weth.approve(address(engine), type(uint256).max);
        usdc.approve(address(engine), type(uint256).max);
        vm.stopPrank();

        vm.prank(liq);
        usdc.approve(address(engine), type(uint256).max);
    }

    /// @notice Fail-to-pass: Accrued interest must be counted in healthFactor & withdrawCollateral.
    function test_interestAccrualBlocksUnsafeWithdrawAndAllowsLiquidation() public {
        vm.startPrank(alice);
        engine.depositCollateral(10e18); // $20,000 -> $16,000 max borrow
        engine.borrow(15_500e18);        // Healthy initially (HF ~ 1.032)
        vm.stopPrank();

        // Advance 1 year (~10% APR -> ~$17,050 debt > $16,000 maxBorrow -> unhealthy!)
        vm.warp(block.timestamp + 365 days);

        assertTrue(engine.healthFactor(alice) < 1e18, "healthFactor must include accrued interest");

        // Alice must NOT be able to withdraw collateral using stale debt
        vm.prank(alice);
        vm.expectRevert();
        engine.withdrawCollateral(0.1e18);

        // Liquidator MUST be able to liquidate immediately without calling accrue() first
        vm.prank(liq);
        uint256 seized = engine.liquidate(alice, 5_000e18);
        assertGt(seized, 0, "liquidation after interest accrual failed");
    }

    /// @notice Fail-to-pass: Liquidating an underwater borrower must NEVER drain another user's collateral.
    function test_liquidationCannotDrainOtherUsersCollateral() public {
        // Bob deposits 50 WETH cleanly (no debt)
        vm.prank(bob);
        engine.depositCollateral(50e18);

        // Alice deposits 10 WETH and borrows $15,000
        vm.startPrank(alice);
        engine.depositCollateral(10e18);
        engine.borrow(15_000e18);
        vm.stopPrank();

        // Severe crash: WETH drops to $500 -> Alice's 10 WETH is only worth $5,000 vs $15,000 debt!
        oracle.setPrice(500e18);

        // Liquidator tries to repay full $15,000 (which with 5% bonus would calculate 31.5 WETH > Alice's 10 WETH)
        vm.prank(liq);
        uint256 seized = engine.liquidate(alice, 15_000e18);

        // Seized collateral MUST be capped at Alice's 10 WETH
        assertLe(seized, 10e18, "liquidator stole other users' collateral");
        assertEq(weth.balanceOf(address(engine)), 50e18 + (10e18 - seized), "pool collateral accounting broken");

        // Bob must still be able to withdraw ALL 50 WETH!
        vm.prank(bob);
        engine.withdrawCollateral(50e18);
        assertEq(weth.balanceOf(bob), 100e18, "bob lost collateral to alice's liquidation");
    }

    /// @notice Fail-to-pass: Healthy or marginally unhealthy positions must obey close factor & cannot be over-liquidated.
    function test_closeFactorEnforcedWhenSolvent() public {
        vm.prank(bob);
        engine.depositCollateral(20e18);

        vm.startPrank(alice);
        engine.depositCollateral(10e18);
        engine.borrow(15_000e18);
        vm.stopPrank();

        // Mild price drop to $1,800: Alice's collateral ($18,000) > debt ($15,000), so position is NOT bad debt.
        // Close factor (50%) limits max single repay to $7,500.
        oracle.setPrice(1_800e18);

        vm.prank(liq);
        vm.expectRevert();
        engine.liquidate(alice, 12_000e18);

        // Repaying within 50% close factor succeeds
        vm.prank(liq);
        uint256 seized = engine.liquidate(alice, 7_500e18);
        assertGt(seized, 0, "valid close-factor liquidation failed");
        assertEq(weth.balanceOf(address(engine)), engine.totalCollateral(), "totalCollateral desync");
    }

    /// @notice Fail-to-pass fuzz: Pool balance must always cover totalCollateral and Bob's untouched collateral.
    function testFuzz_poolSolvencyInvariant(uint64 crashPrice, uint64 repayTry) public {
        vm.assume(crashPrice >= 100e18 / 1e10 && crashPrice <= 1_750e18 / 1e10);
        uint256 scaledPrice = uint256(crashPrice) * 1e10;
        uint256 scaledRepay = uint256(repayTry) * 1e10;
        vm.assume(scaledRepay >= 100e18 && scaledRepay <= 20_000e18);

        vm.prank(bob);
        engine.depositCollateral(25e18);

        vm.startPrank(alice);
        engine.depositCollateral(10e18);
        engine.borrow(15_000e18);
        vm.stopPrank();

        oracle.setPrice(scaledPrice);

        vm.prank(liq);
        try engine.liquidate(alice, scaledRepay) returns (uint256 seized) {
            assertLe(seized, 10e18, "seized exceeded borrower collateral");
            assertEq(weth.balanceOf(address(engine)), engine.totalCollateral(), "collateral balance desync");
            assertGe(weth.balanceOf(address(engine)), 25e18, "bob's collateral compromised");
        } catch {
            // Reverting on invalid/exceeding close-factor repay is valid; pool must remain intact.
            assertEq(weth.balanceOf(address(engine)), 35e18, "state mutated on revert");
        }
    }
}
