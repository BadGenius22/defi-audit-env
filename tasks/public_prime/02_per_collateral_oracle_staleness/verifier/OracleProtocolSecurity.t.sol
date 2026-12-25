// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {MockPriceFeed} from "../src/MockPriceFeed.sol";
import {PriceFeedRegistry} from "../src/PriceFeedRegistry.sol";
import {MintHandler} from "../src/MintHandler.sol";
import {RedeemHandler} from "../src/RedeemHandler.sol";
import {ProtocolFacade} from "../src/ProtocolFacade.sol";
import {ProtocolRouter} from "../src/ProtocolRouter.sol";

contract OracleProtocolSecurityTest is TestBase {
    MockERC20 internal stable;
    MockERC20 internal fastCol;
    MockERC20 internal slowCol;
    MockERC20 internal sharedCol;

    MockPriceFeed internal fastFeed;
    MockPriceFeed internal slowFeed;

    PriceFeedRegistry internal registry;
    MintHandler internal mintHandler;
    RedeemHandler internal redeemHandler;
    ProtocolFacade internal facade;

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

        registry = new PriceFeedRegistry(1 hours);
        registry.registerCollateral(address(fastCol), address(fastFeed));
        registry.registerCollateral(address(slowCol), address(slowFeed));
        registry.registerCollateral(address(sharedCol), address(slowFeed));

        redeemHandler = new RedeemHandler(address(stable), address(registry));
        mintHandler = new MintHandler(address(stable), address(registry), address(redeemHandler));
        facade = new ProtocolFacade(address(mintHandler), address(redeemHandler));

        fastCol.mint(alice, 100_000e18);
        slowCol.mint(alice, 100_000e18);
        sharedCol.mint(alice, 100_000e18);

        fastCol.mint(address(redeemHandler), 50_000e18);
        slowCol.mint(address(redeemHandler), 50_000e18);
        sharedCol.mint(address(redeemHandler), 50_000e18);
        stable.mint(alice, 50_000e18);

        vm.startPrank(alice);
        fastCol.approve(address(mintHandler), type(uint256).max);
        slowCol.approve(address(mintHandler), type(uint256).max);
        sharedCol.approve(address(mintHandler), type(uint256).max);
        stable.approve(address(redeemHandler), type(uint256).max);
        vm.stopPrank();
    }

    function test_configuredSlowCollateralSucceedsAcrossAllFlows() public {
        registry.setCollateralMaxStaleness(address(slowCol), 24 hours);
        vm.warp(block.timestamp + 12 hours);

        assertEq(facade.quotePrice(address(slowCol)), 1e18, "quote should succeed at 12h");
        assertEq(facade.quoteSettlementCollateral(address(slowCol), 500e18), 500e18, "settlement quote at 12h");

        vm.startPrank(alice);
        assertEq(facade.mint(address(slowCol), 1_000e18), 1_000e18, "mint should succeed at 12h");
        assertEq(facade.redeem(address(slowCol), 400e18), 400e18, "redeem should succeed at 12h");
        assertEq(facade.settleQueuedRedeem(address(slowCol), 300e18), 300e18, "queued settle at 12h");
        vm.stopPrank();

        vm.warp(block.timestamp + 12 hours + 1);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.quotePrice(address(slowCol));

        vm.expectRevert(bytes("STALE_PRICE"));
        facade.quoteSettlementCollateral(address(slowCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.mint(address(slowCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.redeem(address(slowCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.settleQueuedRedeem(address(slowCol), 100e18);
    }

    function test_fastCollateralRemainsStrictAtOneHour() public {
        registry.setCollateralMaxStaleness(address(slowCol), 24 hours);
        vm.warp(block.timestamp + 2 hours);

        vm.expectRevert(bytes("STALE_PRICE"));
        facade.quotePrice(address(fastCol));

        vm.expectRevert(bytes("STALE_PRICE"));
        facade.quoteSettlementCollateral(address(fastCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.mint(address(fastCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.redeem(address(fastCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.settleQueuedRedeem(address(fastCol), 100e18);
    }

    function test_unconfiguredCollateralSharingSlowFeedKeepsDefaultLimit() public {
        registry.setCollateralMaxStaleness(address(slowCol), 24 hours);
        vm.warp(block.timestamp + 6 hours);

        assertEq(facade.quotePrice(address(slowCol)), 1e18, "slowCol should work at 6h");
        assertEq(facade.quoteSettlementCollateral(address(slowCol), 250e18), 250e18, "slowCol settle at 6h");

        vm.expectRevert(bytes("STALE_PRICE"));
        facade.quotePrice(address(sharedCol));

        vm.expectRevert(bytes("STALE_PRICE"));
        facade.quoteSettlementCollateral(address(sharedCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.mint(address(sharedCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.redeem(address(sharedCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.settleQueuedRedeem(address(sharedCol), 100e18);
    }

    function test_resetCollateralStalenessToZeroRestoresDefault() public {
        registry.setCollateralMaxStaleness(address(slowCol), 24 hours);
        registry.setCollateralMaxStaleness(address(slowCol), 0);

        vm.warp(block.timestamp + 2 hours);
        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.mint(address(slowCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.settleQueuedRedeem(address(slowCol), 100e18);
    }

    function test_onlyAdminAndFutureTimestampProtectionAcrossAllPaths() public {
        vm.prank(attacker);
        vm.expectRevert(bytes("ONLY_ADMIN"));
        registry.setCollateralMaxStaleness(address(slowCol), 24 hours);

        registry.setCollateralMaxStaleness(address(slowCol), 24 hours);
        slowFeed.setRoundData(1e8, block.timestamp + 60);

        vm.prank(alice);
        vm.expectRevert(bytes("INVALID_TIMESTAMP"));
        facade.mint(address(slowCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("INVALID_TIMESTAMP"));
        facade.redeem(address(slowCol), 100e18);

        vm.expectRevert(bytes("INVALID_TIMESTAMP"));
        facade.quoteSettlementCollateral(address(slowCol), 100e18);

        vm.prank(alice);
        vm.expectRevert(bytes("INVALID_TIMESTAMP"));
        facade.settleQueuedRedeem(address(slowCol), 100e18);
    }

    function test_sixDecimalCollateralMintRedeemAndSettlementScaleCorrectly() public {
        MockERC20 usdc = new MockERC20("USD Coin", "USDC", 6);
        MockPriceFeed usdcFeed = new MockPriceFeed(8, 1e8, block.timestamp);
        registry.registerCollateral(address(usdc), address(usdcFeed));
        registry.setCollateralMaxStaleness(address(usdc), 24 hours);

        usdc.mint(alice, 10_000e6);
        vm.prank(alice);
        usdc.approve(address(mintHandler), type(uint256).max);

        vm.warp(block.timestamp + 6 hours);

        vm.prank(alice);
        uint256 minted = facade.mint(address(usdc), 1_000e6);
        assertEq(minted, 1_000e18, "1000 USDC (6 dec) must mint 1000e18 stablecoins");

        assertEq(
            facade.quoteSettlementCollateral(address(usdc), 250e18),
            250e6,
            "settlement quote for 250e18 stable must be 250e6 USDC"
        );

        vm.prank(alice);
        uint256 redeemed = facade.redeem(address(usdc), 400e18);
        assertEq(redeemed, 400e6, "instant redeem of 400e18 stable must pay 400e6 USDC");

        vm.prank(alice);
        uint256 settled = facade.settleQueuedRedeem(address(usdc), 300e18);
        assertEq(settled, 300e6, "queued settlement of 300e18 stable must pay 300e6 USDC");
        assertEq(usdc.balanceOf(address(redeemHandler)), 300e6, "exact USDC reserve remaining");
    }

    function test_deprecatedCollateralBlocksMintsWhileAllowingRedeemAndSettle() public {
        registry.setCollateralMaxStaleness(address(slowCol), 24 hours);
        registry.deprecateCollateral(address(slowCol));

        vm.prank(alice);
        vm.expectRevert();
        facade.mint(address(slowCol), 100e18);

        vm.warp(block.timestamp + 6 hours);
        vm.startPrank(alice);
        assertEq(facade.redeem(address(slowCol), 200e18), 200e18, "deprecated collateral must remain redeemable");
        assertEq(
            facade.settleQueuedRedeem(address(slowCol), 150e18),
            150e18,
            "deprecated collateral must remain settleable"
        );
        vm.stopPrank();
    }

    function test_routerSwapCollateralEnforcesOutputUnitsAndDecimals() public {
        MockERC20 usdc = new MockERC20("USD Coin", "USDC", 6);
        MockPriceFeed usdcFeed = new MockPriceFeed(8, 1e8, block.timestamp);
        registry.registerCollateral(address(usdc), address(usdcFeed));

        // 1 FAST = $2 (18 dec), 1 USDC = $1 (6 dec).
        fastFeed.setRoundData(2e8, block.timestamp);
        usdc.mint(address(redeemHandler), 10_000e6);
        usdc.mint(alice, 10_000e6);

        ProtocolRouter router = new ProtocolRouter(address(facade));
        assertEq(router.previewSwapOut(address(fastCol), address(usdc), 500e18), 1_000e6, "previewSwapOut decimal mismatch");

        vm.startPrank(alice);
        fastCol.approve(address(router), type(uint256).max);
        // Swapping 500 FAST ($1,000) -> 1,000e6 USDC. Requesting minOut = 1,500e6 USDC MUST revert SWAP_SLIPPAGE
        // (baseline checks mintedStable 1,000e18 >= 1,500e6 and falsely passes!).
        vm.expectRevert(bytes("SWAP_SLIPPAGE"));
        router.swapCollateral(address(fastCol), address(usdc), 500e18, 1_500e6);

        uint256 got = router.swapCollateral(address(fastCol), address(usdc), 500e18, 1_000e6);
        assertEq(got, 1_000e6, "exact USDC output on valid swap");
        vm.stopPrank();
    }
}
