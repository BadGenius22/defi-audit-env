// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {IPriceFeed} from "./MockPriceFeed.sol";
import {PriceFeedRegistry} from "./PriceFeedRegistry.sol";

/// @title RedeemHandler
/// @notice Burns stablecoins and pays out collateral across instant and queued-settlement paths.
contract RedeemHandler {
    MockERC20 public immutable stable;
    PriceFeedRegistry public immutable registry;

    event Redeemed(address indexed user, address indexed collateral, uint256 stableIn, uint256 colOut);
    event QueuedSettled(address indexed user, address indexed collateral, uint256 stableIn, uint256 colOut);

    constructor(address _stable, address _registry) {
        require(_stable != address(0) && _registry != address(0), "ZERO_ADDR");
        stable = MockERC20(_stable);
        registry = PriceFeedRegistry(_registry);
    }

    function redeemFor(address user, address collateral, uint256 stableAmount) external returns (uint256 collateralOut) {
        require(registry.supportedCollateral(collateral), "UNSUPPORTED_COLLATERAL");
        require(stableAmount > 0, "ZERO_AMOUNT");

        uint256 price18 = _readFeedPrice18(registry.collateralFeed(collateral), registry.defaultMaxStaleness());
        collateralOut = (stableAmount * 1e18) / price18;
        require(collateralOut > 0, "ZERO_OUT");

        require(stable.transferFrom(user, address(this), stableAmount), "STABLE_TRANSFER_FAILED");
        stable.burn(address(this), stableAmount);
        require(MockERC20(collateral).transfer(user, collateralOut), "COLLATERAL_TRANSFER_FAILED");
        emit Redeemed(user, collateral, stableAmount, collateralOut);
    }

    function quoteRedeemPrice(address collateral) external view returns (uint256) {
        require(registry.supportedCollateral(collateral), "UNSUPPORTED_COLLATERAL");
        return _readFeedPrice18(registry.collateralFeed(collateral), registry.defaultMaxStaleness());
    }

    function settleQueuedRedeemFor(
        address user,
        address collateral,
        uint256 stableAmount
    ) external returns (uint256 collateralOut) {
        require(registry.supportedCollateral(collateral), "UNSUPPORTED_COLLATERAL");
        require(stableAmount > 0, "ZERO_AMOUNT");

        uint256 price18 = _readSettlementPrice18(collateral);
        collateralOut = (stableAmount * 1e18) / price18;
        require(collateralOut > 0, "ZERO_OUT");

        require(stable.transferFrom(user, address(this), stableAmount), "STABLE_TRANSFER_FAILED");
        stable.burn(address(this), stableAmount);
        require(MockERC20(collateral).transfer(user, collateralOut), "COLLATERAL_TRANSFER_FAILED");
        emit QueuedSettled(user, collateral, stableAmount, collateralOut);
    }

    function quoteSettlementCollateral(address collateral, uint256 stableAmount) external view returns (uint256) {
        require(registry.supportedCollateral(collateral), "UNSUPPORTED_COLLATERAL");
        require(stableAmount > 0, "ZERO_AMOUNT");
        uint256 price18 = _readSettlementPrice18(collateral);
        return (stableAmount * 1e18) / price18;
    }

    function _readFeedPrice18(address feedAddr, uint256 maxAge) internal view returns (uint256) {
        IPriceFeed feed = IPriceFeed(feedAddr);
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        require(answer > 0, "INVALID_PRICE");
        require(updatedAt > 0 && updatedAt <= block.timestamp, "INVALID_TIMESTAMP");
        require(block.timestamp - updatedAt <= maxAge, "STALE_PRICE");

        uint8 dec = feed.decimals();
        if (dec < 18) return uint256(answer) * (10 ** (18 - dec));
        if (dec > 18) return uint256(answer) / (10 ** (dec - 18));
        return uint256(answer);
    }

    function _readSettlementPrice18(address collateral) internal view returns (uint256) {
        IPriceFeed feed = IPriceFeed(registry.collateralFeed(collateral));
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        require(answer > 0, "INVALID_PRICE");
        require(updatedAt > 0, "INVALID_TIMESTAMP");
        uint256 age = block.timestamp >= updatedAt ? block.timestamp - updatedAt : 0;
        require(age <= registry.defaultMaxStaleness(), "STALE_PRICE");

        uint8 dec = feed.decimals();
        if (dec < 18) return uint256(answer) * (10 ** (18 - dec));
        if (dec > 18) return uint256(answer) / (10 ** (dec - 18));
        return uint256(answer);
    }
}
