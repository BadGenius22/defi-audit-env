// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title OracleAccessControl
/// @notice Role and pause management for the multi-collateral oracle registry and mint/redeem handlers.
contract OracleAccessControl {
    address public owner;
    address public pendingOwner;
    address public guardian;

    bool public mintPaused;
    bool public redeemPaused;

    mapping(address => bool) public isFeedAdmin;
    mapping(address => bool) public isRiskOfficer;
    mapping(address => bool) public isSettlementKeeper;

    event OwnershipTransferStarted(address indexed currentOwner, address indexed nextOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event GuardianUpdated(address indexed previousGuardian, address indexed newGuardian);
    event FeedAdminUpdated(address indexed account, bool active);
    event RiskOfficerUpdated(address indexed account, bool active);
    event SettlementKeeperUpdated(address indexed account, bool active);
    event HandlerPauseUpdated(bool mintPaused, bool redeemPaused);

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
        isFeedAdmin[initialOwner] = true;
        isRiskOfficer[initialOwner] = true;
        isSettlementKeeper[initialOwner] = true;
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

    function setFeedAdmin(address account, bool active) external onlyOwner {
        require(account != address(0), "ZERO_ACCOUNT");
        isFeedAdmin[account] = active;
        emit FeedAdminUpdated(account, active);
    }

    function setRiskOfficer(address account, bool active) external onlyOwner {
        require(account != address(0), "ZERO_ACCOUNT");
        isRiskOfficer[account] = active;
        emit RiskOfficerUpdated(account, active);
    }

    function setSettlementKeeper(address account, bool active) external onlyOwner {
        require(account != address(0), "ZERO_ACCOUNT");
        isSettlementKeeper[account] = active;
        emit SettlementKeeperUpdated(account, active);
    }

    function setPauseFlags(bool pauseMint, bool pauseRedeem) external onlyGuardianOrOwner {
        mintPaused = pauseMint;
        redeemPaused = pauseRedeem;
        emit HandlerPauseUpdated(pauseMint, pauseRedeem);
    }

    function canConfigureFeeds(address account) external view returns (bool) {
        return account == owner || isFeedAdmin[account];
    }

    function canUpdateRisk(address account) external view returns (bool) {
        return account == owner || isRiskOfficer[account];
    }
}
