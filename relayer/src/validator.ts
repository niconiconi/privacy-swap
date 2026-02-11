import type { Address, Hex } from "viem";
import type { RelayerConfig } from "./config.js";

export interface PrivacySwapRequest {
  chainId: number;
  to: Address;
  data: Hex;
  gasLimit: string;
}

export interface ValidationResult {
  valid: boolean;
  error?: string;
}

/**
 * Validate an incoming privacy swap request.
 */
export function validateRequest(
  req: PrivacySwapRequest,
  config: RelayerConfig
): ValidationResult {
  // Chain ID must match
  if (req.chainId !== config.chainId) {
    return { valid: false, error: `Unsupported chain: ${req.chainId}` };
  }

  // Target must be the PrivacySwap contract
  if (req.to.toLowerCase() !== config.privacySwapContract.toLowerCase()) {
    return {
      valid: false,
      error: `Invalid target contract: ${req.to}`,
    };
  }

  // Must have calldata
  if (!req.data || req.data.length < 10) {
    return { valid: false, error: "Missing or empty calldata" };
  }

  // Function selector must be executePrivacySwap
  // keccak256("executePrivacySwap(((...),address,address,uint24,uint256,uint160,uint256,bytes,uint256,uint256[2],uint256,bytes))")
  // We just check it's a valid hex string starting with 0x and 4-byte selector
  if (!req.data.startsWith("0x") || req.data.length < 10) {
    return { valid: false, error: "Invalid calldata format" };
  }

  return { valid: true };
}
