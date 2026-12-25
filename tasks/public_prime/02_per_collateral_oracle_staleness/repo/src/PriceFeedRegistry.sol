// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title PriceFeedRegistry
/// @notice Central registry mapping supported collaterals to Chainlink-compatible feeds and staleness bounds.
contract PriceFeedRegistry {
    address public immutable admin;
    uint256 public defaultMaxStaleness;

    mapping(address => bool) public supportedCollateral;
    mapping(address => address) public collateralFeed;
    mapping(address => uint256) public feedMaxStaleness;

    event CollateralRegistered(address indexed collateral, address indexed feed);
    event DefaultMaxStalenessUpdated(uint256 newMaxStaleness);
    event CollateralMaxStalenessUpdated(address indexed collateral, uint256 newMaxStaleness);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor(uint256 _defaultMaxStaleness) {
        require(_defaultMaxStaleness > 0, "ZERO_STALENESS");
        admin = msg.sender;
        defaultMaxStaleness = _defaultMaxStaleness;
    }

    function registerCollateral(address collateral, address feed) external onlyAdmin {
        require(collateral != address(0) && feed != address(0), "ZERO_ADDR");
        supportedCollateral[collateral] = true;
        collateralFeed[collateral] = feed;
        emit CollateralRegistered(collateral, feed);
    }

    function deprecateCollateral(address collateral) external onlyAdmin {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        supportedCollateral[collateral] = false;
    }

    function setDefaultMaxStaleness(uint256 newMaxStaleness) external onlyAdmin {
        require(newMaxStaleness > 0, "ZERO_STALENESS");
        defaultMaxStaleness = newMaxStaleness;
        emit DefaultMaxStalenessUpdated(newMaxStaleness);
    }

    function setCollateralMaxStaleness(address collateral, uint256 newMaxStaleness) external onlyAdmin {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        address feed = collateralFeed[collateral];
        feedMaxStaleness[feed] = newMaxStaleness;
        emit CollateralMaxStalenessUpdated(collateral, newMaxStaleness);
    }

    function maxStalenessFor(address collateral) external view returns (uint256) {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        uint256 custom = feedMaxStaleness[collateralFeed[collateral]];
        return custom == 0 ? defaultMaxStaleness : custom;
    }
}
