// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {StableMintDesk} from "./StableMintDesk.sol";
import {StableRedeemDesk} from "./StableRedeemDesk.sol";
import {DeskMathLib} from "./DeskMathLib.sol";

/// @title DeskLens
/// @notice Read-only telemetry aggregator for daily cap utilization, reserve liquidity, and queued redemption backlog.
contract DeskLens {
    struct DeskStatus {
        uint256 currentDay;
        uint256 secondsToReset;
        uint256 dailyInstantCap;
        uint256 instantUsedToday;
        uint256 remainingInstantCap;
        uint256 utilizationBps;
        uint256 liquidCollateral;
        uint256 stableTotalSupply;
        uint256 totalRequestCount;
    }

    struct QueueBacklog {
        uint256 unsettledCount;
        uint256 unsettledAmount;
        uint256 freeCollateralAfterQueue;
        bool queueFullyBacked;
    }

    StableMintDesk public immutable mintDesk;
    StableRedeemDesk public immutable redeemDesk;
    MockERC20 public immutable collateral;
    MockERC20 public immutable stable;

    constructor(address _mintDesk, address _redeemDesk) {
        require(_mintDesk != address(0) && _redeemDesk != address(0), "ZERO_ADDR");
        mintDesk = StableMintDesk(_mintDesk);
        redeemDesk = StableRedeemDesk(_redeemDesk);
        collateral = mintDesk.collateral();
        stable = mintDesk.stable();
    }

    function getDeskStatus() external view returns (DeskStatus memory status) {
        uint256 day = redeemDesk.currentDay();
        uint256 cap = redeemDesk.dailyInstantCap();
        uint256 used = redeemDesk.instantRedeemedByDay(day);
        status = DeskStatus({
            currentDay: day,
            secondsToReset: DeskMathLib.secondsUntilNextDay(block.timestamp),
            dailyInstantCap: cap,
            instantUsedToday: used,
            remainingInstantCap: redeemDesk.remainingDailyInstantCap(),
            utilizationBps: DeskMathLib.utilizationBps(used, cap),
            liquidCollateral: collateral.balanceOf(address(redeemDesk)),
            stableTotalSupply: stable.totalSupply(),
            totalRequestCount: redeemDesk.nextRequestId()
        });
    }

    function getQueueBacklog() external view returns (QueueBacklog memory backlog) {
        uint256 maxId = redeemDesk.nextRequestId();
        uint256 pendingCount = 0;
        uint256 pendingAmount = 0;
        for (uint256 id = 1; id <= maxId; id++) {
            (address user, uint256 amt, bool settled) = redeemDesk.queuedRequests(id);
            if (user != address(0) && !settled) {
                pendingCount++;
                pendingAmount += amt;
            }
        }
        uint256 liq = collateral.balanceOf(address(redeemDesk));
        backlog = QueueBacklog({
            unsettledCount: pendingCount,
            unsettledAmount: pendingAmount,
            freeCollateralAfterQueue: DeskMathLib.unencumberedLiquidity(liq, pendingAmount),
            queueFullyBacked: liq >= pendingAmount
        });
    }

    function getUserBalances(address user) external view returns (uint256 collateralBal, uint256 stableBal) {
        collateralBal = collateral.balanceOf(user);
        stableBal = stable.balanceOf(user);
    }
}
