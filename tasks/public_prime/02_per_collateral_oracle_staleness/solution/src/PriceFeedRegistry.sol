// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

contract PriceFeedRegistry {
    address public immutable admin;
    uint256 public defaultMaxStaleness;

    mapping(address => bool) public supportedCollateral;
    mapping(address => bool) public mintEnabled;
    mapping(address => address) public collateralFeed;
    mapping(address => uint256) public feedMaxStaleness;
    mapping(address => uint256) public collateralMaxStaleness;

    event CollateralRegistered(address indexed collateral, address indexed feed);
    event CollateralDeprecated(address indexed collateral);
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
        mintEnabled[collateral] = true;
        collateralFeed[collateral] = feed;
        emit CollateralRegistered(collateral, feed);
    }

    function deprecateCollateral(address collateral) external onlyAdmin {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        mintEnabled[collateral] = false;
        emit CollateralDeprecated(collateral);
    }

    function setDefaultMaxStaleness(uint256 newMaxStaleness) external onlyAdmin {
        require(newMaxStaleness > 0, "ZERO_STALENESS");
        defaultMaxStaleness = newMaxStaleness;
        emit DefaultMaxStalenessUpdated(newMaxStaleness);
    }

    function setCollateralMaxStaleness(address collateral, uint256 newMaxStaleness) external onlyAdmin {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        collateralMaxStaleness[collateral] = newMaxStaleness;
        emit CollateralMaxStalenessUpdated(collateral, newMaxStaleness);
    }

    function maxStalenessFor(address collateral) external view returns (uint256) {
        require(supportedCollateral[collateral], "UNSUPPORTED_COLLATERAL");
        uint256 custom = collateralMaxStaleness[collateral];
        return custom == 0 ? defaultMaxStaleness : custom;
    }
}
