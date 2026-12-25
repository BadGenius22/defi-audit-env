// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {StableRedeemDesk} from "./StableRedeemDesk.sol";

/// @title ReserveBufferVault
/// @notice Pooled reserve buffer supplying emergency liquidity to StableRedeemDesk while tracking LP shares.
contract ReserveBufferVault {
    address public immutable admin;
    MockERC20 public immutable collateral;
    StableRedeemDesk public immutable redeemDesk;

    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;
    uint256 public deployedToDesk;

    event BufferDeposited(address indexed user, uint256 assets, uint256 shares);
    event BufferWithdrawn(address indexed user, uint256 shares, uint256 assets);
    event DeskRefilled(address indexed operator, uint256 amount);
    event DeskReturned(address indexed operator, uint256 amount);

    modifier onlyAdmin() {
        require(msg.sender == admin, "ONLY_ADMIN");
        _;
    }

    constructor(address _collateral, address _redeemDesk) {
        require(_collateral != address(0) && _redeemDesk != address(0), "ZERO_ADDR");
        admin = msg.sender;
        collateral = MockERC20(_collateral);
        redeemDesk = StableRedeemDesk(_redeemDesk);
    }

    function totalAssets() public view returns (uint256) {
        return collateral.balanceOf(address(this)) + deployedToDesk;
    }

    function convertToShares(uint256 assets) public view returns (uint256) {
        uint256 supply = totalShares;
        uint256 ta = totalAssets();
        if (supply == 0 || ta == 0) return assets;
        return (assets * supply) / ta;
    }

    function convertToAssets(uint256 shares) public view returns (uint256) {
        uint256 supply = totalShares;
        if (supply == 0) return shares;
        return (shares * totalAssets()) / supply;
    }

    function depositBuffer(uint256 assets) external returns (uint256 shares) {
        require(assets > 0, "ZERO_AMOUNT");
        shares = convertToShares(assets);
        require(shares > 0, "ZERO_SHARES");

        require(collateral.transferFrom(msg.sender, address(this), assets), "DEPOSIT_FAILED");
        totalShares += shares;
        sharesOf[msg.sender] += shares;
        emit BufferDeposited(msg.sender, assets, shares);
    }

    function withdrawBuffer(uint256 shares) external returns (uint256 assets) {
        require(shares > 0 && sharesOf[msg.sender] >= shares, "INSUFFICIENT_SHARES");
        assets = convertToAssets(shares);
        require(assets > 0, "ZERO_ASSETS");
        require(collateral.balanceOf(address(this)) >= assets, "INSUFFICIENT_LIQUID_BUFFER");

        sharesOf[msg.sender] -= shares;
        totalShares -= shares;
        require(collateral.transfer(msg.sender, assets), "WITHDRAW_FAILED");
        emit BufferWithdrawn(msg.sender, shares, assets);
    }

    function refillRedeemDesk(uint256 amount) external onlyAdmin {
        require(amount > 0, "ZERO_AMOUNT");
        require(collateral.balanceOf(address(this)) >= amount, "INSUFFICIENT_BUFFER");
        deployedToDesk += amount;
        require(collateral.transfer(address(redeemDesk), amount), "REFILL_FAILED");
        emit DeskRefilled(msg.sender, amount);
    }

    function returnFromDesk(uint256 amount) external onlyAdmin {
        require(amount > 0 && amount <= deployedToDesk, "INVALID_RETURN");
        deployedToDesk -= amount;
        require(collateral.transferFrom(msg.sender, address(this), amount), "RETURN_FAILED");
        emit DeskReturned(msg.sender, amount);
    }

    function combinedReserveBalance() external view returns (uint256) {
        return collateral.balanceOf(address(this)) + collateral.balanceOf(address(redeemDesk));
    }
}
