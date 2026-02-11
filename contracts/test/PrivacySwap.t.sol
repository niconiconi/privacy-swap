// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console} from "forge-std/Test.sol";
import {PrivacySwap} from "../src/PrivacySwap.sol";
import {IOCash} from "../src/interfaces/IOCash.sol";
import {MockOCash} from "./mocks/MockOCash.sol";
import {MockSmartRouter} from "./mocks/MockSmartRouter.sol";
import {MockERC20} from "./mocks/MockERC20.sol";

contract PrivacySwapTest is Test {
    PrivacySwap public privacySwap;
    MockOCash public mockOCash;
    MockSmartRouter public mockRouter;
    MockERC20 public tokenA; // e.g. USDT
    MockERC20 public tokenB; // e.g. WBNB

    address public owner = makeAddr("owner");
    address public relayer = makeAddr("relayer");
    address public unauthorized = makeAddr("unauthorized");

    uint256 constant POOL_A = 1;
    uint256 constant POOL_B = 2;
    uint256 constant WITHDRAW_AMOUNT = 1000e18;
    uint256 constant RELAYER_FEE = 2e18;
    uint256 constant SWAP_AMOUNT = WITHDRAW_AMOUNT - RELAYER_FEE; // 998e18

    function setUp() public {
        // Deploy mocks
        tokenA = new MockERC20("Token A", "TKA", 18);
        tokenB = new MockERC20("Token B", "TKB", 18);
        mockOCash = new MockOCash();
        mockRouter = new MockSmartRouter();

        // Configure mock OCash pools
        mockOCash.setPoolToken(POOL_A, address(tokenA));
        mockOCash.setPoolToken(POOL_B, address(tokenB));

        // Fund MockOCash with Token A (simulates shielded pool balance)
        tokenA.mint(address(mockOCash), 10_000e18);

        // Fund MockSmartRouter with Token B (simulates liquidity)
        tokenB.mint(address(mockRouter), 10_000e18);

        // Deploy PrivacySwap
        privacySwap = new PrivacySwap(
            address(mockOCash),
            address(mockRouter),
            owner
        );

        // Authorize relayer
        vm.prank(owner);
        privacySwap.setRelayer(relayer, true);

        // Set exchange rate: 1 Token A = 1 Token B (for simplicity)
        mockRouter.setExchangeRate(1, 1);
    }

    // ─── Helpers ─────────────────────────────────────────────────────

    function _buildWithdrawInput() internal view returns (IOCash.WithdrawInput memory) {
        bytes32[] memory nullifiers = new bytes32[](1);
        nullifiers[0] = bytes32(uint256(0x1234));

        bytes32[] memory outputs = new bytes32[](2);
        outputs[0] = bytes32(uint256(0xaaaa));
        outputs[1] = bytes32(uint256(0xbbbb));

        return IOCash.WithdrawInput({
            poolId: POOL_A,
            merkleRootIndex: 0,
            arrayHashIndex: 0,
            inputNullifiers: nullifiers,
            outputs: outputs,
            proof: hex"deadbeef",
            viewerData: hex"",
            extraData: hex"",
            recipient: address(privacySwap),
            amount: WITHDRAW_AMOUNT,
            relayer: relayer,
            relayerFee: RELAYER_FEE
        });
    }

    function _buildSwapParams() internal view returns (PrivacySwap.SwapParams memory) {
        return PrivacySwap.SwapParams({
            withdrawInput: _buildWithdrawInput(),
            tokenIn: address(tokenA),
            tokenOut: address(tokenB),
            swapFee: 2500,
            amountOutMinimum: SWAP_AMOUNT - 10e18, // allow some slippage
            sqrtPriceLimitX96: 0,
            deadline: block.timestamp + 300,
            swapPath: hex"", // single-hop
            depositPoolId: POOL_B,
            depositUserPK: [uint256(0x1111), uint256(0x2222)],
            depositNonce: 42,
            depositData: hex""
        });
    }

    function _buildMultiHopSwapParams() internal view returns (PrivacySwap.SwapParams memory) {
        PrivacySwap.SwapParams memory params = _buildSwapParams();
        // Multi-hop path: tokenA -> fee(2500) -> tokenB
        params.swapPath = abi.encodePacked(
            address(tokenA),
            uint24(2500),
            address(tokenB)
        );
        return params;
    }

    // ─── Success Cases ───────────────────────────────────────────────

    function test_singleHopSwap_success() public {
        PrivacySwap.SwapParams memory params = _buildSwapParams();

        vm.prank(relayer);
        uint256 amountOut = privacySwap.executePrivacySwap(params);

        // Verify swap amount = WITHDRAW_AMOUNT - RELAYER_FEE at 1:1 rate
        assertEq(amountOut, SWAP_AMOUNT, "amountOut should equal swap amount at 1:1");

        // Verify Token A was taken from MockOCash
        // MockOCash started with 10_000e18, sent SWAP_AMOUNT to contract + RELAYER_FEE to relayer
        assertEq(
            tokenA.balanceOf(address(mockOCash)),
            10_000e18 - WITHDRAW_AMOUNT,
            "MockOCash balance should decrease by full withdrawal"
        );

        // Verify relayer received fee in Token A
        assertEq(
            tokenA.balanceOf(relayer),
            RELAYER_FEE,
            "relayer should receive relayerFee"
        );

        // Verify Token B was deposited into MockOCash
        assertEq(mockOCash.depositCount(), 1, "should have one deposit");
        MockOCash.DepositRecord memory dep = mockOCash.getDeposit(0);
        assertEq(dep.poolId, POOL_B, "deposit pool should be POOL_B");
        assertEq(dep.amount, SWAP_AMOUNT, "deposit amount should match swap output");
        assertEq(dep.userPK[0], 0x1111, "deposit PK x");
        assertEq(dep.userPK[1], 0x2222, "deposit PK y");
        assertEq(dep.nonce, 42, "deposit nonce");

        // Verify no tokens stuck in PrivacySwap contract
        assertEq(tokenA.balanceOf(address(privacySwap)), 0, "no Token A left in contract");
        assertEq(tokenB.balanceOf(address(privacySwap)), 0, "no Token B left in contract");
    }

    function test_multiHopSwap_success() public {
        mockRouter.setMultiHopOutputToken(address(tokenB));
        PrivacySwap.SwapParams memory params = _buildMultiHopSwapParams();

        vm.prank(relayer);
        uint256 amountOut = privacySwap.executePrivacySwap(params);

        assertEq(amountOut, SWAP_AMOUNT, "multi-hop output");
        assertEq(mockOCash.depositCount(), 1, "one deposit");
    }

    function test_swapWithExchangeRate() public {
        // 1 Token A = 2 Token B
        mockRouter.setExchangeRate(2, 1);
        tokenB.mint(address(mockRouter), 10_000e18); // fund extra

        PrivacySwap.SwapParams memory params = _buildSwapParams();
        params.amountOutMinimum = SWAP_AMOUNT * 2 - 10e18;

        vm.prank(relayer);
        uint256 amountOut = privacySwap.executePrivacySwap(params);

        assertEq(amountOut, SWAP_AMOUNT * 2, "2x exchange rate");

        MockOCash.DepositRecord memory dep = mockOCash.getDeposit(0);
        assertEq(dep.amount, SWAP_AMOUNT * 2, "deposited doubled amount");
    }

    function test_emitsEvent() public {
        PrivacySwap.SwapParams memory params = _buildSwapParams();

        vm.expectEmit(true, true, false, true);
        emit PrivacySwap.PrivacySwapExecuted(
            POOL_A,
            POOL_B,
            address(tokenA),
            address(tokenB),
            SWAP_AMOUNT,
            SWAP_AMOUNT
        );

        vm.prank(relayer);
        privacySwap.executePrivacySwap(params);
    }

    // ─── Access Control ──────────────────────────────────────────────

    function test_revert_unauthorizedRelayer() public {
        PrivacySwap.SwapParams memory params = _buildSwapParams();

        vm.expectRevert(PrivacySwap.UnauthorizedRelayer.selector);
        vm.prank(unauthorized);
        privacySwap.executePrivacySwap(params);
    }

    function test_setRelayer_onlyOwner() public {
        vm.expectRevert();
        vm.prank(unauthorized);
        privacySwap.setRelayer(unauthorized, true);
    }

    function test_setRelayer_works() public {
        address newRelayer = makeAddr("newRelayer");

        vm.prank(owner);
        privacySwap.setRelayer(newRelayer, true);
        assertTrue(privacySwap.authorizedRelayers(newRelayer));

        vm.prank(owner);
        privacySwap.setRelayer(newRelayer, false);
        assertFalse(privacySwap.authorizedRelayers(newRelayer));
    }

    // ─── Validation ──────────────────────────────────────────────────

    function test_revert_deadlineExpired() public {
        PrivacySwap.SwapParams memory params = _buildSwapParams();
        params.deadline = block.timestamp - 1; // already expired

        vm.expectRevert(PrivacySwap.DeadlineExpired.selector);
        vm.prank(relayer);
        privacySwap.executePrivacySwap(params);
    }

    function test_revert_invalidRecipient() public {
        PrivacySwap.SwapParams memory params = _buildSwapParams();
        params.withdrawInput.recipient = address(0xdead); // wrong recipient

        vm.expectRevert(PrivacySwap.InvalidRecipient.selector);
        vm.prank(relayer);
        privacySwap.executePrivacySwap(params);
    }

    function test_revert_zeroAmount() public {
        PrivacySwap.SwapParams memory params = _buildSwapParams();
        params.withdrawInput.amount = 0;

        vm.expectRevert(PrivacySwap.ZeroAmount.selector);
        vm.prank(relayer);
        privacySwap.executePrivacySwap(params);
    }

    // ─── Atomicity ───────────────────────────────────────────────────

    function test_atomicity_withdrawFails_noStateChange() public {
        mockOCash.setShouldRevertWithdraw(true);
        PrivacySwap.SwapParams memory params = _buildSwapParams();

        vm.expectRevert("MockOCash: withdraw reverted");
        vm.prank(relayer);
        privacySwap.executePrivacySwap(params);

        // No state change
        assertEq(tokenA.balanceOf(address(mockOCash)), 10_000e18);
        assertEq(tokenA.balanceOf(relayer), 0);
        assertEq(mockOCash.depositCount(), 0);
    }

    function test_atomicity_swapFails_noStateChange() public {
        mockRouter.setShouldRevert(true);
        PrivacySwap.SwapParams memory params = _buildSwapParams();

        vm.expectRevert("MockSmartRouter: swap reverted");
        vm.prank(relayer);
        privacySwap.executePrivacySwap(params);

        // OCash balance unchanged (withdraw was reverted atomically)
        assertEq(tokenA.balanceOf(address(mockOCash)), 10_000e18);
        assertEq(mockOCash.depositCount(), 0);
    }

    function test_atomicity_depositFails_noStateChange() public {
        mockOCash.setShouldRevertDeposit(true);
        PrivacySwap.SwapParams memory params = _buildSwapParams();

        vm.expectRevert("MockOCash: deposit reverted");
        vm.prank(relayer);
        privacySwap.executePrivacySwap(params);

        // Everything rolled back
        assertEq(tokenA.balanceOf(address(mockOCash)), 10_000e18);
        assertEq(tokenA.balanceOf(relayer), 0);
        assertEq(mockOCash.depositCount(), 0);
    }

    function test_slippage_revert() public {
        // Exchange rate: 1 Token A = 0.5 Token B
        mockRouter.setExchangeRate(1, 2);
        PrivacySwap.SwapParams memory params = _buildSwapParams();
        // amountOutMinimum is SWAP_AMOUNT - 10e18 = ~988e18, but output will be ~499e18
        params.amountOutMinimum = SWAP_AMOUNT;

        vm.expectRevert("MockSmartRouter: insufficient output");
        vm.prank(relayer);
        privacySwap.executePrivacySwap(params);
    }

    // ─── Rescue Tokens ───────────────────────────────────────────────

    function test_rescueTokens() public {
        // Accidentally send tokens to the contract
        tokenA.mint(address(privacySwap), 100e18);

        vm.prank(owner);
        privacySwap.rescueTokens(address(tokenA), 100e18, owner);

        assertEq(tokenA.balanceOf(owner), 100e18);
        assertEq(tokenA.balanceOf(address(privacySwap)), 0);
    }

    function test_rescueTokens_onlyOwner() public {
        tokenA.mint(address(privacySwap), 100e18);

        vm.expectRevert();
        vm.prank(unauthorized);
        privacySwap.rescueTokens(address(tokenA), 100e18, unauthorized);
    }
}
