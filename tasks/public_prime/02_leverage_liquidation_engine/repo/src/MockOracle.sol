// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @notice Simple price feed returning collateral price in 18-decimal debt units.
contract MockOracle {
    uint256 public price;

    constructor(uint256 _price) {
        price = _price;
    }

    function setPrice(uint256 _price) external {
        require(_price > 0, "INVALID_PRICE");
        price = _price;
    }
}
