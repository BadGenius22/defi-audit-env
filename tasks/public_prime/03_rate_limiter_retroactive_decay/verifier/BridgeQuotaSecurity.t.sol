// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {QuotaRegistry} from "../src/QuotaRegistry.sol";
import {BridgeGateway} from "../src/BridgeGateway.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {BridgeTokenPool} from "../src/BridgeTokenPool.sol";

contract BridgeQuotaSecurityTest is TestBase {
    QuotaRegistry internal registry;
    BridgeGateway internal gateway;
    address internal alice = address(0x4001);
    uint32 internal constant ROUTE = 42161;

    function setUp() public {
        vm.warp(1_000);
        registry = new QuotaRegistry();
        gateway = new BridgeGateway(address(registry));
        registry.setCaller(address(gateway), true);
        registry.setQuota(address(gateway), ROUTE, true, 100e18, 1_000);
    }

    function test_raisingLimitPreservesExactActiveInFlight() public {
        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 100e18);

        vm.warp(1_500);
        registry.setQuota(address(gateway), ROUTE, true, 200e18, 1_000);

        assertEq(registry.currentInFlight(address(gateway), ROUTE, true), 50e18, "active inFlight must remain 50");
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 150e18, "available must be 150");

        vm.prank(alice);
        vm.expectRevert(bytes("QUOTA_EXCEEDED"));
        gateway.sendOutbound(ROUTE, 151e18);

        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 150e18);
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 0, "bucket should now be exhausted");
    }

    function test_shrinkingWindowPreservesInFlightAndAppliesNewForwardDecay() public {
        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 100e18);

        vm.warp(1_500);
        registry.setQuota(address(gateway), ROUTE, true, 100e18, 400);

        assertEq(registry.currentInFlight(address(gateway), ROUTE, true), 50e18, "settled inFlight must be 50");
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 50e18, "available must be 50");

        vm.warp(1_600);
        assertEq(registry.currentInFlight(address(gateway), ROUTE, true), 25e18, "forward decay mismatch");
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 75e18, "forward available mismatch");
    }

    function test_loweringLimitPreservesEarnedDecayWithoutFalseDoS() public {
        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 100e18);

        vm.warp(1_500);
        registry.setQuota(address(gateway), ROUTE, true, 60e18, 1_000);

        assertEq(registry.currentInFlight(address(gateway), ROUTE, true), 50e18, "settled inFlight must stay 50");
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 10e18, "available must be 10");

        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 10e18);
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 0, "10 transfer must succeed");
    }

    function test_sentinelTransitionsAndSiblingBucketIsolation() public {
        registry.setQuota(address(gateway), ROUTE, false, 80e18, 800);
        gateway.settleInbound(ROUTE, alice, 80e18);

        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 100e18);
        vm.warp(1_400);

        registry.setQuota(address(gateway), ROUTE, true, 30e18, 0);
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 30e18, "window=0 per-tx cap must hold");

        assertEq(registry.currentInFlight(address(gateway), ROUTE, false), 40e18, "sibling inbound bucket isolated");
        assertEq(registry.availableCapacity(address(gateway), ROUTE, false), 40e18, "sibling inbound available");

        registry.setQuota(address(gateway), ROUTE, true, 100e18, 1_000);
        assertEq(registry.currentInFlight(address(gateway), ROUTE, true), 0, "per-tx -> rolling starts at 0");
    }

    function test_largeCapDecayDoesNotOverflow() public {
        uint256 hugeLimit = type(uint256).max / 10;
        registry.setQuota(address(gateway), 99, true, hugeLimit, 1_000);

        vm.prank(alice);
        gateway.sendOutbound(99, hugeLimit);

        // elapsed = 500 -> hugeLimit * 500 overflows uint256 unless 512-bit mulDiv is used.
        vm.warp(1_500);
        uint256 expectedDecay = hugeLimit / 2;
        uint256 expectedInFlight = hugeLimit - expectedDecay;
        assertEq(registry.currentInFlight(address(gateway), 99, true), expectedInFlight, "512-bit decay mismatch");
        assertEq(registry.availableCapacity(address(gateway), 99, true), expectedDecay, "available mismatch");
    }

    function testFuzz_reconfigPreservesSettledInFlightAndForwardDecay(
        uint32 elapsed1Raw,
        uint32 elapsed2Raw,
        uint64 newLimitRaw,
        uint32 newWindowRaw
    ) public {
        uint256 elapsed1 = (uint256(elapsed1Raw) % 900) + 1;
        uint256 elapsed2 = (uint256(elapsed2Raw) % 900) + 1;
        uint256 newLimit = ((uint256(newLimitRaw) % 500) + 10) * 1e18;
        uint256 newWindow = (uint256(newWindowRaw) % 2_000) + 100;

        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 100e18);

        vm.warp(1_000 + elapsed1);
        uint256 expectedSettled = 100e18 - ((100e18 * elapsed1) / 1_000);

        registry.setQuota(address(gateway), ROUTE, true, newLimit, newWindow);
        assertEq(registry.currentInFlight(address(gateway), ROUTE, true), expectedSettled, "settled mismatch");

        uint256 expectedAvailNow = newLimit > expectedSettled ? newLimit - expectedSettled : 0;
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), expectedAvailNow, "avail mismatch");

        vm.warp(1_000 + elapsed1 + elapsed2);
        uint256 expectedAfter;
        if (elapsed2 >= newWindow) {
            expectedAfter = 0;
        } else {
            uint256 forwardDecay = (newLimit * elapsed2) / newWindow;
            expectedAfter = expectedSettled > forwardDecay ? expectedSettled - forwardDecay : 0;
        }
        assertEq(registry.currentInFlight(address(gateway), ROUTE, true), expectedAfter, "forward mismatch");
    }

    function test_poolInboundReleaseUsesInboundBucketAndSweepProtectsLockedPrincipal() public {
        MockERC20 tok = new MockERC20("Bridge Token", "BRG", 18);
        BridgeTokenPool pool = new BridgeTokenPool(address(tok), address(registry), 100); // 1% fee
        registry.setCaller(address(pool), true);
        registry.setQuota(address(pool), ROUTE, true, 100e18, 1_000);
        registry.setQuota(address(pool), ROUTE, false, 60e18, 1_000);

        tok.mint(alice, 200e18);
        vm.prank(alice);
        tok.approve(address(pool), type(uint256).max);

        // Lock 100e18 gross -> 1e18 fee, 99e18 locked principal, 99e18 outbound quota consumed (1e18 outbound left).
        vm.prank(alice);
        uint256 net = pool.lockForBridge(ROUTE, 100e18);
        assertEq(net, 99e18, "net bridged amount mismatch");

        // Sweep fees to treasury: MUST transfer only 1e18 accrued fee, NOT the 99e18 locked liquidity!
        address treasury = address(0x4099);
        uint256 swept = pool.sweepFees(treasury);
        assertEq(swept, 1e18, "sweepFees must sweep only accruedFees");
        assertEq(tok.balanceOf(treasury), 1e18, "treasury fee balance mismatch");
        assertEq(tok.balanceOf(address(pool)), 99e18, "locked bridge principal must remain intact");

        // Inbound release of 50e18 MUST consume inbound bucket (cap 60e18), NOT outbound bucket (only 1e18 left)!
        pool.releaseFromBridge(keccak256("msg-1"), ROUTE, alice, 50e18);
        assertEq(registry.currentInFlight(address(pool), ROUTE, false), 50e18, "inbound bucket must record 50e18");
        assertEq(registry.currentInFlight(address(pool), ROUTE, true), 99e18, "outbound bucket must stay at 99e18");
        assertEq(tok.balanceOf(address(pool)), 49e18, "remaining locked pool liquidity");

        // Exceeding remaining inbound cap (10e18 left) must revert QUOTA_EXCEEDED.
        vm.expectRevert(bytes("QUOTA_EXCEEDED"));
        pool.releaseFromBridge(keccak256("msg-2"), ROUTE, alice, 15e18);
    }

    function test_poolFeeRoundingUpAndRefundReplayProtection() public {
        MockERC20 tok = new MockERC20("Bridge Token", "BRG", 18);
        BridgeTokenPool pool = new BridgeTokenPool(address(tok), address(registry), 100); // 1% fee
        registry.setCaller(address(pool), true);
        registry.setQuota(address(pool), ROUTE, true, 1_000e18, 1_000);

        tok.mint(alice, 1_000e18);
        vm.prank(alice);
        tok.approve(address(pool), type(uint256).max);

        // Dust transfer of 50 wei at 1% fee must round fee UP to 1 wei (not 0 wei!).
        vm.prank(alice);
        uint256 netDust = pool.lockForBridge(ROUTE, 50);
        assertEq(netDust, 49, "small transfer must pay at least 1 wei fee");
        assertEq(pool.accruedFees(), 1, "accruedFees must capture rounded-up fee");

        // Lock 100e18 -> 99e18 locked + 1e18 fee.
        vm.prank(alice);
        pool.lockForBridge(ROUTE, 100e18);
        uint256 lockedBefore = pool.totalLocked();

        bytes32 txId = keccak256("failed-tx-1");
        pool.refundFailedBridge(txId, alice, 50e18);
        assertEq(pool.totalLocked(), lockedBefore - 50e18, "refund must decrement totalLocked");
        assertEq(
            tok.balanceOf(address(pool)),
            pool.totalLocked() + pool.accruedFees(),
            "pool balance must match totalLocked + accruedFees after refund"
        );

        // Replaying same transferId MUST revert.
        vm.expectRevert(bytes("ALREADY_REFUNDED"));
        pool.refundFailedBridge(txId, alice, 50e18);
    }
}
