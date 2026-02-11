// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IOCash} from "../../src/interfaces/IOCash.sol";

/// @title MockOCash — Simulates OCash withdraw and deposit for testing.
/// @dev   withdraw: transfers (amount - relayerFee) of the pool token to recipient,
///                  and relayerFee to the relayer address.
///        deposit:  transfers amount of the pool token from msg.sender to this contract.
contract MockOCash is IOCash {
    using SafeERC20 for IERC20;

    // poolId → ERC-20 token address
    mapping(uint256 => address) public poolTokens;

    // Track deposits for assertions
    struct DepositRecord {
        uint256 poolId;
        uint256 amount;
        uint256[2] userPK;
        uint256 nonce;
    }
    DepositRecord[] public deposits;

    bool public shouldRevertWithdraw;
    bool public shouldRevertDeposit;

    function setPoolToken(uint256 poolId, address token) external {
        poolTokens[poolId] = token;
    }

    function setShouldRevertWithdraw(bool val) external {
        shouldRevertWithdraw = val;
    }

    function setShouldRevertDeposit(bool val) external {
        shouldRevertDeposit = val;
    }

    function getDeposit(uint256 index) external view returns (DepositRecord memory) {
        return deposits[index];
    }

    function depositCount() external view returns (uint256) {
        return deposits.length;
    }

    /// @notice Simulates OCash withdraw. Sends tokens from this contract's
    ///         balance to recipient and relayer.
    function withdraw(WithdrawInput calldata input) external payable override {
        require(!shouldRevertWithdraw, "MockOCash: withdraw reverted");

        address token = poolTokens[input.poolId];
        require(token != address(0), "MockOCash: unknown pool");

        uint256 recipientAmount = input.amount - input.relayerFee;

        // Send tokens to recipient (PrivacySwap contract)
        IERC20(token).safeTransfer(input.recipient, recipientAmount);

        // Send relayer fee
        if (input.relayerFee > 0 && input.relayer != address(0)) {
            IERC20(token).safeTransfer(input.relayer, input.relayerFee);
        }
    }

    /// @notice Simulates OCash deposit. Pulls tokens from msg.sender.
    function deposit(
        uint256 poolId,
        uint256 amount,
        uint256[2] calldata userPK,
        uint256 nonce,
        bytes calldata /* data */
    ) external payable override {
        require(!shouldRevertDeposit, "MockOCash: deposit reverted");

        address token = poolTokens[poolId];
        require(token != address(0), "MockOCash: unknown pool");

        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);

        deposits.push(DepositRecord({
            poolId: poolId,
            amount: amount,
            userPK: userPK,
            nonce: nonce
        }));
    }
}
