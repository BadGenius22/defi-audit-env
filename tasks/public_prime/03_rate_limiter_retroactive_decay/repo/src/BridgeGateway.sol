// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {QuotaRegistry} from "./QuotaRegistry.sol";

/// @title BridgeGateway
/// @notice Cross-chain transfer gateway enforcing directional quotas via QuotaRegistry.
contract BridgeGateway {
    QuotaRegistry public immutable quotaRegistry;
    address public immutable admin;
    bool public outboundPaused;

    uint256 public totalOutboundVolume;
    uint256 public totalInboundVolume;

    event OutboundDispatched(uint32 indexed routeId, address indexed sender, uint256 amount);
    event InboundSettled(uint32 indexed routeId, address indexed recipient, uint256 amount);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor(address _quotaRegistry) {
        require(_quotaRegistry != address(0), "ZERO_ADDR");
        quotaRegistry = QuotaRegistry(_quotaRegistry);
        admin = msg.sender;
    }

    function setOutboundPaused(bool paused) external onlyAdmin {
        outboundPaused = paused;
    }

    function sendOutbound(uint32 routeId, uint256 amount) external {
        require(!outboundPaused, "OUTBOUND_PAUSED");
        require(amount > 0, "ZERO_AMOUNT");
        quotaRegistry.consumeQuota(routeId, true, amount);
        totalOutboundVolume += amount;
        emit OutboundDispatched(routeId, msg.sender, amount);
    }

    function settleInbound(uint32 routeId, address recipient, uint256 amount) external onlyAdmin {
        require(recipient != address(0) && amount > 0, "INVALID_INBOUND");
        quotaRegistry.consumeQuota(routeId, false, amount);
        totalInboundVolume += amount;
        emit InboundSettled(routeId, recipient, amount);
    }
}
