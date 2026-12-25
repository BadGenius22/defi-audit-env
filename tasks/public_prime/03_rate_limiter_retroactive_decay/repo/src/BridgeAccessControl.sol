// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title BridgeAccessControl
/// @notice Role registry and emergency pause flags for the cross-chain bridge gateway, pool, and rate limiter.
contract BridgeAccessControl {
    address public owner;
    address public pendingOwner;
    address public guardian;

    bool public globalBridgePaused;
    mapping(uint32 => bool) public routePaused;
    mapping(address => bool) public isQuotaAdmin;
    mapping(address => bool) public isRelayer;

    event OwnershipTransferStarted(address indexed currentOwner, address indexed nextOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event GuardianUpdated(address indexed previousGuardian, address indexed newGuardian);
    event QuotaAdminUpdated(address indexed account, bool active);
    event RelayerUpdated(address indexed account, bool active);
    event GlobalPauseUpdated(bool paused);
    event RoutePauseUpdated(uint32 indexed routeId, bool paused);

    modifier onlyOwner() {
        require(msg.sender == owner, "ONLY_OWNER");
        _;
    }

    modifier onlyGuardianOrOwner() {
        require(msg.sender == guardian || msg.sender == owner, "ONLY_GUARDIAN");
        _;
    }

    constructor(address initialOwner, address initialGuardian) {
        require(initialOwner != address(0), "ZERO_OWNER");
        owner = initialOwner;
        guardian = initialGuardian == address(0) ? initialOwner : initialGuardian;
        isQuotaAdmin[initialOwner] = true;
        isRelayer[initialOwner] = true;
    }

    function transferOwnership(address nextOwner) external onlyOwner {
        require(nextOwner != address(0), "ZERO_OWNER");
        pendingOwner = nextOwner;
        emit OwnershipTransferStarted(owner, nextOwner);
    }

    function acceptOwnership() external {
        require(msg.sender == pendingOwner, "NOT_PENDING_OWNER");
        address prev = owner;
        owner = pendingOwner;
        pendingOwner = address(0);
        emit OwnershipTransferred(prev, owner);
    }

    function setGuardian(address nextGuardian) external onlyOwner {
        require(nextGuardian != address(0), "ZERO_GUARDIAN");
        address prev = guardian;
        guardian = nextGuardian;
        emit GuardianUpdated(prev, nextGuardian);
    }

    function setQuotaAdmin(address account, bool active) external onlyOwner {
        require(account != address(0), "ZERO_ACCOUNT");
        isQuotaAdmin[account] = active;
        emit QuotaAdminUpdated(account, active);
    }

    function setRelayer(address account, bool active) external onlyOwner {
        require(account != address(0), "ZERO_ACCOUNT");
        isRelayer[account] = active;
        emit RelayerUpdated(account, active);
    }

    function setGlobalBridgePaused(bool paused) external onlyGuardianOrOwner {
        globalBridgePaused = paused;
        emit GlobalPauseUpdated(paused);
    }

    function setRoutePaused(uint32 routeId, bool paused) external onlyGuardianOrOwner {
        routePaused[routeId] = paused;
        emit RoutePauseUpdated(routeId, paused);
    }

    function isRouteOperational(uint32 routeId) external view returns (bool) {
        return !globalBridgePaused && !routePaused[routeId];
    }
}
