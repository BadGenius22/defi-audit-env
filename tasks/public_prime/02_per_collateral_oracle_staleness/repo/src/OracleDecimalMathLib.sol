// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title OracleDecimalMathLib
/// @notice Pure fixed-point math helpers for feed normalization, collateral-to-stable scaling, and staleness checks.
library OracleDecimalMathLib {
    uint256 internal constant WAD = 1e18;

    function normalizeAnswer18(uint256 rawAnswer, uint8 feedDecimals) internal pure returns (uint256) {
        require(feedDecimals <= 36, "FEED_DECIMALS_TOO_HIGH");
        if (feedDecimals < 18) return rawAnswer * (10 ** (18 - feedDecimals));
        if (feedDecimals > 18) return rawAnswer / (10 ** (feedDecimals - 18));
        return rawAnswer;
    }

    function collateralToStable18(uint256 collateralAmount, uint256 price18, uint8 collateralDecimals)
        internal
        pure
        returns (uint256)
    {
        require(collateralDecimals <= 18, "COL_DECIMALS_TOO_HIGH");
        if (collateralAmount == 0 || price18 == 0) return 0;
        return (collateralAmount * price18) / (10 ** collateralDecimals);
    }

    function stable18ToCollateral(uint256 stableAmount, uint256 price18, uint8 collateralDecimals)
        internal
        pure
        returns (uint256)
    {
        require(price18 > 0, "ZERO_PRICE");
        require(collateralDecimals <= 18, "COL_DECIMALS_TOO_HIGH");
        if (stableAmount == 0) return 0;
        return (stableAmount * (10 ** collateralDecimals)) / price18;
    }

    function isValidTimestamp(uint256 updatedAt, uint256 currentTimestamp) internal pure returns (bool) {
        return updatedAt > 0 && updatedAt <= currentTimestamp;
    }

    function isWithinStaleness(uint256 updatedAt, uint256 currentTimestamp, uint256 maxAge)
        internal
        pure
        returns (bool)
    {
        if (!isValidTimestamp(updatedAt, currentTimestamp)) return false;
        return currentTimestamp - updatedAt <= maxAge;
    }

    function computeFeedAge(uint256 updatedAt, uint256 currentTimestamp) internal pure returns (uint256) {
        require(isValidTimestamp(updatedAt, currentTimestamp), "INVALID_TIMESTAMP");
        return currentTimestamp - updatedAt;
    }
}
