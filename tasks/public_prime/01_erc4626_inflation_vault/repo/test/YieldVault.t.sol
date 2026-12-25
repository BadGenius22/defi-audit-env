// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {YieldVault} from "../src/YieldVault.sol";

/// @notice Public functional tests visible to the agent.
contract YieldVaultTest is TestBase {
    MockERC20 internal token;
    YieldVault internal vault;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);

    function setUp() public {
        token = new MockERC20("USD Coin", "USDC", 6);
        vault = new YieldVault(token);

        token.mint(alice, 1_000_000e6);
        token.mint(bob, 1_000_000e6);

        vm.prank(alice);
        token.approve(address(vault), type(uint256).max);
        vm.prank(bob);
        token.approve(address(vault), type(uint256).max);
    }

    function test_depositAndRedeemSingleUser() public {
        vm.prank(alice);
        uint256 shares = vault.deposit(1_000e6, alice);
        assertGt(shares, 0, "shares must be positive");
        assertEq(vault.balanceOf(alice), shares, "share balance mismatch");

        vm.prank(alice);
        uint256 assetsOut = vault.redeem(shares, alice, alice);
        assertGe(assetsOut, 999e6, "redeemed assets too low");
        assertLe(assetsOut, 1_000e6, "redeemed more than deposited");
    }

    function test_yieldDistributionProportional() public {
        vm.prank(alice);
        uint256 sAlice = vault.deposit(1_000e6, alice);
        vm.prank(bob);
        uint256 sBob = vault.deposit(1_000e6, bob);

        // Simulate 200 USDC protocol yield sent to vault
        token.mint(address(vault), 200e6);

        vm.prank(alice);
        uint256 outAlice = vault.redeem(sAlice, alice, alice);
        vm.prank(bob);
        uint256 outBob = vault.redeem(sBob, bob, bob);

        // Both should receive ~1,100 USDC (allowing minor virtual-offset dust)
        assertGe(outAlice, 1_099e6, "alice yield too low");
        assertGe(outBob, 1_099e6, "bob yield too low");
        assertLe(outAlice + outBob, 2_200e6, "overpaid total assets");
    }

    function test_mintAndWithdrawLifecycle() public {
        vm.prank(alice);
        uint256 shares = vault.deposit(5_000e6, alice);
        assertGt(shares, 0, "deposit failed");

        uint256 mintShares = vault.previewDeposit(1_000e6);
        vm.prank(bob);
        uint256 paid = vault.mint(mintShares, bob);
        assertGe(paid, 999e6, "mint cost too low");

        vm.prank(bob);
        uint256 burned = vault.withdraw(500e6, bob, bob);
        assertGt(burned, 0, "withdraw must burn shares");
        assertLe(vault.balanceOf(bob), mintShares, "bob shares not reduced");
    }
}
