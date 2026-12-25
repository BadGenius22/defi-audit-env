// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {QuotaRegistry} from "./QuotaRegistry.sol";

/// @title BridgeTokenPool
/// @notice Escrows bridged ERC20 liquidity for outbound transfers, collects protocol fees, and releases inbound transfers under directional quotas.
contract BridgeTokenPool {
    uint256 public constant BPS = 10_000;
    uint256 public constant MAX_FEE_BPS = 500;

    MockERC20 public immutable token;
    QuotaRegistry public immutable quotaRegistry;
    address public immutable admin;

    uint256 public feeBps;
    uint256 public totalLocked;
    uint256 public accruedFees;

    mapping(bytes32 => bool) public processedMessages;
    mapping(bytes32 => bool) public refundedTransfers;

    event BridgeLocked(uint32 indexed routeId, address indexed sender, uint256 grossAmount, uint256 netAmount, uint256 fee);
    event BridgeReleased(bytes32 indexed messageId, uint32 indexed routeId, address indexed recipient, uint256 amount);
    event BridgeRefunded(bytes32 indexed transferId, address indexed recipient, uint256 amount);
    event FeesSwept(address indexed to, uint256 amount);
    event FeeBpsUpdated(uint256 previousFeeBps, uint256 newFeeBps);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor(address _token, address _quotaRegistry, uint256 _feeBps) {
        require(_token != address(0) && _quotaRegistry != address(0), "ZERO_ADDR");
        require(_feeBps <= MAX_FEE_BPS, "FEE_TOO_HIGH");
        token = MockERC20(_token);
        quotaRegistry = QuotaRegistry(_quotaRegistry);
        admin = msg.sender;
        feeBps = _feeBps;
    }

    function setFeeBps(uint256 nextFeeBps) external onlyAdmin {
        require(nextFeeBps <= MAX_FEE_BPS, "FEE_TOO_HIGH");
        uint256 prev = feeBps;
        feeBps = nextFeeBps;
        emit FeeBpsUpdated(prev, nextFeeBps);
    }

    function lockForBridge(uint32 routeId, uint256 grossAmount) external returns (uint256 netAmount) {
        require(grossAmount > 0, "ZERO_AMOUNT");
        uint256 fee = (grossAmount * feeBps + BPS - 1) / BPS;
        netAmount = grossAmount - fee;
        require(netAmount > 0, "ZERO_NET");

        quotaRegistry.consumeQuota(routeId, true, netAmount);

        require(token.transferFrom(msg.sender, address(this), grossAmount), "LOCK_TRANSFER_FAILED");
        totalLocked += netAmount;
        accruedFees += fee;
        emit BridgeLocked(routeId, msg.sender, grossAmount, netAmount, fee);
    }

    function releaseFromBridge(
        bytes32 messageId,
        uint32 routeId,
        address recipient,
        uint256 amount
    ) external onlyAdmin {
        require(recipient != address(0) && amount > 0, "INVALID_RELEASE");
        require(!processedMessages[messageId], "ALREADY_PROCESSED");
        require(totalLocked >= amount, "INSUFFICIENT_LOCKED");

        processedMessages[messageId] = true;
        quotaRegistry.consumeQuota(routeId, false, amount);
        totalLocked -= amount;

        require(token.transfer(recipient, amount), "RELEASE_TRANSFER_FAILED");
        emit BridgeReleased(messageId, routeId, recipient, amount);
    }

    function refundFailedBridge(bytes32 transferId, address recipient, uint256 amount) external onlyAdmin {
        require(recipient != address(0) && amount > 0, "INVALID_REFUND");
        require(!refundedTransfers[transferId], "ALREADY_REFUNDED");
        require(totalLocked >= amount, "INSUFFICIENT_LOCKED");

        refundedTransfers[transferId] = true;
        totalLocked -= amount;
        require(token.transfer(recipient, amount), "REFUND_FAILED");
        emit BridgeRefunded(transferId, recipient, amount);
    }

    function sweepFees(address to) external onlyAdmin returns (uint256 swept) {
        require(to != address(0), "ZERO_TO");
        swept = accruedFees;
        require(swept > 0, "NO_FEES");
        accruedFees = 0;
        require(token.transfer(to, swept), "SWEEP_FAILED");
        emit FeesSwept(to, swept);
    }
}
