// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {MockPriceFeed} from "../src/MockPriceFeed.sol";
import {OracleVaultRouter} from "../src/OracleVaultRouter.sol";

contract OracleVaultRouterTest is TestBase {
    MockERC20 internal stable;
    MockERC20 internal fastCol;
    MockPriceFeed internal fastFeed;
    OracleVaultRouter internal router;

    address internal alice = address(0xA11CE);

    function setUp() public {
        vm.warp(100 days);
        stable = new MockERC20("Vault USD", "VUSD", 18);
        fastCol = new MockERC20("Fast Collateral", "FAST", 18);
        fastFeed = new MockPriceFeed(8, 1e8, block.timestamp);
        router = new OracleVaultRouter(address(stable), 1 hours);
        router.registerCollateral(address(fastCol), address(fastFeed));

        fastCol.mint(alice, 10_000e18);
        vm.startPrank(alice);
        fastCol.approve(address(router), type(uint256).max);
        stable.approve(address(router), type(uint256).max);
        vm.stopPrank();
    }

    function test_freshFastFeedMintAndRedeem() public {
        vm.prank(alice);
        uint256 out = router.mint(address(fastCol), 1_000e18);
        assertEq(out, 1_000e18, "mint out mismatch");
        assertEq(stable.balanceOf(alice), 1_000e18, "stable balance mismatch");

        vm.prank(alice);
        uint256 colOut = router.redeem(address(fastCol), 400e18);
        assertEq(colOut, 400e18, "redeem out mismatch");
    }

    function test_fastFeedRevertsPastOneHour() public {
        vm.warp(block.timestamp + 1 hours + 1);
        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.mint(address(fastCol), 100e18);
    }

    function test_invalidNegativeOrZeroPriceReverts() public {
        fastFeed.setRoundData(0, block.timestamp);
        vm.prank(alice);
        vm.expectRevert(bytes("INVALID_PRICE"));
        router.quoteCollateralPrice(address(fastCol));
    }
}
