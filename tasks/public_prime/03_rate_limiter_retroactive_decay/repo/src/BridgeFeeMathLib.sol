// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title BridgeFeeMathLib
/// @notice Pure basis-point fee and rate-utilization helpers for cross-chain bridge quoting and telemetry.
library BridgeFeeMathLib {
    uint256 internal constant BPS = 10_000;

    function computeFeeUp(uint256 grossAmount, uint256 feeBps) internal pure returns (uint256) {
        if (grossAmount == 0 || feeBps == 0) return 0;
        return (grossAmount * feeBps + BPS - 1) / BPS;
    }

    function computeNetAfterFee(uint256 grossAmount, uint256 feeBps)
        internal
        pure
        returns (uint256 netAmount, uint256 fee)
    {
        fee = computeFeeUp(grossAmount, feeBps);
        netAmount = grossAmount > fee ? grossAmount - fee : 0;
    }

    function computeUtilizationBps(uint256 inFlight, uint256 limit) internal pure returns (uint256) {
        if (limit == 0) return 0;
        if (inFlight >= limit) return BPS;
        return (inFlight * BPS) / limit;
    }

    function secondsToFullRecovery(uint256 inFlight, uint256 limit, uint256 window) internal pure returns (uint256) {
        if (inFlight == 0 || limit == 0 || window == 0) return 0;
        if (inFlight >= limit) return window;
        return (inFlight * window + limit - 1) / limit;
    }
}
