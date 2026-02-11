// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title ISmartRouter — PancakeSwap V3 SmartRouter swap interface
/// @dev Derived from IV3SwapRouter.sol. No deadline in structs — use multicall(deadline, data) wrapper.
///      See: https://github.com/pancakeswap/pancake-v3-contracts
interface ISmartRouter {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }

    function exactInputSingle(ExactInputSingleParams calldata params)
        external
        payable
        returns (uint256 amountOut);

    struct ExactInputParams {
        bytes path; // abi.encodePacked(tokenA, fee, tokenB, fee, tokenC)
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
    }

    function exactInput(ExactInputParams calldata params)
        external
        payable
        returns (uint256 amountOut);

    /// @notice Wraps swap calls with a deadline check.
    function multicall(uint256 deadline, bytes[] calldata data)
        external
        payable
        returns (bytes[] memory results);
}
