// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title IOCash — Minimal interface for OCash contract (withdraw + deposit)
/// @dev Derived from OCash App_ABI. See: https://github.com/PolyhedraZK/ocash-sdk
interface IOCash {
    struct WithdrawInput {
        uint256 poolId;
        uint256 merkleRootIndex;
        uint256 arrayHashIndex;
        bytes32[] inputNullifiers;
        bytes32[] outputs;
        bytes proof;
        bytes viewerData;
        bytes extraData;
        address recipient;
        uint256 amount;
        address relayer;
        uint256 relayerFee;
    }

    /// @notice Withdraw shielded tokens to an EVM address using a ZK proof.
    ///         The contract sends (amount - relayerFee) to `recipient`
    ///         and `relayerFee` to `relayer`.
    function withdraw(WithdrawInput calldata input) external payable;

    /// @notice Deposit ERC-20 tokens into the privacy pool.
    /// @param poolId   The pool to deposit into
    /// @param amount   Amount of tokens to deposit (must be pre-approved)
    /// @param userPK   BabyJubjub public key [x, y] of the deposit owner
    /// @param nonce    Unique nonce for the commitment
    /// @param data     Additional data (can be empty)
    function deposit(
        uint256 poolId,
        uint256 amount,
        uint256[2] calldata userPK,
        uint256 nonce,
        bytes calldata data
    ) external payable;
}
