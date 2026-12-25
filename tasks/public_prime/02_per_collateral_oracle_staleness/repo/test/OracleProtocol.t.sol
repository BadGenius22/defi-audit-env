// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {MockPriceFeed} from "../src/MockPriceFeed.sol";
import {PriceFeedRegistry} from "../src/PriceFeedRegistry.sol";
import {MintHandler} from "../src/MintHandler.sol";
import {RedeemHandler} from "../src/RedeemHandler.sol";
import {ProtocolFacade} from "../src/ProtocolFacade.sol";

contract OracleProtocolTest is TestBase {
    MockERC20 internal stable;
    MockERC20 internal fastCol;
    MockPriceFeed internal fastFeed;
    PriceFeedRegistry internal registry;
    MintHandler internal mintHandler;
    RedeemHandler internal redeemHandler;
    ProtocolFacade internal facade;

    address internal alice = address(0xA11CE);

    function setUp() public {
        vm.warp(100 days);
        stable = new MockERC20("Vault USD", "VUSD", 18);
        fastCol = new MockERC20("Fast Collateral", "FAST", 18);
        fastFeed = new MockPriceFeed(8, 1e8, block.timestamp);

        registry = new PriceFeedRegistry(1 hours);
        registry.registerCollateral(address(fastCol), address(fastFeed));
        redeemHandler = new RedeemHandler(address(stable), address(registry));
        mintHandler = new MintHandler(address(stable), address(registry), address(redeemHandler));
        facade = new ProtocolFacade(address(mintHandler), address(redeemHandler));

        fastCol.mint(alice, 10_000e18);
        vm.startPrank(alice);
        fastCol.approve(address(mintHandler), type(uint256).max);
        stable.approve(address(redeemHandler), type(uint256).max);
        vm.stopPrank();
    }

    function test_freshFastFeedMintAndRedeem() public {
        vm.prank(alice);
        uint256 out = facade.mint(address(fastCol), 1_000e18);
        assertEq(out, 1_000e18, "mint out mismatch");

        vm.prank(alice);
        uint256 colOut = facade.redeem(address(fastCol), 400e18);
        assertEq(colOut, 400e18, "redeem out mismatch");
    }

    function test_fastFeedRevertsPastOneHour() public {
        vm.warp(block.timestamp + 1 hours + 1);
        vm.prank(alice);
        vm.expectRevert(bytes("STALE_PRICE"));
        facade.mint(address(fastCol), 100e18);
    }

    function test_invalidZeroPriceReverts() public {
        fastFeed.setRoundData(0, block.timestamp);
        vm.expectRevert(bytes("INVALID_PRICE"));
        facade.quotePrice(address(fastCol));
    }
}
