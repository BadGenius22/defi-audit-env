// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {IPriceFeed} from "./MockPriceFeed.sol";
import {PriceFeedRegistry} from "./PriceFeedRegistry.sol";

contract MintHandler {
    MockERC20 public immutable stable;
    PriceFeedRegistry public immutable registry;
    address public immutable reserve;

    event Minted(address indexed user, address indexed collateral, uint256 colIn, uint256 stableOut);

    constructor(address _stable, address _registry, address _reserve) {
        require(_stable != address(0) && _registry != address(0) && _reserve != address(0), "ZERO_ADDR");
        stable = MockERC20(_stable);
        registry = PriceFeedRegistry(_registry);
        reserve = _reserve;
    }

    function mintFor(address user, address collateral, uint256 collateralAmount) external returns (uint256 stableOut) {
        require(registry.supportedCollateral(collateral), "UNSUPPORTED_COLLATERAL");
        require(registry.mintEnabled(collateral), "MINT_DISABLED");
        require(collateralAmount > 0, "ZERO_AMOUNT");

        uint256 price18 = _readPrice18(registry.collateralFeed(collateral), registry.maxStalenessFor(collateral));
        uint8 colDec = MockERC20(collateral).decimals();
        stableOut = (collateralAmount * price18) / (10 ** colDec);
        require(stableOut > 0, "ZERO_OUT");

        require(MockERC20(collateral).transferFrom(user, reserve, collateralAmount), "TRANSFER_IN_FAILED");
        stable.mint(user, stableOut);
        emit Minted(user, collateral, collateralAmount, stableOut);
    }

    function quoteMintPrice(address collateral) external view returns (uint256) {
        require(registry.supportedCollateral(collateral), "UNSUPPORTED_COLLATERAL");
        return _readPrice18(registry.collateralFeed(collateral), registry.maxStalenessFor(collateral));
    }

    function _readPrice18(address feedAddr, uint256 maxAge) internal view returns (uint256) {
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
}
