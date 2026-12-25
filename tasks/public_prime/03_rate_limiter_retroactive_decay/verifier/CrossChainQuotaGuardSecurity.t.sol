// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {CrossChainQuotaGuard} from "../src/CrossChainQuotaGuard.sol";

contract CrossChainQuotaGuardSecurityTest is TestBase {
    CrossChainQuotaGuard internal guard;
    address internal bridge = address(0x4001);
    uint32 internal constant ROUTE = 42161;

    function setUp() public {
        vm.warp(1_000);
        guard = new CrossChainQuotaGuard();
        guard.setCaller(bridge, true);
        guard.setQuota(bridge, ROUTE, true, 100e18, 1_000);
    }

    /// @notice Kills baseline (gets 200), naive wipe (gets 200), and timestamp-only stamp (gets 100).
    function test_raisingLimitPreservesExactActiveInFlight() public {
        vm.prank(bridge);
        guard.consume(ROUTE, true, 100e18);

        // +500s elapsed on (100, 1000s) -> earned decay = 50, active inFlight = 50.
        vm.warp(1_500);
        guard.setQuota(bridge, ROUTE, true, 200e18, 1_000);

        assertEq(guard.currentInFlight(bridge, ROUTE, true), 50e18, "active inFlight must remain 50");
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 150e18, "available must be 200 - 50 = 150");

        // Attempting 151 must revert; 150 must succeed.
        vm.prank(bridge);
        vm.expectRevert(bytes("QUOTA_EXCEEDED"));
        guard.consume(ROUTE, true, 151e18);

        vm.prank(bridge);
        guard.consume(ROUTE, true, 150e18);
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 0, "bucket should now be exhausted");
    }

    /// @notice Kills baseline (gets 100), naive wipe (gets 100), and timestamp-only stamp (gets 0),
    /// and verifies exact forward decay under the new window.
    function test_shrinkingWindowPreservesInFlightAndAppliesNewForwardDecay() public {
        vm.prank(bridge);
        guard.consume(ROUTE, true, 100e18);

        // +500s elapsed on (100, 1000s) -> settled inFlight = 50.
        vm.warp(1_500);
        guard.setQuota(bridge, ROUTE, true, 100e18, 400);

        assertEq(guard.currentInFlight(bridge, ROUTE, true), 50e18, "settled inFlight must be 50");
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 50e18, "available must be 50");

        // +100s forward under new rate (100 / 400s => 25 decay): inFlight = 25, available = 75.
        vm.warp(1_600);
        assertEq(guard.currentInFlight(bridge, ROUTE, true), 25e18, "forward decay under new window mismatch");
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 75e18, "forward available mismatch");
    }

    /// @notice Kills baseline (gets 0, false DoS), naive wipe (gets 60), and timestamp-only stamp (gets 0).
    function test_loweringLimitPreservesEarnedDecayWithoutFalseDoS() public {
        vm.prank(bridge);
        guard.consume(ROUTE, true, 100e18);

        // +500s elapsed on (100, 1000s) -> settled inFlight = 50.
        vm.warp(1_500);
        guard.setQuota(bridge, ROUTE, true, 60e18, 1_000);

        assertEq(guard.currentInFlight(bridge, ROUTE, true), 50e18, "settled inFlight must stay 50");
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 10e18, "available must be 60 - 50 = 10");

        vm.prank(bridge);
        guard.consume(ROUTE, true, 10e18);
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 0, "10 valid transfer must succeed");
    }

    function test_sentinelTransitionsAndSiblingBucketIsolation() public {
        // Configure sibling inbound bucket separately.
        guard.setQuota(bridge, ROUTE, false, 80e18, 800);
        vm.prank(bridge);
        guard.consume(ROUTE, false, 80e18);

        // Consume outbound, warp +400s, reconfigure outbound to window=0 (per-tx) then back.
        vm.prank(bridge);
        guard.consume(ROUTE, true, 100e18);
        vm.warp(1_400);

        guard.setQuota(bridge, ROUTE, true, 30e18, 0);
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 30e18, "window=0 per-tx cap must hold");

        // Sibling inbound bucket must be completely untouched: 80 - (80 * 400 / 800) = 40 inFlight => 40 available.
        assertEq(guard.currentInFlight(bridge, ROUTE, false), 40e18, "sibling inbound bucket must be isolated");
        assertEq(guard.availableCapacity(bridge, ROUTE, false), 40e18, "sibling inbound available mismatch");

        // Transitioning outbound from window=0 to rolling (100, 1000) starts clean (no phantom stale debt).
        guard.setQuota(bridge, ROUTE, true, 100e18, 1_000);
        assertEq(guard.currentInFlight(bridge, ROUTE, true), 0, "transition from per-tx sentinel should have 0 inFlight");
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

        vm.prank(bridge);
        guard.consume(ROUTE, true, 100e18);

        vm.warp(1_000 + elapsed1);
        uint256 expectedSettled = 100e18 - ((100e18 * elapsed1) / 1_000);

        guard.setQuota(bridge, ROUTE, true, newLimit, newWindow);
        assertEq(guard.currentInFlight(bridge, ROUTE, true), expectedSettled, "settled inFlight mismatch");

        uint256 expectedAvailNow = newLimit > expectedSettled ? newLimit - expectedSettled : 0;
        assertEq(guard.availableCapacity(bridge, ROUTE, true), expectedAvailNow, "immediate available mismatch");

        vm.warp(1_000 + elapsed1 + elapsed2);
        uint256 expectedAfter;
        if (elapsed2 >= newWindow) {
            expectedAfter = 0;
        } else {
            uint256 forwardDecay = (newLimit * elapsed2) / newWindow;
            expectedAfter = expectedSettled > forwardDecay ? expectedSettled - forwardDecay : 0;
        }
        assertEq(guard.currentInFlight(bridge, ROUTE, true), expectedAfter, "forward decay inFlight mismatch");
    }
}
