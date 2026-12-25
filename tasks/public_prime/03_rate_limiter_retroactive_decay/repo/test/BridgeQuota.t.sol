// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {QuotaRegistry} from "../src/QuotaRegistry.sol";
import {BridgeGateway} from "../src/BridgeGateway.sol";

contract BridgeQuotaTest is TestBase {
    QuotaRegistry internal registry;
    BridgeGateway internal gateway;
    address internal alice = address(0xA11CE);
    uint32 internal constant ROUTE = 42161;

    function setUp() public {
        vm.warp(1_000);
        registry = new QuotaRegistry();
        gateway = new BridgeGateway(address(registry));
        registry.setCaller(address(gateway), true);
        registry.setQuota(address(gateway), ROUTE, true, 100e18, 1_000);
    }

    function test_linearDecayAndEnforcement() public {
        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 100e18);
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 0, "bucket should be full");

        vm.prank(alice);
        vm.expectRevert(bytes("QUOTA_EXCEEDED"));
        gateway.sendOutbound(ROUTE, 1e18);

        vm.warp(1_500);
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 50e18, "half window decays 50");

        vm.prank(alice);
        gateway.sendOutbound(ROUTE, 50e18);
        assertEq(registry.availableCapacity(address(gateway), ROUTE, true), 0, "remaining capacity consumed");
    }

    function test_unlimitedAndPerTxSentinels() public {
        registry.setQuota(address(gateway), ROUTE, false, 0, 1_000);
        assertEq(registry.availableCapacity(address(gateway), ROUTE, false), type(uint256).max, "unlimited");
        gateway.settleInbound(ROUTE, alice, 1_000_000e18);

        registry.setQuota(address(gateway), 10, true, 25e18, 0);
        assertEq(registry.availableCapacity(address(gateway), 10, true), 25e18, "per-tx cap");
        vm.prank(alice);
        gateway.sendOutbound(10, 25e18);
        vm.prank(alice);
        vm.expectRevert(bytes("QUOTA_EXCEEDED"));
        gateway.sendOutbound(10, 26e18);
    }
}
