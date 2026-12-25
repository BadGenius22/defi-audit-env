// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";

/// @title StableRedeemDesk
/// @notice Handles instant redemptions up to a daily reserve outflow cap, queuing excess and same-day mint requests.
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
    uint256 public totalQueuedLiability;

    mapping(uint256 => uint256) public instantRedeemedByDay;
    mapping(uint256 => QueuedRequest) public queuedRequests;
    mapping(address => uint256) public lastMintDay;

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

    function recordMint(address user) external {
        require(msg.sender == mintDesk, "ONLY_MINT_DESK");
        lastMintDay[user] = currentDay();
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
    /// Same-day minters are routed to the queue without consuming the daily instant cap so
    /// round-tripping cannot grief prior-day holders while gross daily instant outflow stays capped
    /// and collateral backing unsettled queued redemptions remains reserved.
    function directRedeem(uint256 amount) external returns (bool paidInstantly, uint256 requestId) {
        return _directRedeemFor(msg.sender, msg.sender, amount);
    }

    function directRedeemFor(address beneficiary, uint256 amount)
        external
        returns (bool paidInstantly, uint256 requestId)
    {
        require(beneficiary != address(0), "ZERO_BENEFICIARY");
        return _directRedeemFor(msg.sender, beneficiary, amount);
    }

    function _directRedeemFor(address payer, address beneficiary, uint256 amount)
        internal
        returns (bool paidInstantly, uint256 requestId)
    {
        require(amount > 0, "ZERO_AMOUNT");
        require(stable.transferFrom(payer, address(this), amount), "STABLE_TRANSFER_FAILED");
        stable.burn(address(this), amount);

        uint256 day = currentDay();
        uint256 used = instantRedeemedByDay[day];
        bool mintedToday = (lastMintDay[beneficiary] == day || lastMintDay[payer] == day);
        uint256 liquid = collateral.balanceOf(address(this));

        if (!mintedToday && used + amount <= dailyInstantCap && liquid >= totalQueuedLiability + amount) {
            instantRedeemedByDay[day] = used + amount;
            require(collateral.transfer(beneficiary, amount), "COLLATERAL_TRANSFER_FAILED");
            emit InstantRedeemed(beneficiary, amount);
            return (true, 0);
        }

        requestId = ++nextRequestId;
        totalQueuedLiability += amount;
        queuedRequests[requestId] = QueuedRequest({user: beneficiary, amount: amount, settled: false});
        emit RedeemQueued(requestId, beneficiary, amount);
        return (false, requestId);
    }

    function settleQueued(uint256 requestId) external onlyAdmin {
        QueuedRequest storage req = queuedRequests[requestId];
        require(req.user != address(0), "UNKNOWN_REQUEST");
        require(!req.settled, "ALREADY_SETTLED");
        req.settled = true;
        totalQueuedLiability -= req.amount;
        require(collateral.transfer(req.user, req.amount), "COLLATERAL_TRANSFER_FAILED");
        emit QueuedSettled(requestId, req.user, req.amount);
    }
}
