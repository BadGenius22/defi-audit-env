// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

interface IPriceFeed {
    function decimals() external view returns (uint8);
    function latestRoundData()
        external
        view
        returns (
            uint80 roundId,
            int256 answer,
            uint256 startedAt,
            uint256 updatedAt,
            uint80 answeredInRound
        );
}

contract MockPriceFeed is IPriceFeed {
    uint8 public immutable override decimals;
    int256 private _answer;
    uint256 private _updatedAt;
    uint80 private _roundId;

    constructor(uint8 _decimals, int256 initialAnswer, uint256 initialUpdatedAt) {
        decimals = _decimals;
        _answer = initialAnswer;
        _updatedAt = initialUpdatedAt;
        _roundId = 1;
    }

    function setRoundData(int256 newAnswer, uint256 newUpdatedAt) external {
        _roundId += 1;
        _answer = newAnswer;
        _updatedAt = newUpdatedAt;
    }

    function latestRoundData()
        external
        view
        override
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        return (_roundId, _answer, _updatedAt, _updatedAt, _roundId);
    }
}
