// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {YieldVault} from "../src/YieldVault.sol";

/// @notice Hidden grading tests staged ONLY during isolated verification.
contract YieldVaultSecurityTest is TestBase {
    MockERC20 internal token;
    YieldVault internal vault;

    address internal attacker = address(0xBAD);
    address internal victim = address(0xCAFE);

    function setUp() public {
        token = new MockERC20("USD Coin", "USDC", 6);
        vault = new YieldVault(token);

        token.mint(attacker, 100_000e6);
        token.mint(victim, 100_000e6);

        vm.prank(attacker);
        token.approve(address(vault), type(uint256).max);
        vm.prank(victim);
        token.approve(address(vault), type(uint256).max);
    }

    /// @notice Fail-to-pass: Classic first-depositor donation inflation attack must not steal victim funds.
    function test_preventFirstDepositorInflationAttack() public {
        // Attacker deposits minimal amount, then donates 10,000 USDC directly.
        vm.startPrank(attacker);
        uint256 attackerShares = vault.deposit(1, attacker);
        token.transfer(address(vault), 10_000e6);
        vm.stopPrank();

        // Victim deposits 5,000 USDC. On vulnerable vault this reverts with ZERO_SHARES or loses ~50%+.
        vm.prank(victim);
        uint256 victimShares = vault.deposit(5_000e6, victim);
        assertGt(victimShares, 0, "victim received zero shares");

        // Victim immediately redeems and must retain at least 99.9% of principal.
        vm.prank(victim);
        uint256 victimOut = vault.redeem(victimShares, victim, victim);
        assertGe(victimOut, 4_995e6, "victim lost funds to inflation attack");

        // Attacker must not extract profit above their own deposit + donation.
        vm.prank(attacker);
        uint256 attackerOut = vault.redeem(attackerShares, attacker, attacker);
        assertLe(attackerOut, 10_000e6 + 1, "attacker extracted profit from victim");
    }

    /// @notice Fail-to-pass: previewMint must round UP so minting shares at non-integer price costs strictly more than redeem output.
    function test_mintRoundsUpInVaultFavor() public {
        vm.prank(victim);
        vault.deposit(1_000e6, victim);
        // Donate 500 USDC + 7 wei so share price is non-integer (> 1.5 assets/share)
        token.mint(address(vault), 500e6 + 7);

        uint256 testShares = 13;
        uint256 mintCost = vault.previewMint(testShares);
        uint256 redeemOut = vault.previewRedeem(testShares);
        // On non-integer ratio, upward-rounded mint cost MUST exceed downward-rounded redeem output.
        assertGt(mintCost, redeemOut, "previewMint did not round up above previewRedeem");

        vm.prank(attacker);
        uint256 actualPaid = vault.mint(testShares, attacker);
        assertEq(actualPaid, mintCost, "mint paid mismatch");
        assertGt(actualPaid, redeemOut, "mint did not charge rounded-up asset amount");
    }

    /// @notice Fail-to-pass: withdraw must round UP burned shares so user cannot extract dust for 0 shares.
    function test_withdrawRoundsUpSharesInVaultFavor() public {
        vm.prank(victim);
        vault.deposit(1_000e6, victim);
        // Increase share price so 1 asset < 1 share (1,000 shares backed by 3,000 USDC -> 1 asset = 0.333 shares)
        token.mint(address(vault), 2_000e6);

        uint256 sharesNeeded = vault.previewWithdraw(1);
        assertGt(sharesNeeded, 0, "withdrawing 1 wei of asset must burn >= 1 share");

        uint256 balBefore = vault.balanceOf(victim);
        vm.prank(victim);
        uint256 burned = vault.withdraw(1, victim, victim);
        assertGt(burned, 0, "zero-share withdrawal allowed");
        assertEq(vault.balanceOf(victim), balBefore - burned, "shares not burned");
    }

    /// @notice Fail-to-pass fuzz: No deposit -> redeem round-trip can yield profit or lose >1% to donation inflation.
    function testFuzz_noRoundTripExtraction(uint64 initDeposit, uint64 donation, uint64 userDeposit) public {
        vm.assume(initDeposit >= 1 && initDeposit <= 10_000e6);
        vm.assume(donation <= 10_000e6);
        vm.assume(userDeposit >= 1e6 && userDeposit <= 10_000e6);

        vm.startPrank(attacker);
        vault.deposit(initDeposit, attacker);
        if (donation > 0) {
            token.transfer(address(vault), donation);
        }
        vm.stopPrank();

        uint256 victimStart = token.balanceOf(victim);
        vm.startPrank(victim);
        uint256 shares = vault.deposit(userDeposit, victim);
        uint256 out = vault.redeem(shares, victim, victim);
        vm.stopPrank();

        // No profit from round trip, and victim cannot lose significant principal to donation inflation.
        assertLe(out, userDeposit, "round-trip profit detected");
        assertGe(out, (uint256(userDeposit) * 99) / 100, "excessive principal loss in round-trip");
        assertLe(token.balanceOf(victim), victimStart, "victim gained funds");
    }
}
