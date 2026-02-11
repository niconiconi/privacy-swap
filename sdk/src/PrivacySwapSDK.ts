import {
  encodeFunctionData,
  type PublicClient,
  type Address,
  type Hex,
} from "viem";
import { privacySwapAbi } from "./abi/PrivacySwap.js";
import { getQuote } from "./quote.js";
import type {
  PrivacySwapConfig,
  QuoteParams,
  PrivacySwapQuote,
  PrepareParams,
  PrivacySwapPrepared,
  SwapParamsEncoded,
  WithdrawInputEncoded,
  BuiltTransaction,
  RelayerSubmitResponse,
  RelayerJobStatus,
} from "./types.js";

const DEFAULT_GAS_LIMIT = 700_000n;
const DEADLINE_SECONDS = 300; // 5 minutes

/**
 * Privacy Swap SDK — Orchestrates OCash ZK withdrawal + PancakeSwap swap + OCash deposit.
 *
 * Usage:
 * ```ts
 * const sdk = new PrivacySwapSDK(ocashSdk, config, publicClient);
 * const quote = await sdk.getQuote({ ... });
 * const prepared = await sdk.prepare({ quote, ownerKeyPair, ... });
 *
 * // Option A: Build tx calldata (caller submits)
 * const tx = sdk.buildTransaction(prepared);
 *
 * // Option B: Submit via relayer
 * const result = await sdk.submit(prepared);
 * const txHash = await result.txHash;
 * ```
 */
export class PrivacySwapSDK {
  private ocashSdk: any;
  private config: PrivacySwapConfig;
  private publicClient: PublicClient;

  constructor(
    ocashSdk: any,
    config: PrivacySwapConfig,
    publicClient: PublicClient
  ) {
    this.ocashSdk = ocashSdk;
    this.config = config;
    this.publicClient = publicClient;
  }

  // ─── Step 1: Quote ──────────────────────────────────────────────

  /**
   * Get a swap quote from PancakeSwap. No on-chain footprint.
   */
  async getQuote(params: QuoteParams): Promise<PrivacySwapQuote> {
    return getQuote(this.publicClient, this.ocashSdk, params);
  }

  // ─── Step 2: Prepare ───────────────────────────────────────────

  /**
   * Prepare the privacy swap transaction:
   * - Generate ZK proof for OCash withdrawal (recipient = PrivacySwap contract)
   * - Build deposit parameters (BabyJubjub PK, nonce)
   * - Bundle everything into SwapParams
   *
   * This step takes 10-30 seconds due to ZK proof generation.
   */
  async prepare(params: PrepareParams): Promise<PrivacySwapPrepared> {
    const {
      chainId,
      tokenInAssetId,
      tokenOutAssetId,
      quote,
      ownerKeyPair,
      depositSeed,
      depositNonce: depositNonceStr,
      relayerAddress,
      relayerFee,
    } = params;

    // --- Generate ZK withdrawal proof ---
    // recipient = PrivacySwap contract address (not user EOA)
    const withdrawPrepared = await this.ocashSdk.ops.prepareWithdraw({
      chainId,
      assetId: tokenInAssetId,
      amount: quote.amountIn,
      recipient: this.config.privacySwapContract,
      ownerKeyPair,
      publicClient: this.publicClient,
    });

    // Extract the WithdrawInput from the prepared result
    const withdrawInput = this.extractWithdrawInput(
      withdrawPrepared,
      relayerAddress,
      relayerFee
    );

    // --- Prepare deposit parameters ---
    // Use a fresh key for the deposit if depositSeed is provided (recommended for privacy)
    const depositKeyPair = depositSeed
      ? this.ocashSdk.keys.deriveKeyPair(depositSeed, depositNonceStr ?? "0")
      : ownerKeyPair;

    const depositPK: [bigint, bigint] = depositKeyPair.user_pk.user_address;
    const depositNonce = BigInt(Date.now());

    // Resolve deposit pool ID
    const depositPoolId = await this.resolvePoolId(chainId, tokenOutAssetId);

    const deadline = BigInt(Math.floor(Date.now() / 1000) + DEADLINE_SECONDS);

    const swapParams: SwapParamsEncoded = {
      withdrawInput,
      tokenIn: quote.tokenIn,
      tokenOut: quote.tokenOut,
      swapFee: quote.swapFee,
      amountOutMinimum: quote.amountOutMinimum,
      sqrtPriceLimitX96: 0n,
      deadline,
      swapPath: quote.swapPath,
      depositPoolId,
      depositUserPK: depositPK,
      depositNonce,
      depositData: "0x",
    };

    return {
      chainId,
      quote,
      withdrawInput,
      swapParams,
    };
  }

  // ─── Step 3a: Build Transaction ────────────────────────────────

  /**
   * Build the transaction calldata without submitting.
   * Returns { to, data, value, gasLimit } that can be sent via any transport.
   */
  buildTransaction(prepared: PrivacySwapPrepared): BuiltTransaction {
    const data = encodeFunctionData({
      abi: privacySwapAbi,
      functionName: "executePrivacySwap",
      args: [prepared.swapParams],
    });

    return {
      to: this.config.privacySwapContract,
      data,
      value: 0n,
      gasLimit: DEFAULT_GAS_LIMIT,
    };
  }

  // ─── Step 3b: Submit via Relayer ───────────────────────────────

  /**
   * Submit the prepared transaction to the relayer service.
   * Returns promises for the transaction hash and receipt.
   */
  async submit(prepared: PrivacySwapPrepared): Promise<{
    txHash: Promise<Hex>;
    receipt: Promise<any>;
  }> {
    if (!this.config.relayerUrl) {
      throw new Error(
        "relayerUrl not configured. Use buildTransaction() to get calldata, or set relayerUrl in config."
      );
    }

    const tx = this.buildTransaction(prepared);

    const response = await fetch(`${this.config.relayerUrl}/privacy-swap`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        chainId: prepared.chainId,
        to: tx.to,
        data: tx.data,
        gasLimit: tx.gasLimit.toString(),
      }),
    });

    if (!response.ok) {
      const body = await response.text();
      throw new Error(`Relayer error ${response.status}: ${body}`);
    }

    const { jobId } = (await response.json()) as RelayerSubmitResponse;

    const txHash = this.pollRelayerJob(jobId).then((status) => {
      if (status.status === "failed") {
        throw new Error(`Relayer job failed: ${status.error}`);
      }
      return status.txHash!;
    });

    const receipt = txHash.then((hash) =>
      this.publicClient.waitForTransactionReceipt({ hash })
    );

    return { txHash, receipt };
  }

  // ─── Private Helpers ───────────────────────────────────────────

  /**
   * Extract WithdrawInput fields from OCash prepareWithdraw result.
   * The exact structure depends on the OCash SDK version.
   */
  private extractWithdrawInput(
    prepared: any,
    relayerAddress: Address,
    relayerFee: bigint
  ): WithdrawInputEncoded {
    // The OCash SDK's prepareWithdraw returns a relayer request body
    // with the withdraw calldata. Extract the struct fields.
    const body = prepared.relayerRequest?.body ?? prepared;

    return {
      poolId: BigInt(body.poolId ?? 0),
      merkleRootIndex: BigInt(body.merkleRootIndex ?? 0),
      arrayHashIndex: BigInt(body.arrayHashIndex ?? 0),
      inputNullifiers: body.inputNullifiers ?? [],
      outputs: body.outputs ?? [],
      proof: body.proof ?? "0x",
      viewerData: body.viewerData ?? "0x",
      extraData: body.extraData ?? "0x",
      recipient: this.config.privacySwapContract,
      amount: BigInt(body.amount ?? 0),
      relayer: relayerAddress,
      relayerFee,
    };
  }

  /**
   * Resolve an OCash asset ID to its pool ID.
   * For now, uses a simple mapping; in production this would
   * query the OCash contract.
   */
  private async resolvePoolId(
    chainId: number,
    assetId: string
  ): Promise<bigint> {
    // OCash pool IDs are typically sequential and mapped to token configs.
    // The SDK's assets module can provide this mapping.
    const tokens = await this.ocashSdk.assets.getTokens(chainId);
    const idx = tokens.findIndex((t: any) => t.id === assetId);
    if (idx === -1) {
      throw new Error(`Unknown asset ID: ${assetId}`);
    }
    return BigInt(idx);
  }

  /**
   * Poll relayer for job completion.
   */
  private async pollRelayerJob(jobId: string): Promise<RelayerJobStatus> {
    const url = `${this.config.relayerUrl}/privacy-swap/${jobId}`;
    const maxAttempts = 60;
    const intervalMs = 3000;

    for (let i = 0; i < maxAttempts; i++) {
      const response = await fetch(url);
      if (!response.ok) {
        throw new Error(`Relayer poll error: ${response.status}`);
      }

      const status = (await response.json()) as RelayerJobStatus;

      if (status.status === "confirmed" || status.status === "failed") {
        return status;
      }

      await new Promise((resolve) => setTimeout(resolve, intervalMs));
    }

    throw new Error(`Relayer job ${jobId} timed out after ${maxAttempts * intervalMs / 1000}s`);
  }
}
