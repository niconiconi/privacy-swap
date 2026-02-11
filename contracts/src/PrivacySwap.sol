// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

import {IOCash} from "./interfaces/IOCash.sol";
import {ISmartRouter} from "./interfaces/ISmartRouter.sol";

/// @title PrivacySwap — Atomic privacy-preserving token swap
/// @notice Combines OCash (ZK privacy pool) with PancakeSwap V3 in a single
///         atomic transaction: withdraw → swap → deposit. The user's EOA never
///         appears on-chain; a relayer submits the transaction.
/// @dev    The ZK proof in WithdrawInput binds the recipient to this contract
///         address, so the relayer cannot redirect withdrawn tokens.
contract PrivacySwap is ReentrancyGuard, Ownable {
    using SafeERC20 for IERC20;

    // ─── Immutables ──────────────────────────────────────────────────

    IOCash public immutable ocash;
    ISmartRouter public immutable smartRouter;

    // ─── State ───────────────────────────────────────────────────────

    mapping(address => bool) public authorizedRelayers;

    // ─── Structs ─────────────────────────────────────────────────────

    /// @param withdrawInput  Full OCash WithdrawInput (includes ZK proof,
    ///                       nullifiers, recipient=address(this), relayer, relayerFee)
    /// @param tokenIn        ERC-20 address of the token being withdrawn (Token A)
    /// @param tokenOut       ERC-20 address of the desired output token (Token B)
    /// @param swapFee        PancakeSwap fee tier (100/500/2500/10000)
    /// @param amountOutMinimum  Minimum acceptable output (slippage protection)
    /// @param sqrtPriceLimitX96 Price limit for the swap (0 = no limit)
    /// @param deadline       Timestamp after which the transaction reverts
    /// @param swapPath       Multi-hop path (non-empty → exactInput; empty → exactInputSingle)
    /// @param depositPoolId  OCash pool ID for the output token
    /// @param depositUserPK  BabyJubjub public key [x, y] to receive the deposit
    /// @param depositNonce   Unique nonce for the deposit commitment
    /// @param depositData    Additional deposit data (can be empty)
    struct SwapParams {
        IOCash.WithdrawInput withdrawInput;
        address tokenIn;
        address tokenOut;
        uint24 swapFee;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
        uint256 deadline;
        bytes swapPath;
        uint256 depositPoolId;
        uint256[2] depositUserPK;
        uint256 depositNonce;
        bytes depositData;
    }

    // ─── Events ──────────────────────────────────────────────────────

    event PrivacySwapExecuted(
        uint256 indexed withdrawPoolId,
        uint256 indexed depositPoolId,
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 amountOut
    );

    event RelayerUpdated(address indexed relayer, bool authorized);

    // ─── Errors ──────────────────────────────────────────────────────

    error UnauthorizedRelayer();
    error DeadlineExpired();
    error InvalidRecipient();
    error ZeroAmount();

    // ─── Constructor ─────────────────────────────────────────────────

    constructor(
        address _ocash,
        address _smartRouter,
        address _owner
    ) Ownable(_owner) {
        ocash = IOCash(_ocash);
        smartRouter = ISmartRouter(_smartRouter);
    }

    // ─── Modifiers ───────────────────────────────────────────────────

    modifier onlyAuthorizedRelayer() {
        if (!authorizedRelayers[msg.sender]) revert UnauthorizedRelayer();
        _;
    }

    // ─── Core ────────────────────────────────────────────────────────

    /// @notice Execute an atomic privacy swap: withdraw → swap → deposit.
    /// @dev    All three steps happen in a single transaction. If any step
    ///         reverts, the entire transaction reverts (atomicity).
    /// @param params The full swap parameters (see SwapParams struct)
    /// @return amountOut The amount of tokenOut deposited into OCash
    function executePrivacySwap(SwapParams calldata params)
        external
        nonReentrant
        onlyAuthorizedRelayer
        returns (uint256 amountOut)
    {
        // ── Checks ──────────────────────────────────────────────────
        if (block.timestamp > params.deadline) revert DeadlineExpired();
        if (params.withdrawInput.recipient != address(this)) {
            revert InvalidRecipient();
        }
        if (params.withdrawInput.amount == 0) revert ZeroAmount();

        // ── Step 1: Withdraw Token A from OCash pool ────────────────
        // OCash contract verifies the ZK proof, nullifies spent UTXOs,
        // sends (amount - relayerFee) to this contract,
        // and sends relayerFee to the relayer address.
        ocash.withdraw(params.withdrawInput);

        // Actual tokens received by this contract
        uint256 swapAmountIn = params.withdrawInput.amount
            - params.withdrawInput.relayerFee;

        // ── Step 2: Swap on PancakeSwap ─────────────────────────────
        IERC20(params.tokenIn).forceApprove(
            address(smartRouter),
            swapAmountIn
        );

        if (params.swapPath.length > 0) {
            // Multi-hop swap via exactInput
            amountOut = smartRouter.exactInput(
                ISmartRouter.ExactInputParams({
                    path: params.swapPath,
                    recipient: address(this),
                    amountIn: swapAmountIn,
                    amountOutMinimum: params.amountOutMinimum
                })
            );
        } else {
            // Single-hop swap via exactInputSingle
            amountOut = smartRouter.exactInputSingle(
                ISmartRouter.ExactInputSingleParams({
                    tokenIn: params.tokenIn,
                    tokenOut: params.tokenOut,
                    fee: params.swapFee,
                    recipient: address(this),
                    amountIn: swapAmountIn,
                    amountOutMinimum: params.amountOutMinimum,
                    sqrtPriceLimitX96: params.sqrtPriceLimitX96
                })
            );
        }

        // ── Step 3: Deposit Token B into OCash pool ─────────────────
        IERC20(params.tokenOut).forceApprove(address(ocash), amountOut);

        ocash.deposit(
            params.depositPoolId,
            amountOut,
            params.depositUserPK,
            params.depositNonce,
            params.depositData
        );

        emit PrivacySwapExecuted(
            params.withdrawInput.poolId,
            params.depositPoolId,
            params.tokenIn,
            params.tokenOut,
            swapAmountIn,
            amountOut
        );
    }

    // ─── Admin ───────────────────────────────────────────────────────

    /// @notice Authorize or deauthorize a relayer address.
    function setRelayer(address relayer, bool authorized) external onlyOwner {
        authorizedRelayers[relayer] = authorized;
        emit RelayerUpdated(relayer, authorized);
    }

    /// @notice Recover tokens accidentally sent to this contract.
    function rescueTokens(
        address token,
        uint256 amount,
        address to
    ) external onlyOwner {
        IERC20(token).safeTransfer(to, amount);
    }
}
