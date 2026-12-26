// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {StableRedeemDesk} from "./StableRedeemDesk.sol";

/// @title StableMintDesk
/// @notice Accepts 1:1 collateral deposits into the redeem desk reserve and mints protocol stablecoins.
contract StableMintDesk {
    MockERC20 public immutable collateral;
    MockERC20 public immutable stable;
    StableRedeemDesk public immutable redeemDesk;

    event Minted(address indexed user, uint256 amount);

    constructor(address _collateral, address _stable, address _redeemDesk) {
        require(_collateral != address(0) && _stable != address(0) && _redeemDesk != address(0), "ZERO_ADDR");
        collateral = MockERC20(_collateral);
        stable = MockERC20(_stable);
        redeemDesk = StableRedeemDesk(_redeemDesk);
    }

    /// @notice Deposit collateral 1:1 into the reserve and mint stablecoins to caller.
    function directMint(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        require(collateral.transferFrom(msg.sender, address(redeemDesk), amount), "TRANSFER_FAILED");
        stable.mint(msg.sender, amount);
        redeemDesk.recordMint(msg.sender, amount);
        emit Minted(msg.sender, amount);
    }

    /// @notice Deposit collateral 1:1 into the reserve and mint stablecoins directly to a specified recipient.
    function mintFor(address recipient, uint256 amount) external {
        require(recipient != address(0), "ZERO_RECIPIENT");
        require(amount > 0, "ZERO_AMOUNT");
        require(collateral.transferFrom(msg.sender, address(redeemDesk), amount), "TRANSFER_FAILED");
        stable.mint(recipient, amount);
        redeemDesk.recordMint(recipient, amount);
        emit Minted(recipient, amount);
    }
}
