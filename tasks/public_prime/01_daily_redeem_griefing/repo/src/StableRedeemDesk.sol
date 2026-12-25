// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";

/// @title StableRedeemDesk
/// @notice Handles instant redemptions up to a daily reserve outflow cap, queuing excess requests.
contract StableRedeemDesk {
    struct QueuedRequest {
        address user;
        uint256 amount;
        bool settled;
    }

    MockERC20 public immutable collateral;
    MockERC20 public immutable stable;
    address public immutable admin;
    address public mintDesk;

    uint256 public dailyInstantCap;
    uint256 public nextRequestId;

    mapping(uint256 => uint256) public instantRedeemedByDay;
    mapping(uint256 => QueuedRequest) public queuedRequests;

    event InstantRedeemed(address indexed user, uint256 amount);
    event RedeemQueued(uint256 indexed requestId, address indexed user, uint256 amount);
    event QueuedSettled(uint256 indexed requestId, address indexed user, uint256 amount);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor(address _collateral, address _stable, uint256 _dailyInstantCap) {
        require(_collateral != address(0) && _stable != address(0), "ZERO_ADDR");
        collateral = MockERC20(_collateral);
        stable = MockERC20(_stable);
        admin = msg.sender;
        dailyInstantCap = _dailyInstantCap;
    }

    function setMintDesk(address _mintDesk) external onlyAdmin {
        require(_mintDesk != address(0), "ZERO_ADDR");
        mintDesk = _mintDesk;
    }

    function setDailyInstantCap(uint256 newCap) external onlyAdmin {
        dailyInstantCap = newCap;
    }

    function currentDay() public view returns (uint256) {
        return block.timestamp / 1 days;
    }

    function remainingDailyInstantCap() public view returns (uint256) {
        uint256 used = instantRedeemedByDay[currentDay()];
        if (used >= dailyInstantCap) return 0;
        return dailyInstantCap - used;
    }

    /// @notice Redeem stablecoins 1:1 for collateral.
    /// Pays out immediately if within the daily instant cap; otherwise enqueues for admin settlement.
    /// @return paidInstantly True if collateral was transferred immediately, false if queued.
    /// @return requestId Queue ID when paidInstantly is false (0 when paid instantly).
    function directRedeem(uint256 amount) external returns (bool paidInstantly, uint256 requestId) {
        require(amount > 0, "ZERO_AMOUNT");
        require(stable.transferFrom(msg.sender, address(this), amount), "STABLE_TRANSFER_FAILED");
        stable.burn(address(this), amount);

        uint256 day = currentDay();
        uint256 used = instantRedeemedByDay[day];

        if (used + amount <= dailyInstantCap && collateral.balanceOf(address(this)) >= amount) {
            instantRedeemedByDay[day] = used + amount;
            require(collateral.transfer(msg.sender, amount), "COLLATERAL_TRANSFER_FAILED");
            emit InstantRedeemed(msg.sender, amount);
            return (true, 0);
        }

        requestId = ++nextRequestId;
        queuedRequests[requestId] = QueuedRequest({user: msg.sender, amount: amount, settled: false});
        emit RedeemQueued(requestId, msg.sender, amount);
        return (false, requestId);
    }

    function settleQueued(uint256 requestId) external onlyAdmin {
        QueuedRequest storage req = queuedRequests[requestId];
        require(req.user != address(0), "UNKNOWN_REQUEST");
        require(!req.settled, "ALREADY_SETTLED");
        req.settled = true;
        require(collateral.transfer(req.user, req.amount), "COLLATERAL_TRANSFER_FAILED");
        emit QueuedSettled(requestId, req.user, req.amount);
    }
}
