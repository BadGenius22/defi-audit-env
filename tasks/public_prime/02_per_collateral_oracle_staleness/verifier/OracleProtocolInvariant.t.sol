// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {MockPriceFeed} from "../src/MockPriceFeed.sol";
import {PriceFeedRegistry} from "../src/PriceFeedRegistry.sol";
import {MintHandler} from "../src/MintHandler.sol";
import {RedeemHandler} from "../src/RedeemHandler.sol";
import {ProtocolFacade} from "../src/ProtocolFacade.sol";

interface VmLikeP02 {
    function prank(address) external;
    function warp(uint256) external;
}

contract OracleProtocolHandler {
    MockERC20 public immutable stable;
    MockERC20 public immutable fastCol;
    MockERC20 public immutable slowCol;
    MockERC20 public immutable sharedCol;
    MockERC20 public immutable usdcCol;

    MockPriceFeed public immutable fastFeed;
    MockPriceFeed public immutable slowFeed;

    PriceFeedRegistry public immutable registry;
    ProtocolFacade public immutable facade;
    address public immutable admin;
    address public immutable actor;

    bool public stalenessViolationDetected;
    bool public futureTimestampAccepted;
    bool public decimalScaleErrorDetected;

    uint256 public slowColCustomStaleness;

    constructor(
        MockERC20 _stable,
        MockERC20 _fastCol,
        MockERC20 _slowCol,
        MockERC20 _sharedCol,
        MockERC20 _usdcCol,
        MockPriceFeed _fastFeed,
        MockPriceFeed _slowFeed,
        PriceFeedRegistry _registry,
        ProtocolFacade _facade,
        address _actor
    ) {
        stable = _stable;
        fastCol = _fastCol;
        slowCol = _slowCol;
        sharedCol = _sharedCol;
        usdcCol = _usdcCol;
        fastFeed = _fastFeed;
        slowFeed = _slowFeed;
        registry = _registry;
        facade = _facade;
        admin = msg.sender;
        actor = _actor;
    }

    function _vm() internal pure returns (VmLikeP02) {
        return VmLikeP02(address(uint160(uint256(keccak256("hevm cheat code")))));
    }

    function _feedUpdatedAt(address feed) internal view returns (uint256 ts) {
        (,,, ts,) = MockPriceFeed(feed).latestRoundData();
    }

    function _expectedMaxAge(address col) internal view returns (uint256) {
        if (col == address(slowCol) && slowColCustomStaleness > 0) {
            return slowColCustomStaleness;
        }
        return registry.defaultMaxStaleness();
    }

    function _colByIdx(uint8 idx) internal view returns (address col, address feed, uint8 dec) {
        uint8 c = idx % 4;
        if (c == 0) return (address(fastCol), address(fastFeed), 18);
        if (c == 1) return (address(slowCol), address(slowFeed), 18);
        if (c == 2) return (address(sharedCol), address(slowFeed), 18);
        return (address(usdcCol), address(fastFeed), 6);
    }

    function actConfigureSlowStaleness(uint32 customRaw) external {
        uint256 custom = (customRaw % 3 == 0) ? 0 : ((uint256(customRaw) % 24 hours) + 2 hours);
        _vm().prank(admin);
        registry.setCollateralMaxStaleness(address(slowCol), custom);
        slowColCustomStaleness = custom;
    }

    function actUpdateFeeds(uint32 fastLagRaw, uint32 slowLagRaw, bool injectFutureSlow) external {
        uint256 fastLag = uint256(fastLagRaw) % 3 hours;
        uint256 slowLag = uint256(slowLagRaw) % 30 hours;
        fastFeed.setRoundData(1e8, block.timestamp - fastLag);
        if (injectFutureSlow) {
            slowFeed.setRoundData(1e8, block.timestamp + 120);
        } else {
            slowFeed.setRoundData(1e8, block.timestamp - slowLag);
        }
    }

    function actMint(uint8 colIdx, uint64 unitsRaw) external {
        (address col, address feed, uint8 dec) = _colByIdx(colIdx);
        uint256 units = (uint256(unitsRaw) % 500) + 10;
        uint256 colAmt = units * (10 ** dec);
        if (MockERC20(col).balanceOf(actor) < colAmt) return;

        uint256 updatedAt = _feedUpdatedAt(feed);
        bool isFuture = updatedAt > block.timestamp;
        bool isStale = !isFuture && (block.timestamp - updatedAt > _expectedMaxAge(col));

        _vm().prank(actor);
        try facade.mint(col, colAmt) returns (uint256 stableOut) {
            if (isFuture) futureTimestampAccepted = true;
            if (isStale) stalenessViolationDetected = true;
            if (stableOut != units * 1e18) decimalScaleErrorDetected = true;
        } catch {
            if (!isFuture && !isStale) stalenessViolationDetected = true;
        }
    }

    function actRedeemOrSettle(uint8 colIdx, uint64 unitsRaw, bool doSettle) external {
        (address col, address feed, uint8 dec) = _colByIdx(colIdx);
        uint256 units = (uint256(unitsRaw) % 200) + 5;
        uint256 stableAmt = units * 1e18;
        if (stable.balanceOf(actor) < stableAmt) return;
        if (MockERC20(col).balanceOf(address(facade.redeemHandler())) < units * (10 ** dec)) return;

        uint256 updatedAt = _feedUpdatedAt(feed);
        bool isFuture = updatedAt > block.timestamp;
        bool isStale = !isFuture && (block.timestamp - updatedAt > _expectedMaxAge(col));

        _vm().prank(actor);
        if (doSettle) {
            try facade.settleQueuedRedeem(col, stableAmt) returns (uint256 colOut) {
                if (isFuture) futureTimestampAccepted = true;
                if (isStale) stalenessViolationDetected = true;
                if (colOut != units * (10 ** dec)) decimalScaleErrorDetected = true;
            } catch {
                if (!isFuture && !isStale) stalenessViolationDetected = true;
            }
        } else {
            try facade.redeem(col, stableAmt) returns (uint256 colOut) {
                if (isFuture) futureTimestampAccepted = true;
                if (isStale) stalenessViolationDetected = true;
                if (colOut != units * (10 ** dec)) decimalScaleErrorDetected = true;
            } catch {
                if (!isFuture && !isStale) stalenessViolationDetected = true;
            }
        }
    }

    function actWarp(uint32 dtRaw) external {
        uint256 dt = (uint256(dtRaw) % 6 hours) + 10 minutes;
        _vm().warp(block.timestamp + dt);
    }
}

contract OracleProtocolInvariantTest is TestBase {
    MockERC20 internal stable;
    MockERC20 internal fastCol;
    MockERC20 internal slowCol;
    MockERC20 internal sharedCol;
    MockERC20 internal usdcCol;

    MockPriceFeed internal fastFeed;
    MockPriceFeed internal slowFeed;

    PriceFeedRegistry internal registry;
    MintHandler internal mintHandler;
    RedeemHandler internal redeemHandler;
    ProtocolFacade internal facade;
    OracleProtocolHandler internal handler;

    address internal actor = address(0x3101);

    function setUp() public {
        vm.warp(100 days);
        stable = new MockERC20("Vault USD", "VUSD", 18);
        fastCol = new MockERC20("Fast Col", "FAST", 18);
        slowCol = new MockERC20("Slow Col", "SLOW", 18);
        sharedCol = new MockERC20("Shared Col", "SHRD", 18);
        usdcCol = new MockERC20("USD Coin", "USDC", 6);

        fastFeed = new MockPriceFeed(8, 1e8, block.timestamp);
        slowFeed = new MockPriceFeed(8, 1e8, block.timestamp);

        registry = new PriceFeedRegistry(1 hours);
        registry.registerCollateral(address(fastCol), address(fastFeed));
        registry.registerCollateral(address(slowCol), address(slowFeed));
        registry.registerCollateral(address(sharedCol), address(slowFeed));
        registry.registerCollateral(address(usdcCol), address(fastFeed));

        redeemHandler = new RedeemHandler(address(stable), address(registry));
        mintHandler = new MintHandler(address(stable), address(registry), address(redeemHandler));
        facade = new ProtocolFacade(address(mintHandler), address(redeemHandler));

        fastCol.mint(actor, 500_000e18);
        slowCol.mint(actor, 500_000e18);
        sharedCol.mint(actor, 500_000e18);
        usdcCol.mint(actor, 500_000e6);

        fastCol.mint(address(redeemHandler), 50_000e18);
        slowCol.mint(address(redeemHandler), 50_000e18);
        sharedCol.mint(address(redeemHandler), 50_000e18);
        usdcCol.mint(address(redeemHandler), 50_000e6);
        stable.mint(actor, 200_000e18);

        vm.startPrank(actor);
        fastCol.approve(address(mintHandler), type(uint256).max);
        slowCol.approve(address(mintHandler), type(uint256).max);
        sharedCol.approve(address(mintHandler), type(uint256).max);
        usdcCol.approve(address(mintHandler), type(uint256).max);
        stable.approve(address(redeemHandler), type(uint256).max);
        vm.stopPrank();

        handler = new OracleProtocolHandler(
            stable,
            fastCol,
            slowCol,
            sharedCol,
            usdcCol,
            fastFeed,
            slowFeed,
            registry,
            facade,
            actor
        );
        targetContract(address(handler));
    }

    /// @notice Verifies per-collateral staleness isolation, future-timestamp rejection, and exact multi-decimal reserve conservation.
    function invariant_stalenessIsolationAndDecimalSolvency() public view {
        assertEq(
            registry.maxStalenessFor(address(sharedCol)),
            registry.defaultMaxStaleness(),
            "shared feed collateral staleness leaked from slowCol"
        );
        assertEq(
            registry.maxStalenessFor(address(fastCol)),
            registry.defaultMaxStaleness(),
            "fastCol staleness drifted from default"
        );

        uint256 totalReserveUsd18 = fastCol.balanceOf(address(redeemHandler))
            + slowCol.balanceOf(address(redeemHandler))
            + sharedCol.balanceOf(address(redeemHandler))
            + (usdcCol.balanceOf(address(redeemHandler)) * 1e12);
        assertEq(totalReserveUsd18, stable.totalSupply(), "multi-decimal USD reserve conservation violated");

        assertFalse(handler.stalenessViolationDetected(), "per-collateral staleness enforcement violated");
        assertFalse(handler.futureTimestampAccepted(), "future oracle timestamp accepted");
        assertFalse(handler.decimalScaleErrorDetected(), "collateral decimal scaling mismatch");
    }
}
