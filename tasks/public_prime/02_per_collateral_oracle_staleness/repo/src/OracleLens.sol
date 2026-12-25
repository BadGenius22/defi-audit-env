// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {IPriceFeed} from "./MockPriceFeed.sol";
import {PriceFeedRegistry} from "./PriceFeedRegistry.sol";
import {MintHandler} from "./MintHandler.sol";
import {RedeemHandler} from "./RedeemHandler.sol";
import {ProtocolFacade} from "./ProtocolFacade.sol";
import {OracleDecimalMathLib} from "./OracleDecimalMathLib.sol";

/// @title OracleLens
/// @notice Read-only telemetry aggregator inspecting collateral feed freshness, staleness policy, and reserve balances.
contract OracleLens {
    struct CollateralOracleStatus {
        address collateral;
        bool supported;
        uint8 collateralDecimals;
        address feed;
        uint8 feedDecimals;
        uint256 effectiveMaxStaleness;
        uint256 reserveBalance;
        bool mintQuoteOk;
        bool redeemQuoteOk;
        bool settlementQuoteOk;
        uint256 quotedPrice18;
        uint256 reserveValueUsd18;
    }

    PriceFeedRegistry public immutable registry;
    MintHandler public immutable mintHandler;
    RedeemHandler public immutable redeemHandler;
    ProtocolFacade public immutable facade;

    constructor(address _facade) {
        require(_facade != address(0), "ZERO_FACADE");
        facade = ProtocolFacade(_facade);
        mintHandler = facade.mintHandler();
        redeemHandler = facade.redeemHandler();
        registry = mintHandler.registry();
    }

    function getCollateralStatus(address collateral) public view returns (CollateralOracleStatus memory info) {
        bool supported = registry.supportedCollateral(collateral);
        address feedAddr = registry.collateralFeed(collateral);
        uint8 colDec = supported ? MockERC20(collateral).decimals() : 0;
        uint8 fDec = feedAddr == address(0) ? 0 : IPriceFeed(feedAddr).decimals();
        uint256 maxAge = supported ? registry.maxStalenessFor(collateral) : 0;
        uint256 resBal = supported ? MockERC20(collateral).balanceOf(address(redeemHandler)) : 0;

        (bool mOk, bool rOk, bool sOk, uint256 p18) = _probeQuotes(collateral);
        uint256 resUsd = (mOk && supported)
            ? OracleDecimalMathLib.collateralToStable18(resBal, p18, colDec)
            : 0;

        info = CollateralOracleStatus({
            collateral: collateral,
            supported: supported,
            collateralDecimals: colDec,
            feed: feedAddr,
            feedDecimals: fDec,
            effectiveMaxStaleness: maxAge,
            reserveBalance: resBal,
            mintQuoteOk: mOk,
            redeemQuoteOk: rOk,
            settlementQuoteOk: sOk,
            quotedPrice18: p18,
            reserveValueUsd18: resUsd
        });
    }

    function getBatchCollateralStatuses(address[] calldata collaterals)
        external
        view
        returns (CollateralOracleStatus[] memory rows)
    {
        rows = new CollateralOracleStatus[](collaterals.length);
        for (uint256 i = 0; i < collaterals.length; i++) {
            rows[i] = getCollateralStatus(collaterals[i]);
        }
    }

    function _probeQuotes(address collateral)
        internal
        view
        returns (bool mintOk, bool redeemOk, bool settleOk, uint256 price18)
    {
        try mintHandler.quoteMintPrice(collateral) returns (uint256 mp) {
            mintOk = true;
            price18 = mp;
        } catch {}

        try redeemHandler.quoteRedeemPrice(collateral) returns (uint256 rp) {
            redeemOk = true;
            if (price18 == 0) price18 = rp;
        } catch {}

        try redeemHandler.quoteSettlementCollateral(collateral, 1e18) returns (uint256) {
            settleOk = true;
        } catch {}
    }
}
