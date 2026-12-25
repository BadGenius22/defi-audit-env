// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {StableMintDesk} from "./StableMintDesk.sol";
import {StableRedeemDesk} from "./StableRedeemDesk.sol";

/// @title DeskRouter
/// @notice Peripheral helper routing mints, redemptions, and queue backlog queries against the desk contracts.
contract DeskRouter {
    StableMintDesk public immutable mintDesk;
    StableRedeemDesk public immutable redeemDesk;
    MockERC20 public immutable collateral;
    MockERC20 public immutable stable;

    event MintRouted(address indexed payer, address indexed recipient, uint256 amount);
    event RedeemRouted(address indexed user, uint256 amount, bool paidInstantly, uint256 requestId);

    constructor(address _mintDesk, address _redeemDesk) {
        require(_mintDesk != address(0) && _redeemDesk != address(0), "ZERO_ADDR");
        mintDesk = StableMintDesk(_mintDesk);
        redeemDesk = StableRedeemDesk(_redeemDesk);
        collateral = mintDesk.collateral();
        stable = mintDesk.stable();
    }

    function routeMintFor(address recipient, uint256 amount) external {
        require(recipient != address(0) && amount > 0, "INVALID_PARAMS");
        require(collateral.transferFrom(msg.sender, address(this), amount), "PULL_COL_FAILED");
        require(collateral.approve(address(mintDesk), amount), "APPROVE_COL_FAILED");
        mintDesk.mintFor(recipient, amount);
        emit MintRouted(msg.sender, recipient, amount);
    }

    function routeRedeem(uint256 amount) external returns (bool paidInstantly, uint256 requestId) {
        require(amount > 0, "ZERO_AMOUNT");
        require(stable.transferFrom(msg.sender, address(this), amount), "PULL_STABLE_FAILED");
        require(stable.approve(address(redeemDesk), amount), "APPROVE_STABLE_FAILED");

        (paidInstantly, requestId) = redeemDesk.directRedeem(amount);
        if (paidInstantly) {
            require(collateral.transfer(msg.sender, amount), "FORWARD_COL_FAILED");
        }
        emit RedeemRouted(msg.sender, amount, paidInstantly, requestId);
    }

    function previewRemainingInstantCap() external view returns (uint256) {
        return redeemDesk.remainingDailyInstantCap();
    }

    function countUnsettledRequests(uint256 startId, uint256 endId)
        external
        view
        returns (uint256 pendingCount, uint256 pendingAmount)
    {
        uint256 maxId = redeemDesk.nextRequestId();
        uint256 upper = endId > maxId ? maxId : endId;
        for (uint256 id = startId; id <= upper; id++) {
            (address user, uint256 amt, bool settled) = redeemDesk.queuedRequests(id);
            if (user != address(0) && !settled) {
                pendingCount++;
                pendingAmount += amt;
            }
        }
    }

    function isRequestPending(uint256 requestId) external view returns (bool) {
        (address user, uint256 amt, bool settled) = redeemDesk.queuedRequests(requestId);
        return user != address(0) && amt > 0 && !settled;
    }
}
