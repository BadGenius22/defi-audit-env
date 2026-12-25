// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title CrossChainQuotaGuard
/// @notice Stateless linear-decay rolling transfer quota guard keyed by (caller, routeId, isOutbound).
/// Conventions:
/// - `limit == 0`: unlimited route (no cap enforced).
/// - `window == 0` (with `limit > 0`): per-transaction cap only (no rolling state accumulated).
contract CrossChainQuotaGuard {
    struct QuotaBucket {
        uint256 limit;
        uint256 window;
        uint256 amountInFlight;
        uint256 lastUpdated;
    }

    address public immutable admin;
    mapping(address => bool) public registeredCaller;
    mapping(bytes32 => QuotaBucket) private _buckets;

    event CallerUpdated(address indexed caller, bool registered);
    event QuotaConfigured(
        address indexed caller,
        uint32 indexed routeId,
        bool isOutbound,
        uint256 limit,
        uint256 window
    );
    event QuotaConsumed(address indexed caller, uint32 indexed routeId, bool isOutbound, uint256 amount);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    modifier onlyRegistered() {
        require(registeredCaller[msg.sender], "UNREGISTERED_CALLER");
        _;
    }

    constructor() {
        admin = msg.sender;
    }

    function setCaller(address caller, bool allowed) external onlyAdmin {
        require(caller != address(0), "ZERO_ADDR");
        registeredCaller[caller] = allowed;
        emit CallerUpdated(caller, allowed);
    }

    function bucketKey(address caller, uint32 routeId, bool isOutbound) public pure returns (bytes32) {
        return keccak256(abi.encode(caller, routeId, isOutbound));
    }

    function setQuota(
        address caller,
        uint32 routeId,
        bool isOutbound,
        uint256 newLimit,
        uint256 newWindow
    ) external onlyAdmin {
        bytes32 key = bucketKey(caller, routeId, isOutbound);
        _settleAndUpdate(_buckets[key], newLimit, newWindow);
        emit QuotaConfigured(caller, routeId, isOutbound, newLimit, newWindow);
    }

    function consume(uint32 routeId, bool isOutbound, uint256 amount) external onlyRegistered {
        bytes32 key = bucketKey(msg.sender, routeId, isOutbound);
        QuotaBucket storage bucket = _buckets[key];

        if (bucket.limit == 0) {
            emit QuotaConsumed(msg.sender, routeId, isOutbound, amount);
            return;
        }
        if (bucket.window == 0) {
            require(amount <= bucket.limit, "QUOTA_EXCEEDED");
            emit QuotaConsumed(msg.sender, routeId, isOutbound, amount);
            return;
        }

        uint256 inFlight = _currentInFlight(bucket);
        require(inFlight + amount <= bucket.limit, "QUOTA_EXCEEDED");
        bucket.amountInFlight = inFlight + amount;
        bucket.lastUpdated = block.timestamp;
        emit QuotaConsumed(msg.sender, routeId, isOutbound, amount);
    }

    function currentInFlight(address caller, uint32 routeId, bool isOutbound) external view returns (uint256) {
        return _currentInFlight(_buckets[bucketKey(caller, routeId, isOutbound)]);
    }

    function availableCapacity(address caller, uint32 routeId, bool isOutbound) external view returns (uint256) {
        QuotaBucket memory bucket = _buckets[bucketKey(caller, routeId, isOutbound)];
        if (bucket.limit == 0) return type(uint256).max;
        if (bucket.window == 0) return bucket.limit;
        uint256 inFlight = _currentInFlight(bucket);
        return bucket.limit > inFlight ? bucket.limit - inFlight : 0;
    }

    function getBucket(address caller, uint32 routeId, bool isOutbound) external view returns (QuotaBucket memory) {
        return _buckets[bucketKey(caller, routeId, isOutbound)];
    }

    function _settleAndUpdate(QuotaBucket storage bucket, uint256 newLimit, uint256 newWindow) private {
        bucket.amountInFlight = _currentInFlight(bucket);
        bucket.lastUpdated = block.timestamp;
        bucket.limit = newLimit;
        bucket.window = newWindow;
    }

    function _currentInFlight(QuotaBucket memory bucket) internal view returns (uint256) {
        if (bucket.limit == 0 || bucket.window == 0 || bucket.amountInFlight == 0) {
            return 0;
        }
        if (block.timestamp <= bucket.lastUpdated) {
            return bucket.amountInFlight;
        }
        uint256 elapsed = block.timestamp - bucket.lastUpdated;
        if (elapsed >= bucket.window) {
            return 0;
        }
        uint256 decay = (bucket.limit * elapsed) / bucket.window;
        return bucket.amountInFlight > decay ? bucket.amountInFlight - decay : 0;
    }
}
