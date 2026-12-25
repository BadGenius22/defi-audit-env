// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title OraclePolicyStore
/// @notice Governance store for heartbeat policy ceilings, per-collateral mint caps, and reserve safety buffers.
contract OraclePolicyStore {
    struct CollateralPolicy {
        bool configured;
        uint256 mintCapStable;
        uint256 minOrderStable;
        uint256 maxAllowedHeartbeat;
        uint16 reserveHaircutBps;
    }

    uint256 public constant BPS = 10_000;
    uint256 public constant HARD_MAX_HEARTBEAT = 7 days;

    address public immutable admin;
    uint256 public globalMintCapStable;
    address[] private _collaterals;
    mapping(address => CollateralPolicy) private _policies;

    event CollateralPolicyUpdated(
        address indexed collateral,
        uint256 mintCapStable,
        uint256 maxAllowedHeartbeat,
        uint16 reserveHaircutBps
    );
    event GlobalMintCapUpdated(uint256 previousCap, uint256 newCap);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor(uint256 initialGlobalCap) {
        admin = msg.sender;
        globalMintCapStable = initialGlobalCap;
    }

    function setCollateralPolicy(
        address collateral,
        uint256 mintCapStable,
        uint256 minOrderStable,
        uint256 maxAllowedHeartbeat,
        uint16 reserveHaircutBps
    ) external onlyAdmin {
        require(collateral != address(0), "ZERO_COLLATERAL");
        require(maxAllowedHeartbeat > 0 && maxAllowedHeartbeat <= HARD_MAX_HEARTBEAT, "INVALID_HEARTBEAT");
        require(reserveHaircutBps <= 2_500, "HAIRCUT_TOO_HIGH");

        if (!_policies[collateral].configured) {
            _collaterals.push(collateral);
        }

        _policies[collateral] = CollateralPolicy({
            configured: true,
            mintCapStable: mintCapStable,
            minOrderStable: minOrderStable,
            maxAllowedHeartbeat: maxAllowedHeartbeat,
            reserveHaircutBps: reserveHaircutBps
        });

        emit CollateralPolicyUpdated(collateral, mintCapStable, maxAllowedHeartbeat, reserveHaircutBps);
    }

    function setGlobalMintCap(uint256 nextCap) external onlyAdmin {
        uint256 prev = globalMintCapStable;
        globalMintCapStable = nextCap;
        emit GlobalMintCapUpdated(prev, nextCap);
    }

    function getCollateralPolicy(address collateral) external view returns (CollateralPolicy memory) {
        return _policies[collateral];
    }

    function getTrackedCollaterals() external view returns (address[] memory) {
        return _collaterals;
    }

    function isHeartbeatWithinPolicy(address collateral, uint256 proposedHeartbeat) external view returns (bool) {
        CollateralPolicy memory p = _policies[collateral];
        if (!p.configured) return proposedHeartbeat <= HARD_MAX_HEARTBEAT;
        return proposedHeartbeat <= p.maxAllowedHeartbeat;
    }

    function applyReserveHaircut(address collateral, uint256 grossUsd18) external view returns (uint256) {
        CollateralPolicy memory p = _policies[collateral];
        if (!p.configured || p.reserveHaircutBps == 0) return grossUsd18;
        return (grossUsd18 * (BPS - p.reserveHaircutBps)) / BPS;
    }
}
