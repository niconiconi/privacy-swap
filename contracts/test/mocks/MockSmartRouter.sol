// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ISmartRouter} from "../../src/interfaces/ISmartRouter.sol";

/// @title MockSmartRouter — Simulates PancakeSwap SmartRouter for testing.
/// @dev   Swaps at a fixed exchange rate. Pulls tokenIn from caller, mints tokenOut.
contract MockSmartRouter is ISmartRouter {
    using SafeERC20 for IERC20;

    // Fixed output for testing: amountOut = amountIn * exchangeRateNum / exchangeRateDen
    uint256 public exchangeRateNum = 1;
    uint256 public exchangeRateDen = 1;

    // Output token address for multi-hop (since path is encoded)
    address public multiHopOutputToken;

    bool public shouldRevert;

    function setExchangeRate(uint256 num, uint256 den) external {
        exchangeRateNum = num;
        exchangeRateDen = den;
    }

    function setMultiHopOutputToken(address token) external {
        multiHopOutputToken = token;
    }

    function setShouldRevert(bool val) external {
        shouldRevert = val;
    }

    function exactInputSingle(ExactInputSingleParams calldata params)
        external
        payable
        override
        returns (uint256 amountOut)
    {
        require(!shouldRevert, "MockSmartRouter: swap reverted");

        // Pull tokenIn from caller
        IERC20(params.tokenIn).safeTransferFrom(
            msg.sender,
            address(this),
            params.amountIn
        );

        // Calculate output at the fixed rate
        amountOut = params.amountIn * exchangeRateNum / exchangeRateDen;

        require(
            amountOut >= params.amountOutMinimum,
            "MockSmartRouter: insufficient output"
        );

        // Transfer tokenOut to recipient
        // (MockERC20 must be pre-funded or this contract must have balance)
        IERC20(params.tokenOut).safeTransfer(params.recipient, amountOut);
    }

    function exactInput(ExactInputParams calldata params)
        external
        payable
        override
        returns (uint256 amountOut)
    {
        require(!shouldRevert, "MockSmartRouter: swap reverted");

        // Decode first token from path (first 20 bytes)
        require(params.path.length >= 20, "MockSmartRouter: path too short");
        address tokenIn;
        bytes calldata path = params.path;
        assembly {
            tokenIn := shr(96, calldataload(path.offset))
        }

        // Pull tokenIn from caller
        IERC20(tokenIn).safeTransferFrom(
            msg.sender,
            address(this),
            params.amountIn
        );

        // Calculate output
        amountOut = params.amountIn * exchangeRateNum / exchangeRateDen;

        require(
            amountOut >= params.amountOutMinimum,
            "MockSmartRouter: insufficient output"
        );

        // Transfer output token to recipient
        address outToken = multiHopOutputToken;
        require(outToken != address(0), "MockSmartRouter: set multiHopOutputToken");
        IERC20(outToken).safeTransfer(params.recipient, amountOut);
    }

    function multicall(uint256 /* deadline */, bytes[] calldata data)
        external
        payable
        override
        returns (bytes[] memory results)
    {
        results = new bytes[](data.length);
        for (uint256 i = 0; i < data.length; i++) {
            (bool success, bytes memory result) = address(this).delegatecall(data[i]);
            require(success, "MockSmartRouter: multicall failed");
            results[i] = result;
        }
    }
}
