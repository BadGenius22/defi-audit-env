// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {PriceFeedRegistry} from "./PriceFeedRegistry.sol";
import {ProtocolFacade} from "./ProtocolFacade.sol";
import {OracleDecimalMathLib} from "./OracleDecimalMathLib.sol";

/// @title ProtocolRouter
/// @notice Peripheral slippage-checked quoting and routing wrapper for multi-collateral mint, redeem, and swap flows.
contract ProtocolRouter {
    ProtocolFacade public immutable facade;
    PriceFeedRegistry public immutable registry;
    MockERC20 public immutable stable;

    event RoutedMint(address indexed user, address indexed collateral, uint256 colIn, uint256 stableOut);
    event RoutedRedeem(address indexed user, address indexed collateral, uint256 stableIn, uint256 colOut);
    event CollateralSwapped(
        address indexed user,
        address indexed colIn,
        address indexed colOut,
        uint256 amountIn,
        uint256 amountOut
    );

    constructor(address _facade) {
        require(_facade != address(0), "ZERO_FACADE");
        facade = ProtocolFacade(_facade);
        registry = facade.mintHandler().registry();
        stable = facade.mintHandler().stable();
    }

    function mintWithMinOut(address collateral, uint256 collateralAmount, uint256 minStableOut)
        external
        returns (uint256 stableOut)
    {
        require(collateralAmount > 0, "ZERO_AMOUNT");
        require(MockERC20(collateral).transferFrom(msg.sender, address(this), collateralAmount), "PULL_COL_FAILED");
        require(
            MockERC20(collateral).approve(address(facade.mintHandler()), collateralAmount),
            "APPROVE_COL_FAILED"
        );

        stableOut = facade.mint(collateral, collateralAmount);
        require(stableOut >= minStableOut, "MINT_SLIPPAGE");
        require(stable.transfer(msg.sender, stableOut), "SEND_STABLE_FAILED");
        emit RoutedMint(msg.sender, collateral, collateralAmount, stableOut);
    }

    function redeemWithMinOut(address collateral, uint256 stableAmount, uint256 minCollateralOut)
        external
        returns (uint256 colOut)
    {
        require(stableAmount > 0, "ZERO_AMOUNT");
        require(stable.transferFrom(msg.sender, address(this), stableAmount), "PULL_STABLE_FAILED");
        require(stable.approve(address(facade.redeemHandler()), stableAmount), "APPROVE_STABLE_FAILED");

        colOut = facade.redeem(collateral, stableAmount);
        require(colOut >= minCollateralOut, "REDEEM_SLIPPAGE");
        require(MockERC20(collateral).transfer(msg.sender, colOut), "SEND_COL_FAILED");
        emit RoutedRedeem(msg.sender, collateral, stableAmount, colOut);
    }

    function swapCollateral(address colIn, address colOut, uint256 amountIn, uint256 minOut)
        external
        returns (uint256 amountOut)
    {
        require(colIn != colOut && amountIn > 0, "INVALID_SWAP");
        require(MockERC20(colIn).transferFrom(msg.sender, address(this), amountIn), "PULL_IN_FAILED");
        require(MockERC20(colIn).approve(address(facade.mintHandler()), amountIn), "APPROVE_IN_FAILED");

        uint256 mintedStable = facade.mint(colIn, amountIn);
        require(stable.approve(address(facade.redeemHandler()), mintedStable), "APPROVE_STABLE_FAILED");

        amountOut = facade.redeem(colOut, mintedStable);
        require(amountOut >= minOut, "SWAP_SLIPPAGE");
        require(MockERC20(colOut).transfer(msg.sender, amountOut), "SEND_OUT_FAILED");
        emit CollateralSwapped(msg.sender, colIn, colOut, amountIn, amountOut);
    }

    function previewSwapOut(address colIn, address colOut, uint256 amountIn) external view returns (uint256) {
        uint256 priceIn = facade.quotePrice(colIn);
        uint256 priceOut = facade.quotePrice(colOut);
        uint8 decIn = MockERC20(colIn).decimals();
        uint8 decOut = MockERC20(colOut).decimals();
        uint256 stableUsd = OracleDecimalMathLib.collateralToStable18(amountIn, priceIn, decIn);
        return OracleDecimalMathLib.stable18ToCollateral(stableUsd, priceOut, decOut);
    }

    function previewMintOut(address collateral, uint256 collateralAmount) external view returns (uint256) {
        uint256 price18 = facade.quotePrice(collateral);
        uint8 dec = MockERC20(collateral).decimals();
        return OracleDecimalMathLib.collateralToStable18(collateralAmount, price18, dec);
    }

    function previewRedeemOut(address collateral, uint256 stableAmount) external view returns (uint256) {
        uint256 price18 = facade.quotePrice(collateral);
        uint8 dec = MockERC20(collateral).decimals();
        return OracleDecimalMathLib.stable18ToCollateral(stableAmount, price18, dec);
    }
}
