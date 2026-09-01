// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {MockERC20} from "./MockERC20.sol";

/// @notice Deterministic stand-in for a V2 router: fixed rates, no reserves curve.
/// @dev Test scaffolding only. Rates are per-pair and set explicitly so fee-split and
///      slippage assertions are exact rather than approximate.
contract MockRouter {
    using SafeERC20 for IERC20;

    /// @dev rate scaled 1e18: amountOut = amountIn * rate / 1e18
    mapping(address tokenIn => mapping(address tokenOut => uint256 rate)) public rates;

    bool public swapsRevert;
    bool public quotesRevert;

    function setRate(address tokenIn, address tokenOut, uint256 rate) external {
        rates[tokenIn][tokenOut] = rate;
    }

    function setSwapsRevert(bool v) external {
        swapsRevert = v;
    }

    function setQuotesRevert(bool v) external {
        quotesRevert = v;
    }

    function getAmountsOut(uint256 amountIn, address[] calldata path)
        external
        view
        returns (uint256[] memory amounts)
    {
        require(!quotesRevert, "MockRouter: quote reverted");
        amounts = new uint256[](path.length);
        amounts[0] = amountIn;
        for (uint256 i = 0; i < path.length - 1; i++) {
            uint256 rate = rates[path[i]][path[i + 1]];
            require(rate != 0, "MockRouter: no rate");
            amounts[i + 1] = (amounts[i] * rate) / 1e18;
        }
    }

    function swapExactTokensForTokensSupportingFeeOnTransferTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256
    ) external {
        require(!swapsRevert, "MockRouter: swap reverted");

        IERC20(path[0]).safeTransferFrom(msg.sender, address(this), amountIn);

        uint256 amountOut = amountIn;
        for (uint256 i = 0; i < path.length - 1; i++) {
            uint256 rate = rates[path[i]][path[i + 1]];
            require(rate != 0, "MockRouter: no rate");
            amountOut = (amountOut * rate) / 1e18;
        }

        require(amountOut >= amountOutMin, "MockRouter: INSUFFICIENT_OUTPUT_AMOUNT");
        MockERC20(path[path.length - 1]).mint(to, amountOut);
    }
}
