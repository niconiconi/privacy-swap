import type { PublicClient, Address } from "viem";
import type { QuoteParams, PrivacySwapQuote, SwapRoute } from "./types.js";

/**
 * Fetch a swap quote from PancakeSwap via SmartRouter.
 *
 * Uses SmartRouter.getBestTrade to find the optimal route across
 * V2 + V3 + StableSwap pools, then applies slippage tolerance.
 *
 * @remarks
 * - Sets maxSplits: 0 to avoid split routes (better for privacy —
 *   a single path is harder to correlate than multiple legs)
 * - Uses maxHops: 2 for reasonable route depth
 * - Calls QuoterV2 via eth_call (no on-chain footprint)
 */
export async function getQuote(
  publicClient: PublicClient,
  ocashSdk: any, // OCash SDK instance (typed as any to avoid hard dep)
  params: QuoteParams
): Promise<PrivacySwapQuote> {
  // Dynamically import PancakeSwap SDK to keep them as peer deps
  const { SmartRouter, SwapRouter } = await import("@pancakeswap/smart-router");
  const { Token, CurrencyAmount, TradeType, Percent } = await import(
    "@pancakeswap/sdk"
  );

  // Resolve OCash asset IDs to ERC-20 token metadata
  const tokens = await ocashSdk.assets.getTokens(params.chainId);
  const tokenInMeta = tokens.find(
    (t: any) => t.id === params.tokenInAssetId
  );
  const tokenOutMeta = tokens.find(
    (t: any) => t.id === params.tokenOutAssetId
  );

  if (!tokenInMeta || !tokenOutMeta) {
    throw new Error(
      `Token not found in OCash registry: ${params.tokenInAssetId} or ${params.tokenOutAssetId}`
    );
  }

  const tokenIn = new Token(
    params.chainId,
    tokenInMeta.wrappedErc20 as Address,
    tokenInMeta.decimals,
    tokenInMeta.symbol
  );
  const tokenOut = new Token(
    params.chainId,
    tokenOutMeta.wrappedErc20 as Address,
    tokenOutMeta.decimals,
    tokenOutMeta.symbol
  );

  // Discover candidate pools
  const [v2Pools, v3Pools] = await Promise.all([
    SmartRouter.getV2CandidatePools({
      onChainProvider: () => publicClient as any,
      currencyA: tokenIn,
      currencyB: tokenOut,
    }),
    SmartRouter.getV3CandidatePools({
      onChainProvider: () => publicClient as any,
      currencyA: tokenIn,
      currencyB: tokenOut,
      subgraphFallback: false,
    }),
  ]);

  const quoteProvider = SmartRouter.createQuoteProvider({
    onChainProvider: () => publicClient as any,
  });

  const amount = CurrencyAmount.fromRawAmount(tokenIn, params.amountIn);

  // Find best trade — no splits for privacy
  const trade = await SmartRouter.getBestTrade(
    amount,
    tokenOut,
    TradeType.EXACT_INPUT,
    {
      gasPriceWei: () => publicClient.getGasPrice(),
      maxHops: 2,
      maxSplits: 0,
      poolProvider: SmartRouter.createStaticPoolProvider([
        ...v2Pools,
        ...v3Pools,
      ]),
      quoteProvider,
      quoterOptimization: true,
    }
  );

  if (!trade) {
    throw new Error("No viable swap route found on PancakeSwap");
  }

  const slippage = new Percent(params.slippageBps, 10000);
  const minimumOut = trade.minimumAmountOut(slippage);

  // Build swap path and route info
  const routeInfo = extractRoute(trade);

  // Encode path for multi-hop (empty for single-hop)
  const swapPath = routeInfo.fees.length > 1
    ? encodeMultiHopPath(routeInfo.path, routeInfo.fees)
    : ("0x" as `0x${string}`);

  return {
    tokenIn: tokenInMeta.wrappedErc20 as Address,
    tokenOut: tokenOutMeta.wrappedErc20 as Address,
    amountIn: params.amountIn,
    amountOut: BigInt(trade.outputAmount.quotient.toString()),
    amountOutMinimum: BigInt(minimumOut.quotient.toString()),
    swapFee: routeInfo.fees[0] ?? 2500,
    swapPath,
    priceImpact: Number(trade.priceImpact.toFixed(6)),
    route: routeInfo,
  };
}

/** Extract route path and fees from a SmartRouter trade */
function extractRoute(trade: any): SwapRoute {
  const path: Address[] = [];
  const fees: number[] = [];

  for (const route of trade.routes) {
    for (const pool of route.pools) {
      if (path.length === 0) {
        path.push(route.input?.wrapped?.address ?? route.inputAmount.currency.wrapped.address);
      }
      fees.push(pool.fee ?? 2500);
      path.push(pool.token1?.address ?? pool.token0?.address);
    }
  }

  return { path, fees };
}

/** Encode multi-hop path as abi.encodePacked(addr, fee, addr, fee, addr) */
function encodeMultiHopPath(path: Address[], fees: number[]): `0x${string}` {
  let encoded = "";
  for (let i = 0; i < path.length; i++) {
    // Remove 0x prefix and add address (20 bytes = 40 hex chars)
    encoded += path[i].slice(2).toLowerCase().padStart(40, "0");
    if (i < fees.length) {
      // Fee is uint24 = 3 bytes = 6 hex chars
      encoded += fees[i].toString(16).padStart(6, "0");
    }
  }
  return `0x${encoded}`;
}
