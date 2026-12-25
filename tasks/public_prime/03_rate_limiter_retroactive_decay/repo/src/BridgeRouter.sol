// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {QuotaRegistry} from "./QuotaRegistry.sol";
import {BridgeGateway} from "./BridgeGateway.sol";
import {BridgeTokenPool} from "./BridgeTokenPool.sol";
import {BridgeFeeMathLib} from "./BridgeFeeMathLib.sol";

/// @title BridgeRouter
/// @notice Peripheral quoting and batch dispatch router for cross-chain bridge transfers.
contract BridgeRouter {
    QuotaRegistry public immutable quotaRegistry;
    BridgeGateway public immutable gateway;
    BridgeTokenPool public immutable pool;

    event RoutedPoolBridge(uint32 indexed routeId, address indexed user, uint256 grossAmount, uint256 netAmount);

    constructor(address _quotaRegistry, address _gateway, address _pool) {
        require(_quotaRegistry != address(0) && _gateway != address(0) && _pool != address(0), "ZERO_ADDR");
        quotaRegistry = QuotaRegistry(_quotaRegistry);
        gateway = BridgeGateway(_gateway);
        pool = BridgeTokenPool(_pool);
    }

    function bridgeTokensWithMinNet(uint32 routeId, uint256 grossAmount, uint256 minNetOut)
        external
        returns (uint256 netAmount)
    {
        require(grossAmount > 0, "ZERO_AMOUNT");
        MockERC20 token = pool.token();
        require(token.transferFrom(msg.sender, address(this), grossAmount), "PULL_TOKEN_FAILED");
        require(token.approve(address(pool), grossAmount), "APPROVE_POOL_FAILED");

        netAmount = pool.lockForBridge(routeId, grossAmount);
        require(netAmount >= minNetOut, "NET_SLIPPAGE");
        emit RoutedPoolBridge(routeId, msg.sender, grossAmount, netAmount);
    }

    function quotePoolOutbound(uint32 routeId, uint256 grossAmount)
        external
        view
        returns (uint256 netAmount, uint256 fee, bool withinQuota)
    {
        (netAmount, fee) = BridgeFeeMathLib.computeNetAfterFee(grossAmount, pool.feeBps());
        uint256 avail = quotaRegistry.availableCapacity(address(pool), routeId, true);
        withinQuota = netAmount <= avail;
    }

    function canGatewayDispatch(uint32 routeId, uint256 amount) external view returns (bool) {
        if (gateway.outboundPaused() || amount == 0) return false;
        return amount <= quotaRegistry.availableCapacity(address(gateway), routeId, true);
    }
}
