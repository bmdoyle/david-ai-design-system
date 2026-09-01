// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Pluggable venue for acquiring a tokenized equity with a settlement asset.
/// @dev Robinhood-issued tokenized stock is transfer-restricted to KYC-whitelisted
///      holders, so the venue a reserve can actually reach differs per chain and per
///      issuer. Isolating the purchase leg behind this interface lets the reserve
///      repoint at a new venue without redeploying the token.
interface IEquityAdapter {
    /// @notice Settlement asset this adapter spends (e.g. USDC).
    function settlementToken() external view returns (address);

    /// @notice Tokenized equity this adapter acquires (e.g. a tokenized HOOD share).
    function equityToken() external view returns (address);

    /// @notice Expected equity output for `amountIn` of settlement, for slippage bounds.
    function quote(uint256 amountIn) external view returns (uint256 amountOut);

    /// @notice Spend `amountIn` settlement (already transferred in) and send the
    ///         acquired equity tokens to `recipient`.
    /// @return amountOut Units of equity token delivered to `recipient`.
    function purchase(uint256 amountIn, uint256 minAmountOut, address recipient)
        external
        returns (uint256 amountOut);
}
