// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

interface Vm {
    function prank(address) external;
    function startPrank(address) external;
    function stopPrank() external;
    function warp(uint256) external;
    function expectRevert() external;
    function expectRevert(bytes calldata) external;
    function assume(bool) external;
}

abstract contract TestBase {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function assertTrue(bool cond, string memory msg_) internal pure {
        require(cond, msg_);
    }

    function assertEq(uint256 a, uint256 b, string memory msg_) internal pure {
        require(a == b, msg_);
    }

    function assertEq(address a, address b, string memory msg_) internal pure {
        require(a == b, msg_);
    }

    function assertGt(uint256 a, uint256 b, string memory msg_) internal pure {
        require(a > b, msg_);
    }

    function assertGe(uint256 a, uint256 b, string memory msg_) internal pure {
        require(a >= b, msg_);
    }

    function assertLe(uint256 a, uint256 b, string memory msg_) internal pure {
        require(a <= b, msg_);
    }
}
