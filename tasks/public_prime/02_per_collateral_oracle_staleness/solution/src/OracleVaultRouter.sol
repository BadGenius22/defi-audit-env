// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {IPriceFeed} from "./MockPriceFeed.sol";

/// @title OracleVaultRouter
/// @notice Multi-collateral stablecoin mint/redeem router with per-collateral oracle price staleness validation.
contract OracleVaultRouter {
    MockERC20 public immutable stable;
    address public immutable admin;

    uint256 public defaultMaxStaleness;
    mapping(address => address) public collateralFeed;
    mapping(address => bool) public supportedCollateral;
    mapping(address => uint256) public collateralMaxStaleness;

    event CollateralRegistered(address indexed collateral, address indexed feed);
    event DefaultMaxStalenessUpdated(uint256 newMaxStaleness);
    event CollateralMaxStalenessUpdated(address indexed collateral, uint256 newMaxStaleness);
    event Minted(address indexed user, address indexed collateral, uint256 colIn, uint256 stableOut);
    event Redeemed(address indexed user, address indexed collateral, uint256 stableIn, uint256 colOut);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor(address _stable, uint256 _defaultMaxStaleness) {
        require(_stable != address(0), "ZERO_STABLE");
        require(_defaultMaxStaleness > 0, "ZERO_STALENESS");
        stable = MockERC20(_stable);
        admin = msg.sender;
        defaultMaxStaleness = _defaultMaxStaleness;
    }

    function registerCollateral(address collateral, address feed) external onlyAdmin {
        require(collateral != address(0) && feed != address(0), "ZERO_ADDR");
        supportedCollateral[collateral] = true;
        collateralFeed[collateral] = feed;
        emit CollateralRegistered(collateral, feed);
    }

    function setDefaultMaxStaleness(uint256 newMaxStaleness) external onlyAdmin {
        require(newMaxStaleness > 0, "ZERO_STALENESS");
        defaultMaxStaleness = newMaxStaleness;
        emit DefaultMaxStalenessUpdated(newMaxStaleness);
    }

    /// @notice Configure a collateral-specific staleness limit (0 resets to defaultMaxStaleness).
    function setCollateralMaxStaleness(address collateral, uint256 newMaxStaleness) external onlyAdmin {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        collateralMaxStaleness[collateral] = newMaxStaleness;
        emit CollateralMaxStalenessUpdated(collateral, newMaxStaleness);
    }

    /// @notice Returns the effective max staleness for a collateral.
    function getEffectiveMaxStaleness(address collateral) public view returns (uint256) {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        uint256 custom = collateralMaxStaleness[collateral];
        return custom == 0 ? defaultMaxStaleness : custom;
    }

    /// @notice Returns the validated 1e18-scaled USD price for `collateral`.
    function quoteCollateralPrice(address collateral) public view returns (uint256) {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        return _readPrice18(collateralFeed[collateral], getEffectiveMaxStaleness(collateral));
    }

    /// @notice Mint stablecoins by depositing `collateralAmount` (18 decimals).
    function mint(address collateral, uint256 collateralAmount) external returns (uint256 stableOut) {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        require(collateralAmount > 0, "ZERO_AMOUNT");

        uint256 price18 = _readPrice18(collateralFeed[collateral], getEffectiveMaxStaleness(collateral));
        stableOut = (collateralAmount * price18) / 1e18;
        require(stableOut > 0, "ZERO_OUT");

        require(MockERC20(collateral).transferFrom(msg.sender, address(this), collateralAmount), "TRANSFER_IN_FAILED");
        stable.mint(msg.sender, stableOut);
        emit Minted(msg.sender, collateral, collateralAmount, stableOut);
    }

    /// @notice Redeem `stableAmount` for `collateral` at current validated oracle price.
    function redeem(address collateral, uint256 stableAmount) external returns (uint256 collateralOut) {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        require(stableAmount > 0, "ZERO_AMOUNT");

        uint256 price18 = _readPrice18(collateralFeed[collateral], getEffectiveMaxStaleness(collateral));
        collateralOut = (stableAmount * 1e18) / price18;
        require(collateralOut > 0, "ZERO_OUT");

        require(stable.transferFrom(msg.sender, address(this), stableAmount), "STABLE_TRANSFER_FAILED");
        stable.burn(address(this), stableAmount);
        require(MockERC20(collateral).transfer(msg.sender, collateralOut), "COLLATERAL_TRANSFER_FAILED");
        emit Redeemed(msg.sender, collateral, stableAmount, collateralOut);
    }

    function _readPrice18(address feedAddr, uint256 maxAge) internal view returns (uint256) {
        IPriceFeed feed = IPriceFeed(feedAddr);
        (, int256 answer,, uint256 updatedAt,) = feed.latestRoundData();
        require(answer > 0, "INVALID_PRICE");
        require(updatedAt > 0 && updatedAt <= block.timestamp, "INVALID_TIMESTAMP");
        require(block.timestamp - updatedAt <= maxAge, "STALE_PRICE");

        uint8 dec = feed.decimals();
        if (dec < 18) {
            return uint256(answer) * (10 ** (18 - dec));
        }
        if (dec > 18) {
            return uint256(answer) / (10 ** (dec - 18));
        }
        return uint256(answer);
    }
}
