import type { Address, Hex } from "viem";

export interface RelayerConfig {
  /** Port for the HTTP server */
  port: number;
  /** Chain ID (56 = BSC) */
  chainId: number;
  /** JSON-RPC endpoint */
  rpcUrl: string;
  /** Relayer's private key (for signing transactions) */
  relayerPrivateKey: Hex;
  /** PrivacySwap contract address */
  privacySwapContract: Address;
  /** Minimum relayer fee in wei (to cover gas + profit) */
  minRelayerFee: bigint;
  /** Maximum gas price the relayer is willing to pay (in wei) */
  maxGasPrice: bigint;
  /** Gas limit for executePrivacySwap transactions */
  gasLimit: bigint;
}

export function loadConfig(): RelayerConfig {
  const env = (key: string, fallback?: string): string => {
    const val = process.env[key] ?? fallback;
    if (!val) throw new Error(`Missing env var: ${key}`);
    return val;
  };

  return {
    port: parseInt(env("PORT", "3000")),
    chainId: parseInt(env("CHAIN_ID", "56")),
    rpcUrl: env("RPC_URL", "https://bsc-dataseed1.binance.org"),
    relayerPrivateKey: env("RELAYER_PRIVATE_KEY") as Hex,
    privacySwapContract: env("PRIVACY_SWAP_CONTRACT") as Address,
    minRelayerFee: BigInt(env("MIN_RELAYER_FEE", "0")),
    maxGasPrice: BigInt(env("MAX_GAS_PRICE", "10000000000")), // 10 gwei
    gasLimit: BigInt(env("GAS_LIMIT", "700000")),
  };
}
