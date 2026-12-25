// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MintHandler} from "./MintHandler.sol";
import {RedeemHandler} from "./RedeemHandler.sol";

/// @title ProtocolFacade
/// @notice Unified user-facing entrypoint delegating mint, instant redeem, and queued settlement flows to handlers.
contract ProtocolFacade {
    MintHandler public immutable mintHandler;
    RedeemHandler public immutable redeemHandler;

    constructor(address _mintHandler, address _redeemHandler) {
        require(_mintHandler != address(0) && _redeemHandler != address(0), "ZERO_ADDR");
        mintHandler = MintHandler(_mintHandler);
        redeemHandler = RedeemHandler(_redeemHandler);
    }

    function mint(address collateral, uint256 collateralAmount) external returns (uint256) {
        return mintHandler.mintFor(msg.sender, collateral, collateralAmount);
    }

    function redeem(address collateral, uint256 stableAmount) external returns (uint256) {
        return redeemHandler.redeemFor(msg.sender, collateral, stableAmount);
    }

    function settleQueuedRedeem(address collateral, uint256 stableAmount) external returns (uint256) {
        return redeemHandler.settleQueuedRedeemFor(msg.sender, collateral, stableAmount);
    }

    function quotePrice(address collateral) external view returns (uint256) {
        uint256 mintP = mintHandler.quoteMintPrice(collateral);
        uint256 redeemP = redeemHandler.quoteRedeemPrice(collateral);
        require(mintP == redeemP, "PRICE_MISMATCH");
        return mintP;
    }

    function quoteSettlementCollateral(address collateral, uint256 stableAmount) external view returns (uint256) {
        return redeemHandler.quoteSettlementCollateral(collateral, stableAmount);
    }
}
