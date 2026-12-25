// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title QuotaMath
/// @notice Linear decay math helper for rolling bridge rate limits.
library QuotaMath {
    function calculateDecay(uint256 limit, uint256 elapsed, uint256 window) internal pure returns (uint256) {
        if (limit == 0 || elapsed == 0 || window == 0) return 0;
        if (elapsed >= window) return limit;
        return (limit * elapsed) / window;
    }
}
