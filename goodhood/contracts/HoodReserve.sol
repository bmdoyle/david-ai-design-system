// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IEquityAdapter} from "./interfaces/IEquityAdapter.sol";

/// @title HoodReserve
/// @notice Converts settlement proceeds from Goodhood's buy fee into a tokenized HOOD
///         position and holds it as permanent, publicly auditable backing.
/// @dev Deliberately one-way. There is no owner path that moves settlement or equity
///      out of this contract: `rescue` reverts for both reserve assets, so the only
///      thing capital deposited here can do is become backing. That is the whole point
///      of the design, and it is enforced in code rather than promised in a README.
contract HoodReserve is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant BPS = 10_000;

    /// @notice Asset the reserve receives and spends (e.g. USDC).
    IERC20 public immutable settlementToken;

    /// @notice Venue used to acquire the tokenized equity. Repointable by the owner.
    IEquityAdapter public adapter;

    /// @notice Address permitted to trigger deployment of idle capital (the token).
    address public funder;

    /// @notice Max tolerated slippage against the adapter quote, in bps.
    uint256 public maxSlippageBps = 300;

    /// @notice Minimum idle settlement balance before a purchase is attempted.
    uint256 public minDeployAmount;

    /// @notice Lifetime settlement spent acquiring equity.
    uint256 public totalSettlementDeployed;

    /// @notice Lifetime equity units acquired.
    uint256 public totalEquityAcquired;

    /// @notice Every asset the reserve has ever held as backing.
    /// @dev Latched on adapter assignment and never cleared. Without this, repointing
    ///      the adapter would make the previous equity token rescuable and hand the
    ///      owner a path to drain existing backing.
    mapping(address asset => bool isBacking) public isReserveAsset;

    event AdapterUpdated(address indexed previousAdapter, address indexed newAdapter);
    event FunderUpdated(address indexed previousFunder, address indexed newFunder);
    event SlippageUpdated(uint256 previousBps, uint256 newBps);
    event MinDeployUpdated(uint256 previousAmount, uint256 newAmount);
    event CapitalDeployed(uint256 settlementIn, uint256 equityOut);
    event DeploymentSkipped(uint256 idleBalance, string reason);

    error ZeroAddress();
    error NotFunder();
    error SlippageTooHigh(uint256 requestedBps, uint256 maxBps);
    error AdapterAssetMismatch();
    error ReserveAssetNotRescuable(address asset);

    constructor(address initialOwner, address settlementToken_, address adapter_)
        Ownable(initialOwner)
    {
        if (settlementToken_ == address(0)) revert ZeroAddress();
        settlementToken = IERC20(settlementToken_);
        if (adapter_ != address(0)) _setAdapter(adapter_);
    }

    modifier onlyFunderOrOwner() {
        if (msg.sender != funder && msg.sender != owner()) revert NotFunder();
        _;
    }

    // ---------------------------------------------------------------- purchases

    /// @notice Spend idle settlement on tokenized equity, keeping the result here.
    /// @dev Never reverts on an unreachable or illiquid venue: it emits
    ///      `DeploymentSkipped` and leaves the capital idle for a later attempt. The
    ///      token contract calls this inside a transfer, so a revert here would brick
    ///      trading — capital sitting idle is recoverable, a bricked token is not.
    function deployCapital() external nonReentrant onlyFunderOrOwner returns (uint256 equityOut) {
        return _deployCapital();
    }

    /// @notice Permissionless retry, so idle capital is never stranded behind an owner.
    function poke() external nonReentrant returns (uint256 equityOut) {
        return _deployCapital();
    }

    function _deployCapital() internal returns (uint256 equityOut) {
        uint256 idle = settlementToken.balanceOf(address(this));

        if (address(adapter) == address(0)) {
            emit DeploymentSkipped(idle, "no adapter");
            return 0;
        }
        if (idle == 0 || idle < minDeployAmount) {
            emit DeploymentSkipped(idle, "below min");
            return 0;
        }

        uint256 expected;
        try adapter.quote(idle) returns (uint256 q) {
            expected = q;
        } catch {
            emit DeploymentSkipped(idle, "quote failed");
            return 0;
        }
        if (expected == 0) {
            emit DeploymentSkipped(idle, "zero quote");
            return 0;
        }

        uint256 minOut = (expected * (BPS - maxSlippageBps)) / BPS;

        settlementToken.forceApprove(address(adapter), idle);
        try adapter.purchase(idle, minOut, address(this)) returns (uint256 out) {
            equityOut = out;
        } catch {
            settlementToken.forceApprove(address(adapter), 0);
            emit DeploymentSkipped(idle, "purchase failed");
            return 0;
        }
        settlementToken.forceApprove(address(adapter), 0);

        totalSettlementDeployed += idle;
        totalEquityAcquired += equityOut;
        emit CapitalDeployed(idle, equityOut);
    }

    // ------------------------------------------------------------------- views

    /// @notice Tokenized equity currently held as backing.
    function equityBalance() public view returns (uint256) {
        if (address(adapter) == address(0)) return 0;
        return IERC20(adapter.equityToken()).balanceOf(address(this));
    }

    /// @notice Settlement received but not yet converted into equity.
    function idleSettlement() external view returns (uint256) {
        return settlementToken.balanceOf(address(this));
    }

    /// @notice Average settlement paid per whole equity share, in settlement decimals.
    /// @dev Cost basis, not mark-to-market: this contract has no price oracle, so it
    ///      reports what was paid rather than what the position is worth.
    function averageCostBasis() external view returns (uint256) {
        if (totalEquityAcquired == 0 || address(adapter) == address(0)) return 0;
        uint8 decimals = IERC20Metadata(adapter.equityToken()).decimals();
        return (totalSettlementDeployed * (10 ** decimals)) / totalEquityAcquired;
    }

    // ------------------------------------------------------------------- admin

    function setAdapter(address newAdapter) external onlyOwner {
        _setAdapter(newAdapter);
    }

    function _setAdapter(address newAdapter) internal {
        if (newAdapter == address(0)) revert ZeroAddress();
        if (IEquityAdapter(newAdapter).settlementToken() != address(settlementToken)) {
            revert AdapterAssetMismatch();
        }
        emit AdapterUpdated(address(adapter), newAdapter);
        adapter = IEquityAdapter(newAdapter);
        isReserveAsset[IEquityAdapter(newAdapter).equityToken()] = true;
    }

    function setFunder(address newFunder) external onlyOwner {
        emit FunderUpdated(funder, newFunder);
        funder = newFunder;
    }

    function setMaxSlippageBps(uint256 newBps) external onlyOwner {
        if (newBps > 1_000) revert SlippageTooHigh(newBps, 1_000);
        emit SlippageUpdated(maxSlippageBps, newBps);
        maxSlippageBps = newBps;
    }

    function setMinDeployAmount(uint256 newAmount) external onlyOwner {
        emit MinDeployUpdated(minDeployAmount, newAmount);
        minDeployAmount = newAmount;
    }

    /// @notice Recover tokens airdropped here by mistake.
    /// @dev Explicitly cannot touch the settlement asset or the equity backing. This is
    ///      the check that makes the reserve one-way; do not weaken it.
    function rescue(address asset, address to, uint256 amount) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        if (asset == address(settlementToken)) revert ReserveAssetNotRescuable(asset);
        if (isReserveAsset[asset]) revert ReserveAssetNotRescuable(asset);
        IERC20(asset).safeTransfer(to, amount);
    }
}
