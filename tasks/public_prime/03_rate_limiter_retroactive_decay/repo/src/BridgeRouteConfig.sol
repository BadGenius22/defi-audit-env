// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title BridgeRouteConfig
/// @notice Governance metadata store for cross-chain route limits, confirmations, and fee overrides.
contract BridgeRouteConfig {
    struct RouteMetadata {
        bool active;
        uint16 minConfirmations;
        uint16 customFeeBps;
        uint256 minTransferAmount;
        uint256 maxSingleTransferAmount;
    }

    uint16 public constant MAX_CUSTOM_FEE_BPS = 500;

    address public immutable admin;
    uint32[] private _routes;
    mapping(uint32 => RouteMetadata) private _metadata;

    event RouteConfigured(
        uint32 indexed routeId,
        bool active,
        uint16 minConfirmations,
        uint256 minTransferAmount,
        uint256 maxSingleTransferAmount
    );

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor() {
        admin = msg.sender;
    }

    function configureRoute(
        uint32 routeId,
        bool active,
        uint16 minConfirmations,
        uint16 customFeeBps,
        uint256 minTransferAmount,
        uint256 maxSingleTransferAmount
    ) external onlyAdmin {
        require(routeId > 0, "ZERO_ROUTE");
        require(customFeeBps <= MAX_CUSTOM_FEE_BPS, "FEE_TOO_HIGH");
        require(maxSingleTransferAmount == 0 || minTransferAmount <= maxSingleTransferAmount, "INVALID_BOUNDS");

        if (_metadata[routeId].minConfirmations == 0 && !_metadata[routeId].active) {
            _routes.push(routeId);
        }

        _metadata[routeId] = RouteMetadata({
            active: active,
            minConfirmations: minConfirmations,
            customFeeBps: customFeeBps,
            minTransferAmount: minTransferAmount,
            maxSingleTransferAmount: maxSingleTransferAmount
        });

        emit RouteConfigured(routeId, active, minConfirmations, minTransferAmount, maxSingleTransferAmount);
    }

    function getRouteMetadata(uint32 routeId) external view returns (RouteMetadata memory) {
        return _metadata[routeId];
    }

    function getConfiguredRoutes() external view returns (uint32[] memory) {
        return _routes;
    }

    function isAmountWithinRouteBounds(uint32 routeId, uint256 amount) external view returns (bool) {
        RouteMetadata memory m = _metadata[routeId];
        if (!m.active) return false;
        if (amount < m.minTransferAmount) return false;
        if (m.maxSingleTransferAmount > 0 && amount > m.maxSingleTransferAmount) return false;
        return true;
    }
}
