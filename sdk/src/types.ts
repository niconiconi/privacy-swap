import type { Address, Hex } from "viem";

// ─── Configuration ──────────────────────────────────────────────────

export interface PrivacySwapConfig {
  /** PrivacySwap contract address on the target chain */
  privacySwapContract: Address;
  /** PancakeSwap SmartRouter address */
  smartRouterAddress: Address;
  /** Relayer endpoint URL (required for submit(), not for buildTransaction()) */
  relayerUrl?: string;
}

// ─── Quote ──────────────────────────────────────────────────────────

export interface QuoteParams {
  chainId: number;
  /** OCash asset ID for the token to sell */
  tokenInAssetId: string;
  /** OCash asset ID for the token to buy */
  tokenOutAssetId: string;
  /** Amount of tokenIn to swap (in smallest unit) */
  amountIn: bigint;
  /** Slippage tolerance in basis points (e.g. 50 = 0.5%) */
  slippageBps: number;
}

export interface PrivacySwapQuote {
  tokenIn: Address;
  tokenOut: Address;
  amountIn: bigint;
  /** Expected output amount (before slippage) */
  amountOut: bigint;
  /** Minimum acceptable output (after slippage) */
  amountOutMinimum: bigint;
  /** PancakeSwap fee tier used */
  swapFee: number;
  /** Encoded swap path (empty for single-hop, non-empty for multi-hop) */
  swapPath: Hex;
  /** Estimated price impact as a fraction (e.g. 0.003 = 0.3%) */
  priceImpact: number;
  /** Route details */
  route: SwapRoute;
}

export interface SwapRoute {
  path: Address[];
  fees: number[];
}

// ─── Prepare ────────────────────────────────────────────────────────

export interface PrepareParams {
  chainId: number;
  tokenInAssetId: string;
  tokenOutAssetId: string;
  quote: PrivacySwapQuote;
  /** OCash key pair from sdk.keys.deriveKeyPair(seed, nonce) */
  ownerKeyPair: KeyPair;
  /** Optional: use a different seed for the deposit (privacy improvement) */
  depositSeed?: string;
  depositNonce?: string;
  /** Relayer address that will submit the transaction */
  relayerAddress: Address;
  /** Relayer fee in tokenIn amount */
  relayerFee: bigint;
}

export interface KeyPair {
  user_sk: { address_sk: bigint };
  user_pk: { user_address: [bigint, bigint] };
}

export interface WithdrawInputEncoded {
  poolId: bigint;
  merkleRootIndex: bigint;
  arrayHashIndex: bigint;
  inputNullifiers: Hex[];
  outputs: Hex[];
  proof: Hex;
  viewerData: Hex;
  extraData: Hex;
  recipient: Address;
  amount: bigint;
  relayer: Address;
  relayerFee: bigint;
}

export interface PrivacySwapPrepared {
  chainId: number;
  quote: PrivacySwapQuote;
  withdrawInput: WithdrawInputEncoded;
  swapParams: SwapParamsEncoded;
}

export interface SwapParamsEncoded {
  withdrawInput: WithdrawInputEncoded;
  tokenIn: Address;
  tokenOut: Address;
  swapFee: number;
  amountOutMinimum: bigint;
  sqrtPriceLimitX96: bigint;
  deadline: bigint;
  swapPath: Hex;
  depositPoolId: bigint;
  depositUserPK: [bigint, bigint];
  depositNonce: bigint;
  depositData: Hex;
}

// ─── Transaction ────────────────────────────────────────────────────

export interface BuiltTransaction {
  /** PrivacySwap contract address */
  to: Address;
  /** ABI-encoded executePrivacySwap calldata */
  data: Hex;
  /** Always 0n (not payable) */
  value: bigint;
  /** Suggested gas limit */
  gasLimit: bigint;
}

// ─── Submit ─────────────────────────────────────────────────────────

export interface RelayerSubmitResponse {
  jobId: string;
}

export interface RelayerJobStatus {
  status: "pending" | "submitted" | "confirmed" | "failed";
  txHash?: Hex;
  error?: string;
}
