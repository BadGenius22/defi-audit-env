// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {QuotaRegistry} from "../src/QuotaRegistry.sol";
import {BridgeGateway} from "../src/BridgeGateway.sol";
import {BridgeTokenPool} from "../src/BridgeTokenPool.sol";

interface VmLikeP03 {
    function prank(address) external;
    function warp(uint256) external;
}

contract BridgeQuotaHandler {
    MockERC20 public immutable token;
    QuotaRegistry public immutable registry;
    BridgeGateway public immutable gateway;
    BridgeTokenPool public immutable pool;
    address public immutable admin;
    address public immutable user;
    address public immutable treasury;

    uint32 public constant ROUTE = 42161;
    uint256 public msgNonce;

    bool public reconfigDistortionDetected;
    bool public poolDirectionalMismatchDetected;

    constructor(
        MockERC20 _token,
        QuotaRegistry _registry,
        BridgeGateway _gateway,
        BridgeTokenPool _pool,
        address _user,
        address _treasury
    ) {
        token = _token;
        registry = _registry;
        gateway = _gateway;
        pool = _pool;
        admin = msg.sender;
        user = _user;
        treasury = _treasury;
    }

    function _vm() internal pure returns (VmLikeP03) {
        return VmLikeP03(address(uint160(uint256(keccak256("hevm cheat code")))));
    }

    function actGatewayOutbound(uint96 amtRaw) external {
        uint256 amt = (uint256(amtRaw) % 60e18) + 1e18;
        _vm().prank(user);
        try gateway.sendOutbound(ROUTE, amt) {} catch {}
    }

    function actGatewayInbound(uint96 amtRaw) external {
        uint256 amt = (uint256(amtRaw) % 60e18) + 1e18;
        _vm().prank(admin);
        try gateway.settleInbound(ROUTE, user, amt) {} catch {}
    }

    function actReconfigGatewayOutbound(uint64 newLimitRaw, uint32 newWindowRaw) external {
        uint256 newLimit = ((uint256(newLimitRaw) % 300) + 20) * 1e18;
        uint256 newWindow = (uint256(newWindowRaw) % 1_800) + 100;

        uint256 beforeInFlight = registry.currentInFlight(address(gateway), ROUTE, true);
        _vm().prank(admin);
        registry.setQuota(address(gateway), ROUTE, true, newLimit, newWindow);
        uint256 afterInFlight = registry.currentInFlight(address(gateway), ROUTE, true);

        if (afterInFlight != beforeInFlight) {
            reconfigDistortionDetected = true;
        }
    }

    function actPoolLock(uint96 amtRaw) external {
        uint256 amt = (uint256(amtRaw) % 80e18) + 2e18;
        if (token.balanceOf(user) < amt) return;
        _vm().prank(user);
        try pool.lockForBridge(ROUTE, amt) {} catch {}
    }

    function actPoolRelease(uint96 amtRaw) external {
        uint256 locked = pool.totalLocked();
        if (locked == 0) return;
        uint256 amt = (uint256(amtRaw) % locked) + 1;
        uint256 outBefore = registry.currentInFlight(address(pool), ROUTE, true);
        uint256 inBefore = registry.currentInFlight(address(pool), ROUTE, false);

        bytes32 msgId = keccak256(abi.encode("inv-msg", ++msgNonce));
        _vm().prank(admin);
        try pool.releaseFromBridge(msgId, ROUTE, user, amt) {
            uint256 outAfter = registry.currentInFlight(address(pool), ROUTE, true);
            uint256 inAfter = registry.currentInFlight(address(pool), ROUTE, false);
            if (outAfter != outBefore || inAfter != inBefore + amt) {
                poolDirectionalMismatchDetected = true;
            }
        } catch {}
    }

    function actPoolSweepFees() external {
        if (pool.accruedFees() == 0) return;
        _vm().prank(admin);
        try pool.sweepFees(treasury) {} catch {}
    }

    function actWarp(uint32 dtRaw) external {
        uint256 dt = (uint256(dtRaw) % 600) + 15;
        _vm().warp(block.timestamp + dt);
    }
}

contract BridgeQuotaInvariantTest is TestBase {
    MockERC20 internal token;
    QuotaRegistry internal registry;
    BridgeGateway internal gateway;
    BridgeTokenPool internal pool;
    BridgeQuotaHandler internal handler;

    address internal user = address(0x4101);
    address internal treasury = address(0x4199);
    uint32 internal constant ROUTE = 42161;

    function setUp() public {
        vm.warp(1_000);
        token = new MockERC20("Bridge Token", "BRG", 18);
        registry = new QuotaRegistry();
        gateway = new BridgeGateway(address(registry));
        pool = new BridgeTokenPool(address(token), address(registry), 100);

        registry.setCaller(address(gateway), true);
        registry.setCaller(address(pool), true);

        registry.setQuota(address(gateway), ROUTE, true, 100e18, 1_000);
        registry.setQuota(address(gateway), ROUTE, false, 100e18, 1_000);
        registry.setQuota(address(pool), ROUTE, true, 250e18, 1_000);
        registry.setQuota(address(pool), ROUTE, false, 250e18, 1_000);

        token.mint(user, 50_000e18);
        vm.prank(user);
        token.approve(address(pool), type(uint256).max);

        handler = new BridgeQuotaHandler(token, registry, gateway, pool, user, treasury);
        targetContract(address(handler));
    }

    /// @notice Verifies reconfiguration in-flight continuity, directional bucket isolation, and BridgeTokenPool custody solvency.
    function invariant_quotaReconfigAndPoolSolvency() public view {
        uint256 poolBal = token.balanceOf(address(pool));
        assertEq(
            poolBal,
            pool.totalLocked() + pool.accruedFees(),
            "BridgeTokenPool balance diverged from totalLocked + accruedFees"
        );
        assertFalse(handler.reconfigDistortionDetected(), "setQuota distorted live in-flight amount");
        assertFalse(handler.poolDirectionalMismatchDetected(), "pool inbound release mutated outbound bucket");
    }
}
