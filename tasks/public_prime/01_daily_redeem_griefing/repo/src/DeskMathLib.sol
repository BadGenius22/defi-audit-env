// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title DeskMathLib
/// @notice Pure accounting helpers for daily cap utilization, reserve coverage ratios, and calendar day indices.
library DeskMathLib {
    uint256 internal constant BPS = 10_000;
    uint256 internal constant SECONDS_PER_DAY = 1 days;

    function dayIndex(uint256 timestamp) internal pure returns (uint256) {
        return timestamp / SECONDS_PER_DAY;
    }

    function secondsUntilNextDay(uint256 timestamp) internal pure returns (uint256) {
        uint256 rem = timestamp % SECONDS_PER_DAY;
        return rem == 0 ? SECONDS_PER_DAY : SECONDS_PER_DAY - rem;
    }

    function remainingCap(uint256 dailyCap, uint256 usedToday) internal pure returns (uint256) {
        if (usedToday >= dailyCap) return 0;
        return dailyCap - usedToday;
    }

    function utilizationBps(uint256 usedToday, uint256 dailyCap) internal pure returns (uint256) {
        if (dailyCap == 0) return BPS;
        if (usedToday >= dailyCap) return BPS;
        return (usedToday * BPS) / dailyCap;
    }

    function unencumberedLiquidity(uint256 liquidCollateral, uint256 queuedLiability) internal pure returns (uint256) {
        if (liquidCollateral <= queuedLiability) return 0;
        return liquidCollateral - queuedLiability;
    }

    function reserveCoverageBps(uint256 liquidCollateral, uint256 totalBackingNeeded) internal pure returns (uint256) {
        if (totalBackingNeeded == 0) return BPS;
        return (liquidCollateral * BPS) / totalBackingNeeded;
    }

    function minUint(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }

    function maxInstantPayoutNow(
        uint256 dailyCap,
        uint256 usedToday,
        uint256 liquidCollateral,
        uint256 queuedLiability
    ) internal pure returns (uint256) {
        uint256 capRem = remainingCap(dailyCap, usedToday);
        uint256 freeLiq = unencumberedLiquidity(liquidCollateral, queuedLiability);
        return minUint(capRem, freeLiq);
    }
}
