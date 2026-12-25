// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title DeskAccessControl
/// @notice Role and pause administration for the stablecoin mint and redemption desk system.
contract DeskAccessControl {
    address public owner;
    address public pendingOwner;
    address public guardian;

    bool public mintingPaused;
    bool public instantRedeemPaused;

    mapping(address => bool) public isSettlementOperator;
    mapping(address => bool) public isCapAdmin;
    mapping(address => bool) public isCustodian;

    event OwnershipTransferStarted(address indexed currentOwner, address indexed nextOwner);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event GuardianUpdated(address indexed previousGuardian, address indexed newGuardian);
    event SettlementOperatorUpdated(address indexed account, bool active);
    event CapAdminUpdated(address indexed account, bool active);
    event CustodianUpdated(address indexed account, bool active);
    event DeskPauseUpdated(bool mintingPaused, bool instantRedeemPaused);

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
        isSettlementOperator[initialOwner] = true;
        isCapAdmin[initialOwner] = true;
        isCustodian[initialOwner] = true;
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

    function setSettlementOperator(address account, bool active) external onlyOwner {
        require(account != address(0), "ZERO_ACCOUNT");
        isSettlementOperator[account] = active;
        emit SettlementOperatorUpdated(account, active);
    }

    function setCapAdmin(address account, bool active) external onlyOwner {
        require(account != address(0), "ZERO_ACCOUNT");
        isCapAdmin[account] = active;
        emit CapAdminUpdated(account, active);
    }

    function setCustodian(address account, bool active) external onlyOwner {
        require(account != address(0), "ZERO_ACCOUNT");
        isCustodian[account] = active;
        emit CustodianUpdated(account, active);
    }

    function setPauseFlags(bool pauseMinting, bool pauseInstantRedeem) external onlyGuardianOrOwner {
        mintingPaused = pauseMinting;
        instantRedeemPaused = pauseInstantRedeem;
        emit DeskPauseUpdated(pauseMinting, pauseInstantRedeem);
    }

    function canSettleQueue(address account) external view returns (bool) {
        return account == owner || isSettlementOperator[account];
    }

    function canAdjustCap(address account) external view returns (bool) {
        return account == owner || isCapAdmin[account];
    }
}
