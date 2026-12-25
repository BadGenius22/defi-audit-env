// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";
import {MockOracle} from "./MockOracle.sol";

/// @title LeverageEngine
/// @notice Minimal collateralized borrowing and liquidation engine.
/// @dev Baseline contains stale interest accrual and unbounded liquidation seizure bugs.
contract LeverageEngine {
    MockERC20 public immutable collateralToken;
    MockERC20 public immutable debtToken;
    MockOracle public immutable oracle;

    uint256 public constant WAD = 1e18;
    uint256 public constant BPS = 10_000;
    uint256 public constant LIQ_THRESHOLD_BPS = 8_000; // 80% LTV
    uint256 public constant LIQ_BONUS_BPS = 500;       // 5% liquidator bonus
    uint256 public constant CLOSE_FACTOR_BPS = 5_000;  // 50% max repay unless bad debt
    // ~10% APR linearized per second (0.10 / 31_536_000 * 1e18)
    uint256 public constant RATE_PER_SECOND = 3_170_979_198;

    struct Position {
        uint256 collateral;
        uint256 debt;
        uint256 lastAccrued;
    }

    mapping(address => Position) public positions;
    uint256 public totalCollateral;
    uint256 public badDebt;

    constructor(MockERC20 _collateral, MockERC20 _debt, MockOracle _oracle) {
        collateralToken = _collateral;
        debtToken = _debt;
        oracle = _oracle;
    }

    function pendingDebt(address user) public view returns (uint256) {
        Position memory p = positions[user];
        if (p.debt == 0 || p.lastAccrued == 0 || block.timestamp <= p.lastAccrued) {
            return p.debt;
        }
        uint256 dt = block.timestamp - p.lastAccrued;
        uint256 interest = (p.debt * RATE_PER_SECOND * dt) / WAD;
        return p.debt + interest;
    }

    function accrue(address user) public {
        Position storage p = positions[user];
        if (p.debt > 0 && p.lastAccrued > 0 && block.timestamp > p.lastAccrued) {
            uint256 dt = block.timestamp - p.lastAccrued;
            uint256 interest = (p.debt * RATE_PER_SECOND * dt) / WAD;
            p.debt += interest;
        }
        p.lastAccrued = block.timestamp;
    }

    function healthFactor(address user) public view returns (uint256) {
        Position memory p = positions[user];
        // Flaw 1: uses stale stored p.debt instead of pendingDebt(user)
        if (p.debt == 0) return type(uint256).max;
        uint256 collateralValue = (p.collateral * oracle.price()) / WAD;
        uint256 maxBorrow = (collateralValue * LIQ_THRESHOLD_BPS) / BPS;
        return (maxBorrow * WAD) / p.debt;
    }

    function depositCollateral(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        collateralToken.transferFrom(msg.sender, address(this), amount);
        positions[msg.sender].collateral += amount;
        totalCollateral += amount;
        if (positions[msg.sender].lastAccrued == 0) {
            positions[msg.sender].lastAccrued = block.timestamp;
        }
    }

    function borrow(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        accrue(msg.sender);
        positions[msg.sender].debt += amount;
        require(healthFactor(msg.sender) >= WAD, "UNHEALTHY");
        debtToken.transfer(msg.sender, amount);
    }

    function repay(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        accrue(msg.sender);
        Position storage p = positions[msg.sender];
        uint256 pay = amount > p.debt ? p.debt : amount;
        debtToken.transferFrom(msg.sender, address(this), pay);
        p.debt -= pay;
    }

    function withdrawCollateral(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        // Flaw 1: fails to call accrue(msg.sender) before health check
        Position storage p = positions[msg.sender];
        require(p.collateral >= amount, "INSUFFICIENT_COLLATERAL");
        p.collateral -= amount;
        totalCollateral -= amount;
        require(healthFactor(msg.sender) >= WAD, "UNHEALTHY");
        collateralToken.transfer(msg.sender, amount);
    }

    function liquidate(address borrower, uint256 repayAmount) external returns (uint256 seized) {
        require(repayAmount > 0, "ZERO_AMOUNT");
        // Flaw 1: does not accrue borrower interest before health check
        require(healthFactor(borrower) < WAD, "HEALTHY");

        Position storage p = positions[borrower];
        uint256 price = oracle.price();

        // Flaw 2 & 3: no close-factor enforcement and no cap at p.collateral (can seize other users' collateral!)
        debtToken.transferFrom(msg.sender, address(this), repayAmount);
        seized = (repayAmount * WAD * (BPS + LIQ_BONUS_BPS)) / (price * BPS);

        if (repayAmount >= p.debt) {
            p.debt = 0;
        } else {
            p.debt -= repayAmount;
        }

        if (seized >= p.collateral) {
            // Bug: zeros p.collateral while transferring full uncapped `seized` from shared pool!
            totalCollateral -= p.collateral;
            p.collateral = 0;
        } else {
            p.collateral -= seized;
            totalCollateral -= seized;
        }

        collateralToken.transfer(msg.sender, seized);
    }
}
