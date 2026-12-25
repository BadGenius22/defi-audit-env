// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {StableMintDesk} from "../src/StableMintDesk.sol";
import {StableRedeemDesk} from "../src/StableRedeemDesk.sol";

contract StableDeskSecurityTest is TestBase {
    MockERC20 internal col;
    MockERC20 internal usd;
    StableRedeemDesk internal redeemDesk;
    StableMintDesk internal mintDesk;

    address internal alice = address(0x2001);
    address internal carol = address(0x2002);
    address internal attacker = address(0x2003);
    address internal dave = address(0x2004);

    uint256 internal constant CAP = 100_000e18;

    function setUp() public {
        vm.warp(10 days);
        col = new MockERC20("Collateral", "COL", 18);
        usd = new MockERC20("Protocol USD", "PUSD", 18);
        redeemDesk = new StableRedeemDesk(address(col), address(usd), CAP);
        mintDesk = new StableMintDesk(address(col), address(usd), address(redeemDesk));
        redeemDesk.setMintDesk(address(mintDesk));

        address[4] memory actors = [alice, carol, attacker, dave];
        for (uint256 i = 0; i < actors.length; i++) {
            col.mint(actors[i], 500_000e18);
            vm.startPrank(actors[i]);
            col.approve(address(mintDesk), type(uint256).max);
            usd.approve(address(redeemDesk), type(uint256).max);
            vm.stopPrank();
        }

        // Alice and Carol are legitimate prior-day holders (Day 10).
        vm.prank(alice);
        mintDesk.directMint(150_000e18);
        vm.prank(carol);
        mintDesk.directMint(150_000e18);

        // Advance to Day 11.
        vm.warp(11 days);
    }

    function test_roundTripCannotBlockHonestInstantRedeem() public {
        // Attacker mints and redeems full daily cap on Day 11.
        vm.startPrank(attacker);
        mintDesk.directMint(CAP);
        redeemDesk.directRedeem(CAP);
        vm.stopPrank();

        // Honest prior holder Alice redeems 1,000 PUSD and must be paid instantly.
        uint256 aliceBefore = col.balanceOf(alice);
        vm.prank(alice);
        (bool paid, uint256 reqId) = redeemDesk.directRedeem(1_000e18);

        assertTrue(paid, "round trip griefed honest holder into queue");
        assertEq(reqId, 0, "expected instant payout with queue id 0");
        assertEq(col.balanceOf(alice) - aliceBefore, 1_000e18, "alice collateral mismatch");
    }

    /// @notice Kills the tempting net-flow fix ("today's mints increase daily allowance").
    function test_overCapRedeemStillQueuedEvenAfterNewMint() public {
        // Alice legitimately uses the full 100k daily instant cap.
        vm.prank(alice);
        (bool alicePaid,) = redeemDesk.directRedeem(CAP);
        assertTrue(alicePaid, "alice initial full-cap redeem must succeed");
        assertEq(redeemDesk.remainingDailyInstantCap(), 0, "cap must be 0 after full real redeem");

        // Dave mints 100k fresh PUSD later on Day 11.
        vm.prank(dave);
        mintDesk.directMint(CAP);

        // Carol (a prior-day holder) tries to redeem 1k on Day 11: MUST still be queued!
        uint256 carolBefore = col.balanceOf(carol);
        vm.prank(carol);
        (bool carolPaid, uint256 reqId) = redeemDesk.directRedeem(1_000e18);

        assertFalse(carolPaid, "new mint must NOT expand gross daily instant outflow cap");
        assertTrue(reqId > 0, "over-cap redeem must receive a queue id");
        assertEq(col.balanceOf(carol), carolBefore, "queued redeem must not pay immediately");
    }

    function test_sameDayMinterIsQueuedWithoutConsumingCap() public {
        vm.startPrank(attacker);
        mintDesk.directMint(60_000e18);
        (bool paid, uint256 reqId) = redeemDesk.directRedeem(60_000e18);
        vm.stopPrank();

        assertFalse(paid, "same-day minter redemption must route to queue");
        assertTrue(reqId > 0, "same-day minter must receive queue id");
        assertEq(redeemDesk.remainingDailyInstantCap(), CAP, "same-day minter must not consume daily cap");
    }

    function test_sameDayMinterCanInstantRedeemNextDay() public {
        vm.prank(dave);
        mintDesk.directMint(25_000e18);

        vm.warp(12 days);
        uint256 daveBefore = col.balanceOf(dave);
        vm.prank(dave);
        (bool paid, uint256 reqId) = redeemDesk.directRedeem(25_000e18);

        assertTrue(paid, "minter should be eligible for instant redeem on next day");
        assertEq(reqId, 0, "expected instant payout next day");
        assertEq(col.balanceOf(dave) - daveBefore, 25_000e18, "dave payout mismatch");
    }

    function testFuzz_grossInstantOutflowNeverExceedsDailyCap(
        uint96 sameDayAmtRaw,
        uint96 aliceAmtRaw,
        uint96 carolAmtRaw
    ) public {
        uint256 sameDayAmt = (uint256(sameDayAmtRaw) % 120_000e18) + 1e18;
        uint256 aliceAmt = (uint256(aliceAmtRaw) % 90_000e18) + 1e18;
        uint256 carolAmt = (uint256(carolAmtRaw) % 90_000e18) + 1e18;

        uint256 instantPaidTotal = 0;

        // Attacker mints and redeems same day.
        vm.startPrank(attacker);
        mintDesk.directMint(sameDayAmt);
        (bool attPaid,) = redeemDesk.directRedeem(sameDayAmt);
        vm.stopPrank();
        if (attPaid) instantPaidTotal += sameDayAmt;

        // Alice (prior holder) redeems within CAP -> must always succeed instantly.
        vm.prank(alice);
        (bool alicePaid,) = redeemDesk.directRedeem(aliceAmt);
        assertTrue(alicePaid, "honest alice within cap must not be blocked");
        instantPaidTotal += aliceAmt;

        // Dave mints fresh tokens same day.
        vm.prank(dave);
        mintDesk.directMint(CAP);

        // Carol (prior holder) redeems.
        vm.prank(carol);
        (bool carolPaid,) = redeemDesk.directRedeem(carolAmt);
        if (carolPaid) instantPaidTotal += carolAmt;

        assertLe(instantPaidTotal, CAP, "gross daily instant outflow exceeded daily cap");
        if (aliceAmt + carolAmt <= CAP) {
            assertTrue(carolPaid, "combined honest redeems within cap should both pay instantly");
        } else {
            assertFalse(carolPaid, "combined honest redeems over cap must queue excess");
        }
    }
}
