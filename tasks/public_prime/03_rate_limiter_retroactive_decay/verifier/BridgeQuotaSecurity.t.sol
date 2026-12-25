// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {QuotaRegistry} from "../src/QuotaRegistry.sol";
import {BridgeGateway} from "../src/BridgeGateway.sol";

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
}
