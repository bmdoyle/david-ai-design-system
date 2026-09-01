// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IEquityAdapter} from "../interfaces/IEquityAdapter.sol";

/// @notice Adapter whose venue is unreachable, to prove failures degrade gracefully.
contract RevertingAdapter is IEquityAdapter {
    address public immutable override settlementToken;
    address public immutable override equityToken;

    /// @dev When false, quoting succeeds and only the purchase leg fails.
    bool public immutable failQuote;

    constructor(address settlementToken_, address equityToken_, bool failQuote_) {
        settlementToken = settlementToken_;
        equityToken = equityToken_;
        failQuote = failQuote_;
    }

    function quote(uint256 amountIn) external view override returns (uint256) {
        require(!failQuote, "RevertingAdapter: quote");
        return amountIn;
    }

    function purchase(uint256, uint256, address) external pure override returns (uint256) {
        revert("RevertingAdapter: purchase");
    }
}
