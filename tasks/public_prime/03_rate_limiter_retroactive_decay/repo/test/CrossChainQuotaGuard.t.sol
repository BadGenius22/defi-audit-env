// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {CrossChainQuotaGuard} from "../src/CrossChainQuotaGuard.sol";

contract CrossChainQuotaGuardTest is TestBase {
    CrossChainQuotaGuard internal guard;
    address internal bridge = address(0xB100);
    uint32 internal constant ROUTE = 42161;

    function setUp() public {
        vm.warp(1_000);
        guard = new CrossChainQuotaGuard();
        guard.setCaller(bridge, true);
        guard.setQuota(bridge, ROUTE, true, 100e18, 1_000);
    }

    function test_linearDecayAndEnforcement() public {
        vm.prank(bridge);
        guard.consume(ROUTE, true, 100e18);
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 0, "bucket should be full");

        vm.prank(bridge);
        vm.expectRevert(bytes("QUOTA_EXCEEDED"));
        guard.consume(ROUTE, true, 1e18);

        vm.warp(1_500);
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 50e18, "half window should decay 50");

        vm.prank(bridge);
        guard.consume(ROUTE, true, 50e18);
        assertEq(guard.availableCapacity(bridge, ROUTE, true), 0, "remaining capacity consumed");
    }

    function test_unlimitedAndPerTxSentinels() public {
        guard.setQuota(bridge, ROUTE, false, 0, 1_000);
        assertEq(guard.availableCapacity(bridge, ROUTE, false), type(uint256).max, "limit=0 is unlimited");
        vm.prank(bridge);
        guard.consume(ROUTE, false, 1_000_000e18);

        guard.setQuota(bridge, 10, true, 25e18, 0);
        assertEq(guard.availableCapacity(bridge, 10, true), 25e18, "window=0 is per-tx cap");
        vm.prank(bridge);
        guard.consume(10, true, 25e18);
        vm.prank(bridge);
        guard.consume(10, true, 25e18);

        vm.prank(bridge);
        vm.expectRevert(bytes("QUOTA_EXCEEDED"));
        guard.consume(10, true, 26e18);
    }
}
