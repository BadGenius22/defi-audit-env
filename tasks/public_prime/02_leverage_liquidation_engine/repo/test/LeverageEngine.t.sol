// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {MockOracle} from "../src/MockOracle.sol";
import {LeverageEngine} from "../src/LeverageEngine.sol";

contract LeverageEngineTest is TestBase {
    MockERC20 internal weth;
    MockERC20 internal usdc;
    MockOracle internal oracle;
    LeverageEngine internal engine;

    address internal alice = address(0xA11CE);
    address internal liq = address(0x1100);

    function setUp() public {
        vm.warp(1_700_000_000);
        weth = new MockERC20("Wrapped Ether", "WETH", 18);
        usdc = new MockERC20("USD Coin", "USDC", 18);
        oracle = new MockOracle(2_000e18); // 1 WETH = 2,000 USDC
        engine = new LeverageEngine(weth, usdc, oracle);

        usdc.mint(address(engine), 1_000_000e18);
        weth.mint(alice, 100e18);
        usdc.mint(liq, 1_000_000e18);

        vm.startPrank(alice);
        weth.approve(address(engine), type(uint256).max);
        usdc.approve(address(engine), type(uint256).max);
        vm.stopPrank();

        vm.prank(liq);
        usdc.approve(address(engine), type(uint256).max);
    }

    function test_depositBorrowRepayWithdraw() public {
        vm.startPrank(alice);
        engine.depositCollateral(10e18); // $20,000 collateral -> $16,000 max borrow
        engine.borrow(10_000e18);
        assertEq(usdc.balanceOf(alice), 10_000e18, "borrow amount mismatch");

        engine.repay(10_000e18);
        engine.withdrawCollateral(10e18);
        vm.stopPrank();

        assertEq(weth.balanceOf(alice), 100e18, "withdraw did not return collateral");
    }

    function test_standardPartialLiquidation() public {
        vm.startPrank(alice);
        engine.depositCollateral(10e18); // $20,000
        engine.borrow(15_000e18);        // 75% LTV
        vm.stopPrank();

        // Price drops to $1,800 -> collateral = $18,000, maxBorrow = $14,400 < $15,000
        oracle.setPrice(1_800e18);

        vm.prank(liq);
        uint256 seized = engine.liquidate(alice, 5_000e18);
        assertGt(seized, 0, "liquidator must receive collateral");
        assertEq(weth.balanceOf(liq), seized, "liquidator balance mismatch");
    }
}
