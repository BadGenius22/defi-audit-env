// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {QuotaRegistry} from "./QuotaRegistry.sol";
import {BridgeGateway} from "./BridgeGateway.sol";
import {BridgeTokenPool} from "./BridgeTokenPool.sol";
import {BridgeFeeMathLib} from "./BridgeFeeMathLib.sol";

/// @title BridgeLens
/// @notice Read-only telemetry aggregator for directional rate-limit buckets, recovery windows, and pool solvency.
contract BridgeLens {
    struct BucketTelemetry {
        address caller;
        uint32 routeId;
        bool isOutbound;
        uint256 limit;
        uint256 window;
        uint256 storedInFlight;
        uint256 liveInFlight;
        uint256 availableCapacity;
        uint256 utilizationBps;
        uint256 lastUpdated;
    }

    struct PoolSolvencySnapshot {
        uint256 tokenBalance;
        uint256 totalLocked;
        uint256 accruedFees;
        uint256 feeBps;
        bool solvent;
    }

    QuotaRegistry public immutable quotaRegistry;
    BridgeGateway public immutable gateway;
    BridgeTokenPool public immutable pool;

    constructor(address _quotaRegistry, address _gateway, address _pool) {
        require(_quotaRegistry != address(0) && _gateway != address(0), "ZERO_ADDR");
        quotaRegistry = QuotaRegistry(_quotaRegistry);
        gateway = BridgeGateway(_gateway);
        pool = BridgeTokenPool(_pool);
    }

    function getBucketTelemetry(address caller, uint32 routeId, bool isOutbound)
        public
        view
        returns (BucketTelemetry memory info)
    {
        QuotaRegistry.QuotaBucket memory b = quotaRegistry.getBucket(caller, routeId, isOutbound);
        uint256 liveIn = quotaRegistry.currentInFlight(caller, routeId, isOutbound);
        uint256 avail = quotaRegistry.availableCapacity(caller, routeId, isOutbound);

        info = BucketTelemetry({
            caller: caller,
            routeId: routeId,
            isOutbound: isOutbound,
            limit: b.limit,
            window: b.window,
            storedInFlight: b.amountInFlight,
            liveInFlight: liveIn,
            availableCapacity: avail,
            utilizationBps: BridgeFeeMathLib.computeUtilizationBps(liveIn, b.limit),
            lastUpdated: b.lastUpdated
        });
    }

    function getRoutePairTelemetry(address caller, uint32 routeId)
        external
        view
        returns (BucketTelemetry memory outboundInfo, BucketTelemetry memory inboundInfo)
    {
        outboundInfo = getBucketTelemetry(caller, routeId, true);
        inboundInfo = getBucketTelemetry(caller, routeId, false);
    }

    function getPoolSolvencySnapshot() external view returns (PoolSolvencySnapshot memory snap) {
        if (address(pool) == address(0)) return snap;
        uint256 bal = pool.token().balanceOf(address(pool));
        uint256 locked = pool.totalLocked();
        uint256 fees = pool.accruedFees();
        snap = PoolSolvencySnapshot({
            tokenBalance: bal,
            totalLocked: locked,
            accruedFees: fees,
            feeBps: pool.feeBps(),
            solvent: bal >= locked + fees
        });
    }
}
