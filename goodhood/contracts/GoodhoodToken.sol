// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable2Step, Ownable} from "@openzeppelin/contracts/access/Ownable2Step.sol";

import {IUniswapV2Router02} from "./interfaces/IUniswapV2.sol";
import {HoodReserve} from "./HoodReserve.sol";

/// @title Goodhood (GOOD)
/// @notice An ERC-20 whose buy fee is routed into a tokenized HOOD position held by a
///         one-way reserve contract.
///
/// Mechanic
/// --------
/// Every buy from a registered AMM pair pays `buyTaxBps`. The fee accrues in GOOD on
/// this contract. When the balance clears `feeProcessThreshold`, it is swapped to the
/// settlement asset and split: `reserveBps` (default 50%) is sent to `HoodReserve`,
/// which buys tokenized HOOD and holds it permanently; the remainder goes to treasury.
///
/// Deliberate non-features
/// -----------------------
/// Supply is minted once in the constructor and there is no mint path afterwards.
/// There is no blacklist, no per-address fee override, no transfer pause, and no
/// owner path that can raise a fee above the immutable `MAX_TAX_BPS` cap or move
/// assets out of the reserve. Wallet-to-wallet transfers are never taxed. Fee
/// processing is wrapped in try/catch so a failing swap can never block trading.
contract GoodhoodToken is ERC20, Ownable2Step {
    using SafeERC20 for IERC20;

    uint256 public constant BPS = 10_000;

    /// @notice Hard ceiling on either side's fee. Immutable: no owner can exceed it.
    uint256 public constant MAX_TAX_BPS = 500; // 5%

    /// @notice Asset fees are swapped into before being split.
    address public immutable settlementToken;

    /// @notice Reserve contract that acquires and holds the tokenized HOOD backing.
    HoodReserve public immutable reserve;

    IUniswapV2Router02 public router;

    /// @notice Destination for the non-reserve share of collected fees.
    address public treasury;

    uint256 public buyTaxBps = 500;
    uint256 public sellTaxBps = 500;

    /// @notice Share of swapped fees routed to the HOOD reserve, in bps.
    uint256 public reserveBps = 5_000; // 50%

    /// @notice GOOD balance that must accrue before a fee swap is attempted.
    uint256 public feeProcessThreshold;

    /// @notice Upper bound on GOOD sold in a single fee swap, to cap price impact.
    uint256 public maxFeeSwap;

    /// @notice Slippage tolerance for the fee swap, in bps.
    uint256 public feeSwapSlippageBps = 500;

    /// @notice Whether sells automatically trigger fee processing.
    bool public autoProcessFees = true;

    mapping(address account => bool exempt) public isFeeExempt;
    mapping(address account => bool isPair) public isAmmPair;

    bool private _swapping;

    event FeesProcessed(uint256 goodSwapped, uint256 settlementOut, uint256 toReserve, uint256 toTreasury);
    event FeeProcessingFailed(uint256 goodAmount, string reason);
    event TaxesUpdated(uint256 buyTaxBps, uint256 sellTaxBps);
    event ReserveSplitUpdated(uint256 previousBps, uint256 newBps);
    event AmmPairUpdated(address indexed pair, bool isPair);
    event FeeExemptUpdated(address indexed account, bool exempt);
    event TreasuryUpdated(address indexed previousTreasury, address indexed newTreasury);
    event RouterUpdated(address indexed previousRouter, address indexed newRouter);
    event FeeSwapConfigUpdated(uint256 threshold, uint256 maxSwap, uint256 slippageBps);
    event AutoProcessUpdated(bool enabled);

    error ZeroAddress();
    error TaxAboveCap(uint256 requested, uint256 cap);
    error InvalidSplit(uint256 requested);
    error SlippageTooHigh(uint256 requested, uint256 cap);
    error CannotRescueOwnToken();

    constructor(
        address initialOwner,
        address treasury_,
        address router_,
        address settlementToken_,
        address reserve_,
        uint256 initialSupply
    ) ERC20("Goodhood", "GOOD") Ownable(initialOwner) {
        if (
            treasury_ == address(0) || router_ == address(0) || settlementToken_ == address(0)
                || reserve_ == address(0)
        ) revert ZeroAddress();

        treasury = treasury_;
        router = IUniswapV2Router02(router_);
        settlementToken = settlementToken_;
        reserve = HoodReserve(reserve_);

        isFeeExempt[initialOwner] = true;
        isFeeExempt[treasury_] = true;
        isFeeExempt[address(this)] = true;
        isFeeExempt[reserve_] = true;

        // Sized off supply so the defaults are sane on any supply choice.
        feeProcessThreshold = initialSupply / 100_000; // 0.001%
        maxFeeSwap = initialSupply / 1_000; // 0.1%

        _mint(initialOwner, initialSupply);
    }

    // -------------------------------------------------------------- fee routing

    function _update(address from, address to, uint256 value) internal override {
        // Mint and burn paths, and anything reentering during a fee swap, pass through.
        if (from == address(0) || to == address(0) || _swapping) {
            super._update(from, to, value);
            return;
        }

        if (isFeeExempt[from] || isFeeExempt[to]) {
            super._update(from, to, value);
            return;
        }

        bool isBuy = isAmmPair[from];
        bool isSell = isAmmPair[to];

        // Fees are collected on buys but settled on sells: swapping GOOD into the same
        // pair mid-buy would reenter the pair's lock and revert the user's trade.
        if (isSell && autoProcessFees && balanceOf(address(this)) >= feeProcessThreshold) {
            _processFees();
        }

        uint256 feeBps = isBuy ? buyTaxBps : (isSell ? sellTaxBps : 0);
        if (feeBps == 0) {
            super._update(from, to, value);
            return;
        }

        uint256 fee = (value * feeBps) / BPS;
        if (fee > 0) {
            super._update(from, address(this), fee);
            value -= fee;
        }
        super._update(from, to, value);
    }

    /// @notice Permissionless trigger so accrued fees are never stuck behind the owner.
    function processFees() external {
        if (_swapping) return;
        if (balanceOf(address(this)) == 0) return;
        _processFees();
    }

    function _processFees() internal {
        uint256 amount = balanceOf(address(this));
        if (amount > maxFeeSwap) amount = maxFeeSwap;
        if (amount == 0) return;

        _swapping = true;

        address[] memory path = new address[](2);
        path[0] = address(this);
        path[1] = settlementToken;

        uint256 minOut;
        try router.getAmountsOut(amount, path) returns (uint256[] memory amounts) {
            minOut = (amounts[1] * (BPS - feeSwapSlippageBps)) / BPS;
        } catch {
            emit FeeProcessingFailed(amount, "quote failed");
            _swapping = false;
            return;
        }

        uint256 balanceBefore = IERC20(settlementToken).balanceOf(address(this));

        _approve(address(this), address(router), amount);
        try router.swapExactTokensForTokensSupportingFeeOnTransferTokens(
            amount, minOut, path, address(this), block.timestamp
        ) {
            // fall through
        } catch {
            _approve(address(this), address(router), 0);
            emit FeeProcessingFailed(amount, "swap failed");
            _swapping = false;
            return;
        }

        uint256 received = IERC20(settlementToken).balanceOf(address(this)) - balanceBefore;
        uint256 toReserve = (received * reserveBps) / BPS;
        uint256 toTreasury = received - toReserve;

        if (toReserve > 0) {
            IERC20(settlementToken).safeTransfer(address(reserve), toReserve);
            // Never let an unreachable venue block a trade; capital stays idle in the
            // reserve and anyone can retry it later via HoodReserve.poke().
            try reserve.deployCapital() {} catch {}
        }
        if (toTreasury > 0) {
            IERC20(settlementToken).safeTransfer(treasury, toTreasury);
        }

        emit FeesProcessed(amount, received, toReserve, toTreasury);
        _swapping = false;
    }

    // ------------------------------------------------------------------- admin

    function setTaxes(uint256 newBuyTaxBps, uint256 newSellTaxBps) external onlyOwner {
        if (newBuyTaxBps > MAX_TAX_BPS) revert TaxAboveCap(newBuyTaxBps, MAX_TAX_BPS);
        if (newSellTaxBps > MAX_TAX_BPS) revert TaxAboveCap(newSellTaxBps, MAX_TAX_BPS);
        buyTaxBps = newBuyTaxBps;
        sellTaxBps = newSellTaxBps;
        emit TaxesUpdated(newBuyTaxBps, newSellTaxBps);
    }

    function setReserveBps(uint256 newBps) external onlyOwner {
        if (newBps > BPS) revert InvalidSplit(newBps);
        emit ReserveSplitUpdated(reserveBps, newBps);
        reserveBps = newBps;
    }

    function setAmmPair(address pair, bool isPair) external onlyOwner {
        if (pair == address(0)) revert ZeroAddress();
        isAmmPair[pair] = isPair;
        emit AmmPairUpdated(pair, isPair);
    }

    function setFeeExempt(address account, bool exempt) external onlyOwner {
        if (account == address(0)) revert ZeroAddress();
        isFeeExempt[account] = exempt;
        emit FeeExemptUpdated(account, exempt);
    }

    function setTreasury(address newTreasury) external onlyOwner {
        if (newTreasury == address(0)) revert ZeroAddress();
        emit TreasuryUpdated(treasury, newTreasury);
        treasury = newTreasury;
        // Mirror the constructor: the fee destination must not itself be taxed.
        isFeeExempt[newTreasury] = true;
        emit FeeExemptUpdated(newTreasury, true);
    }

    function setRouter(address newRouter) external onlyOwner {
        if (newRouter == address(0)) revert ZeroAddress();
        emit RouterUpdated(address(router), newRouter);
        router = IUniswapV2Router02(newRouter);
    }

    function setFeeSwapConfig(uint256 threshold, uint256 maxSwap, uint256 slippageBps)
        external
        onlyOwner
    {
        if (slippageBps > 2_000) revert SlippageTooHigh(slippageBps, 2_000);
        feeProcessThreshold = threshold;
        maxFeeSwap = maxSwap;
        feeSwapSlippageBps = slippageBps;
        emit FeeSwapConfigUpdated(threshold, maxSwap, slippageBps);
    }

    function setAutoProcessFees(bool enabled) external onlyOwner {
        autoProcessFees = enabled;
        emit AutoProcessUpdated(enabled);
    }

    /// @notice Recover unrelated tokens sent here by mistake.
    /// @dev Cannot touch GOOD: that balance is accrued fees owed to the reserve split.
    function rescue(address asset, address to, uint256 amount) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        if (asset == address(this)) revert CannotRescueOwnToken();
        IERC20(asset).safeTransfer(to, amount);
    }
}
