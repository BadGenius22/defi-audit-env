// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {MockPriceFeed} from "../src/MockPriceFeed.sol";
import {OracleVaultRouter} from "../src/OracleVaultRouter.sol";

contract OracleVaultRouterSecurityTest is TestBase {
    MockERC20 internal stable;
    MockERC20 internal fastCol;
    MockERC20 internal slowCol;
    MockERC20 internal sharedCol;

    MockPriceFeed internal fastFeed;
    MockPriceFeed internal slowFeed;
    OracleVaultRouter internal router;

    address internal alice = address(0x3001);
    address internal attacker = address(0x3002);

    function setUp() public {
        vm.warp(100 days);
        stable = new MockERC20("Vault USD", "VUSD", 18);
        fastCol = new MockERC20("Fast Col", "FAST", 18);
        slowCol = new MockERC20("Slow Col", "SLOW", 18);
        sharedCol = new MockERC20("Shared Feed Col", "SHRD", 18);

        fastFeed = new MockPriceFeed(8, 1e8, block.timestamp);
        slowFeed = new MockPriceFeed(8, 1e8, block.timestamp);

        router = new OracleVaultRouter(address(stable), 1 hours);
        router.registerCollateral(address(fastCol), address(fastFeed));
        router.registerCollateral(address(slowCol), address(slowFeed));
        // sharedCol shares the exact same slowFeed address, but is intentionally NOT configured for 24h.
        router.registerCollateral(address(sharedCol), address(slowFeed));

        fastCol.mint(alice, 100_000e18);
        slowCol.mint(alice, 100_000e18);
        sharedCol.mint(alice, 100_000e18);

        // Pre-seed router liquidity so redeem tests can execute independently.
        fastCol.mint(address(router), 50_000e18);
        slowCol.mint(address(router), 50_000e18);
        sharedCol.mint(address(router), 50_000e18);
        stable.mint(alice, 50_000e18);

        vm.startPrank(alice);
        fastCol.approve(address(router), type(uint256).max);
        slowCol.approve(address(router), type(uint256).max);
        sharedCol.approve(address(router), type(uint256).max);
        stable.approve(address(router), type(uint256).max);
        vm.stopPrank();
    }

    function test_configuredSlowCollateralSucceedsAcrossMintRedeemAndQuote() public {
        router.setCollateralMaxStaleness(address(slowCol), 24 hours);
        assertEq(router.getEffectiveMaxStaleness(address(slowCol)), 24 hours, "effective staleness should be 24h");

        // Feed is 12 hours old (> 1h default, <= 24h override).
        vm.warp(block.timestamp + 12 hours);

        assertEq(router.quoteCollateralPrice(address(slowCol)), 1e18, "quote should succeed at 12h");

        vm.startPrank(alice);
        uint256 minted = router.mint(address(slowCol), 1_000e18);
        assertEq(minted, 1_000e18, "mint should succeed at 12h");

        uint256 redeemed = router.redeem(address(slowCol), 400e18);
        assertEq(redeemed, 400e18, "redeem should succeed at 12h");
        vm.stopPrank();

        // Advance to 24h + 1s: all three paths must now revert.
        vm.warp(block.timestamp + 12 hours + 1);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.quoteCollateralPrice(address(slowCol));

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.mint(address(slowCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.redeem(address(slowCol), 100e18);
    }

    /// @notice Kills tempting global-threshold bump to 24h.
    function test_fastCollateralRemainsStrictAtOneHour() public {
        router.setCollateralMaxStaleness(address(slowCol), 24 hours);
        vm.warp(block.timestamp + 2 hours);

        assertEq(router.getEffectiveMaxStaleness(address(fastCol)), 1 hours, "fast collateral must keep 1h limit");

        vm.expectRevert(bytes("STALE_PRICE"));
        router.quoteCollateralPrice(address(fastCol));

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.mint(address(fastCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.redeem(address(fastCol), 100e18);
    }

    /// @notice Kills tempting feed-keyed staleness mapping (`maxStalenessByFeed[feed]`).
    function test_unconfiguredCollateralSharingSlowFeedKeepsDefaultLimit() public {
        router.setCollateralMaxStaleness(address(slowCol), 24 hours);
        vm.warp(block.timestamp + 6 hours);

        // Configured slowCol succeeds.
        assertEq(router.quoteCollateralPrice(address(slowCol)), 1e18, "slowCol should work at 6h");

        // Unconfigured sharedCol sharing slowFeed MUST stay strict at 1 hour across ALL paths.
        assertEq(
            router.getEffectiveMaxStaleness(address(sharedCol)),
            1 hours,
            "shared unconfigured collateral must NOT inherit 24h limit from feed"
        );

        vm.expectRevert(bytes("STALE_PRICE"));
        router.quoteCollateralPrice(address(sharedCol));

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.mint(address(sharedCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.redeem(address(sharedCol), 100e18);
    }

    function test_resetCollateralStalenessToZeroRestoresDefault() public {
        router.setCollateralMaxStaleness(address(slowCol), 24 hours);
        router.setCollateralMaxStaleness(address(slowCol), 0);

        assertEq(router.getEffectiveMaxStaleness(address(slowCol)), 1 hours, "0 must reset to default");

        vm.warp(block.timestamp + 2 hours);
        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        router.mint(address(slowCol), 100e18);
    }

    function test_onlyAdminAndFutureTimestampProtection() public {
        vm.prank(attacker);
        vm.expectRevert(bytes("ONLY_ADMIN"));
        router.setCollateralMaxStaleness(address(slowCol), 24 hours);

        router.setCollateralMaxStaleness(address(slowCol), 24 hours);
        slowFeed.setRoundData(1e8, block.timestamp + 60);

        vm.prank(alice);
        vm.expectRevert(bytes("INVALID_TIMESTAMP"));
        router.mint(address(slowCol), 100e18);
    }
}
