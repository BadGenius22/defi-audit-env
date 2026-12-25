// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "./TestBase.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {StableMintDesk} from "../src/StableMintDesk.sol";
import {StableRedeemDesk} from "../src/StableRedeemDesk.sol";

interface VmLikeP01 {
    function prank(address) external;
    function warp(uint256) external;
}

contract StableDeskHandler {
    MockERC20 public immutable col;
    MockERC20 public immutable usd;
    StableMintDesk public immutable mintDesk;
    StableRedeemDesk public immutable redeemDesk;
    address public immutable admin;
    address[4] public actors;

    mapping(uint256 => uint256) public ghostInstantOutflowByDay;
    mapping(uint256 => mapping(address => uint256)) public ghostSameDayMinted;
    bool public sameDayInstantPayoutDetected;
    bool public dailyCapExceeded;
    bool public instantDrainedQueuedReserve;

    constructor(
        MockERC20 _col,
        MockERC20 _usd,
        StableMintDesk _mintDesk,
        StableRedeemDesk _redeemDesk,
        address[4] memory _actors
    ) {
        col = _col;
        usd = _usd;
        mintDesk = _mintDesk;
        redeemDesk = _redeemDesk;
        admin = msg.sender;
        actors = _actors;
    }

    function _vm() internal pure returns (VmLikeP01) {
        return VmLikeP01(address(uint160(uint256(keccak256("hevm cheat code")))));
    }

    function _pendingQueuedTotal() internal view returns (uint256 pending) {
        uint256 maxId = redeemDesk.nextRequestId();
        for (uint256 id = 1; id <= maxId; id++) {
            (address user, uint256 amt, bool settled) = redeemDesk.queuedRequests(id);
            if (user != address(0) && !settled) {
                pending += amt;
            }
        }
    }

    function actMint(uint8 payerRaw, uint8 recipRaw, bool useMintFor, uint96 amtRaw) external {
        address payer = actors[payerRaw % 4];
        address recip = useMintFor ? actors[recipRaw % 4] : payer;
        uint256 amt = (uint256(amtRaw) % 80_000e18) + 1_000e18;
        if (col.balanceOf(payer) < amt) return;

        uint256 day = redeemDesk.currentDay();
        _vm().prank(payer);
        if (useMintFor) {
            try mintDesk.mintFor(recip, amt) {
                ghostSameDayMinted[day][recip] += amt;
            } catch {}
        } else {
            try mintDesk.directMint(amt) {
                ghostSameDayMinted[day][payer] += amt;
            } catch {}
        }
    }

    function actRedeem(uint8 idxRaw, uint96 amtRaw) external {
        address u = actors[idxRaw % 4];
        uint256 bal = usd.balanceOf(u);
        if (bal == 0) return;
        uint256 amt = (uint256(amtRaw) % bal) + 1;
        uint256 day = redeemDesk.currentDay();
        uint256 sameDayAmt = ghostSameDayMinted[day][u];
        uint256 seasonedBal = bal > sameDayAmt ? bal - sameDayAmt : 0;
        uint256 liquidBefore = col.balanceOf(address(redeemDesk));
        uint256 queuedBefore = _pendingQueuedTotal();

        _vm().prank(u);
        try redeemDesk.directRedeem(amt) returns (bool paid, uint256) {
            if (paid) {
                if (amt > seasonedBal) {
                    sameDayInstantPayoutDetected = true;
                }
                if (liquidBefore < queuedBefore + amt) {
                    instantDrainedQueuedReserve = true;
                }
                ghostInstantOutflowByDay[day] += amt;
                if (ghostInstantOutflowByDay[day] > redeemDesk.dailyInstantCap()) {
                    dailyCapExceeded = true;
                }
            } else if (sameDayAmt > 0) {
                // Queued redemption consumes same-day minted balance first.
                ghostSameDayMinted[day][u] = sameDayAmt > amt ? sameDayAmt - amt : 0;
            }
        } catch {}
    }

    function actSettle(uint16 reqRaw) external {
        uint256 maxId = redeemDesk.nextRequestId();
        if (maxId == 0) return;
        uint256 id = (uint256(reqRaw) % maxId) + 1;
        (address user, uint256 amt, bool settled) = redeemDesk.queuedRequests(id);
        if (user == address(0) || settled || amt == 0) return;
        if (col.balanceOf(address(redeemDesk)) < amt) return;

        _vm().prank(admin);
        try redeemDesk.settleQueued(id) {} catch {}
    }

    function actWarp(uint32 dtRaw) external {
        uint256 dt = (uint256(dtRaw) % 2 days) + 4 hours;
        _vm().warp(block.timestamp + dt);
    }
}

contract StableDeskInvariantTest is TestBase {
    MockERC20 internal col;
    MockERC20 internal usd;
    StableRedeemDesk internal redeemDesk;
    StableMintDesk internal mintDesk;
    StableDeskHandler internal handler;

    address[4] internal actors;
    uint256 internal constant CAP = 100_000e18;

    function setUp() public {
        vm.warp(10 days);
        actors[0] = address(0x2101);
        actors[1] = address(0x2102);
        actors[2] = address(0x2103);
        actors[3] = address(0x2104);

        col = new MockERC20("Collateral", "COL", 18);
        usd = new MockERC20("Protocol USD", "PUSD", 18);
        redeemDesk = new StableRedeemDesk(address(col), address(usd), CAP);
        mintDesk = new StableMintDesk(address(col), address(usd), address(redeemDesk));
        redeemDesk.setMintDesk(address(mintDesk));

        for (uint256 i = 0; i < 4; i++) {
            col.mint(actors[i], 400_000e18);
            vm.startPrank(actors[i]);
            col.approve(address(mintDesk), type(uint256).max);
            usd.approve(address(redeemDesk), type(uint256).max);
            vm.stopPrank();
        }

        // Seed Day 10 prior-day holders + partial off-desk reserve gap so queued solvency is exercised under fuzzing.
        vm.prank(actors[0]);
        mintDesk.directMint(150_000e18);
        usd.mint(actors[1], 60_000e18);

        vm.warp(11 days);

        handler = new StableDeskHandler(col, usd, mintDesk, redeemDesk, actors);
        targetContract(address(handler));
    }

    /// @notice Verifies daily instant cap enforcement, same-day minter queuing, and queued-liability reserve solvency.
    function invariant_dailyCapAndReserveSolvency() public view {
        assertLe(
            redeemDesk.instantRedeemedByDay(redeemDesk.currentDay()),
            redeemDesk.dailyInstantCap(),
            "recorded daily instant redemptions exceeded daily cap"
        );
        assertFalse(handler.sameDayInstantPayoutDetected(), "same-day minter paid instantly");
        assertFalse(handler.dailyCapExceeded(), "gross daily instant outflow exceeded daily cap");
        assertFalse(
            handler.instantDrainedQueuedReserve(),
            "instant redeem drained collateral backing pending queued requests"
        );
    }
}
