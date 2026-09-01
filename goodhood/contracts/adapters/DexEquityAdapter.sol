// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {IEquityAdapter} from "../interfaces/IEquityAdapter.sol";
import {IUniswapV2Router02} from "../interfaces/IUniswapV2.sol";

/// @notice Acquires a tokenized equity from a Uniswap-V2-style pool.
/// @dev Usable today against a permissionless tokenized-equity wrapper (xStocks /
///      Backed-style HOODx). It will NOT work against a Robinhood-issued tokenized
///      share, which restricts transfers to KYC-whitelisted holders — that needs a
///      permissioned adapter conforming to the same interface.
contract DexEquityAdapter is IEquityAdapter {
    using SafeERC20 for IERC20;

    address public immutable override settlementToken;
    address public immutable override equityToken;
    IUniswapV2Router02 public immutable router;

    /// @dev Optional intermediate hop when no direct settlement/equity pool exists.
    address public immutable intermediateToken;

    error SwapProducedNothing();

    constructor(
        address router_,
        address settlementToken_,
        address equityToken_,
        address intermediateToken_
    ) {
        router = IUniswapV2Router02(router_);
        settlementToken = settlementToken_;
        equityToken = equityToken_;
        intermediateToken = intermediateToken_;
    }

    function _path() internal view returns (address[] memory path) {
        if (intermediateToken == address(0)) {
            path = new address[](2);
            path[0] = settlementToken;
            path[1] = equityToken;
        } else {
            path = new address[](3);
            path[0] = settlementToken;
            path[1] = intermediateToken;
            path[2] = equityToken;
        }
    }

    function quote(uint256 amountIn) external view override returns (uint256) {
        address[] memory path = _path();
        uint256[] memory amounts = router.getAmountsOut(amountIn, path);
        return amounts[amounts.length - 1];
    }

    function purchase(uint256 amountIn, uint256 minAmountOut, address recipient)
        external
        override
        returns (uint256 amountOut)
    {
        IERC20(settlementToken).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(settlementToken).forceApprove(address(router), amountIn);

        uint256 before = IERC20(equityToken).balanceOf(recipient);
        router.swapExactTokensForTokensSupportingFeeOnTransferTokens(
            amountIn, minAmountOut, _path(), recipient, block.timestamp
        );
        amountOut = IERC20(equityToken).balanceOf(recipient) - before;
        if (amountOut == 0) revert SwapProducedNothing();
    }
}
