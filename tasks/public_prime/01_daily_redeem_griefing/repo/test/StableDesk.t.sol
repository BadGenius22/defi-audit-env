// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {StableMintDesk} from "../src/StableMintDesk.sol";
import {StableRedeemDesk} from "../src/StableRedeemDesk.sol";

contract StableDeskTest is TestBase {
    MockERC20 internal col;
    MockERC20 internal usd;
    StableRedeemDesk internal redeemDesk;
    StableMintDesk internal mintDesk;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);

    uint256 internal constant CAP = 100_000e18;

    function setUp() public {
        vm.warp(10 days);
        col = new MockERC20("Collateral", "COL", 18);
        usd = new MockERC20("Protocol USD", "PUSD", 18);
        redeemDesk = new StableRedeemDesk(address(col), address(usd), CAP);
        mintDesk = new StableMintDesk(address(col), address(usd), address(redeemDesk));
        redeemDesk.setMintDesk(address(mintDesk));

        col.mint(alice, 500_000e18);
        col.mint(bob, 500_000e18);

        // Alice mints on Day 10 and holds overnight to Day 11.
        vm.startPrank(alice);
        col.approve(address(mintDesk), type(uint256).max);
        usd.approve(address(redeemDesk), type(uint256).max);
        mintDesk.directMint(150_000e18);
        vm.stopPrank();

        vm.startPrank(bob);
        col.approve(address(mintDesk), type(uint256).max);
        usd.approve(address(redeemDesk), type(uint256).max);
        vm.stopPrank();

        vm.warp(11 days);
    }

    function test_honestHolderInstantRedeemWithinCap() public {
        uint256 beforeCol = col.balanceOf(alice);
        vm.prank(alice);
        (bool paid, uint256 reqId) = redeemDesk.directRedeem(1_000e18);

        assertTrue(paid, "honest holder should be paid instantly");
        assertEq(reqId, 0, "no queue id when paid instantly");
        assertEq(col.balanceOf(alice) - beforeCol, 1_000e18, "collateral payout mismatch");
        assertEq(redeemDesk.remainingDailyInstantCap(), CAP - 1_000e18, "remaining cap mismatch");
    }

    function test_overCapRedeemQueuesAndAdminSettles() public {
        uint256 beforeCol = col.balanceOf(alice);
        vm.prank(alice);
        (bool paid, uint256 reqId) = redeemDesk.directRedeem(120_000e18);

        assertFalse(paid, "over-cap redeem must queue");
        assertEq(reqId, 1, "expected first queue id");
        assertEq(col.balanceOf(alice), beforeCol, "queued redeem should not pay yet");

        redeemDesk.settleQueued(reqId);
        assertEq(col.balanceOf(alice) - beforeCol, 120_000e18, "settled payout mismatch");
    }

    function test_capResetsNextDay() public {
        vm.prank(alice);
        (bool paid1,) = redeemDesk.directRedeem(CAP);
        assertTrue(paid1, "day 11 full cap redeem");
        assertEq(redeemDesk.remainingDailyInstantCap(), 0, "cap exhausted");

        vm.warp(12 days);
        assertEq(redeemDesk.remainingDailyInstantCap(), CAP, "cap resets on new day");
        vm.prank(alice);
        (bool paid2,) = redeemDesk.directRedeem(5_000e18);
        assertTrue(paid2, "day 12 instant redeem succeeds");
    }
}
