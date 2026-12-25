// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title DeskConfig
/// @notice Governance policy store for mint/redeem order limits, reserve buffer targets, and queue SLA bounds.
contract DeskConfig {
    uint256 public constant BPS = 10_000;
    uint256 public constant MAX_SETTLEMENT_DELAY = 7 days;

    address public immutable admin;
    address public treasury;

    uint256 public minMintAmount;
    uint256 public minRedeemAmount;
    uint256 public maxSingleOrderAmount;
    uint256 public targetLiquidReserveBps;
    uint256 public queueSettlementSla;

    event TreasuryUpdated(address indexed previousTreasury, address indexed newTreasury);
    event OrderBoundsUpdated(uint256 minMintAmount, uint256 minRedeemAmount, uint256 maxSingleOrderAmount);
    event TargetReserveUpdated(uint256 previousBps, uint256 newBps);
    event SettlementSlaUpdated(uint256 previousSla, uint256 newSla);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor(address initialTreasury) {
        require(initialTreasury != address(0), "ZERO_TREASURY");
        admin = msg.sender;
        treasury = initialTreasury;
        minMintAmount = 1e18;
        minRedeemAmount = 1e18;
        maxSingleOrderAmount = 5_000_000e18;
        targetLiquidReserveBps = 2_500;
        queueSettlementSla = 1 days;
    }

    function setTreasury(address nextTreasury) external onlyAdmin {
        require(nextTreasury != address(0), "ZERO_TREASURY");
        address prev = treasury;
        treasury = nextTreasury;
        emit TreasuryUpdated(prev, nextTreasury);
    }

    function setOrderBounds(uint256 newMinMint, uint256 newMinRedeem, uint256 newMaxOrder) external onlyAdmin {
        require(newMinMint > 0 && newMinRedeem > 0, "ZERO_MIN");
        require(newMaxOrder >= newMinMint && newMaxOrder >= newMinRedeem, "INVALID_MAX");
        minMintAmount = newMinMint;
        minRedeemAmount = newMinRedeem;
        maxSingleOrderAmount = newMaxOrder;
        emit OrderBoundsUpdated(newMinMint, newMinRedeem, newMaxOrder);
    }

    function setTargetLiquidReserveBps(uint256 newBps) external onlyAdmin {
        require(newBps <= BPS, "INVALID_BPS");
        uint256 prev = targetLiquidReserveBps;
        targetLiquidReserveBps = newBps;
        emit TargetReserveUpdated(prev, newBps);
    }

    function setQueueSettlementSla(uint256 newSla) external onlyAdmin {
        require(newSla >= 1 hours && newSla <= MAX_SETTLEMENT_DELAY, "SLA_OUT_OF_RANGE");
        uint256 prev = queueSettlementSla;
        queueSettlementSla = newSla;
        emit SettlementSlaUpdated(prev, newSla);
    }

    function isValidMintSize(uint256 amount) external view returns (bool) {
        return amount >= minMintAmount && amount <= maxSingleOrderAmount;
    }

    function isValidRedeemSize(uint256 amount) external view returns (bool) {
        return amount >= minRedeemAmount && amount <= maxSingleOrderAmount;
    }

    function requiredLiquidReserve(uint256 totalSupply) external view returns (uint256) {
        return (totalSupply * targetLiquidReserveBps + BPS - 1) / BPS;
    }
}
