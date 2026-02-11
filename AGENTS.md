# AGENTS.md

Instructions for AI agents working on or integrating with Privacy Swap.

## What This Project Does

Privacy Swap enables **private token swaps** on BSC. Users swap tokens (e.g., USDT → WBNB) without revealing their on-chain identity. The protocol works by:

1. **Withdrawing** Token A from OCash's ZK privacy pool (ZK proof authorizes the withdrawal)
2. **Swapping** Token A → Token B on PancakeSwap V3
3. **Depositing** Token B back into OCash's privacy pool

All three steps execute atomically in a single transaction. The user's Ethereum address never appears on-chain — a relayer submits the transaction and gets paid via OCash's `relayerFee` mechanism.

## Integration Guide

### For agents building a frontend or bot that uses Privacy Swap:

```typescript
import { createSdk } from '@ocash/sdk';
import { PrivacySwapSDK } from '@privacy-swap/sdk';
import { createPublicClient, http } from 'viem';
import { bsc } from 'viem/chains';

// 1. Initialize
const publicClient = createPublicClient({ chain: bsc, transport: http() });
const ocashSdk = createSdk({ chains: [{ chainId: 56, /* OCash config */ }] });
await ocashSdk.core.ready();
await ocashSdk.wallet.open({ seed: 'user-secret-seed' });
await ocashSdk.sync.syncOnce();

const privacySwap = new PrivacySwapSDK(ocashSdk, {
  privacySwapContract: '0x...',
  smartRouterAddress: '0x13f4EA83D0bd40E75C8222255bc855a974568Dd4',
  relayerUrl: 'https://relayer.example.com',  // optional
}, publicClient);

// 2. Get quote (fast, no on-chain footprint)
const quote = await privacySwap.getQuote({
  chainId: 56,
  tokenInAssetId: 'usdt',
  tokenOutAssetId: 'wbnb',
  amountIn: 1000_000000n,
  slippageBps: 50,
});
// quote.amountOut, quote.amountOutMinimum, quote.priceImpact, quote.route

// 3. Prepare (slow, ~10-30s for ZK proof generation)
const keyPair = ocashSdk.keys.deriveKeyPair('user-secret-seed', '0');
const prepared = await privacySwap.prepare({
  chainId: 56,
  tokenInAssetId: 'usdt',
  tokenOutAssetId: 'wbnb',
  quote,
  ownerKeyPair: keyPair,
  depositSeed: 'fresh-seed-for-privacy',  // recommended: use new key
  relayerAddress: '0x...',
  relayerFee: 2_000000n,
});

// 4a. Submit via relayer (recommended)
const result = await privacySwap.submit(prepared);
const txHash = await result.txHash;
const receipt = await result.receipt;

// 4b. Or build raw calldata
const tx = privacySwap.buildTransaction(prepared);
// tx.to, tx.data, tx.value, tx.gasLimit
```

### For agents modifying the smart contract:

- Contract: `contracts/src/PrivacySwap.sol`
- Interfaces: `contracts/src/interfaces/IOCash.sol`, `ISmartRouter.sol`
- Tests: `contracts/test/PrivacySwap.t.sol` (16 tests)
- Build: `cd contracts && forge build`
- Test: `cd contracts && forge test -vvv`
- The contract uses OpenZeppelin 5.x (SafeERC20, ReentrancyGuard, Ownable)
- Remappings: `@openzeppelin/contracts/` → `lib/openzeppelin-contracts/contracts/`

### For agents modifying the relayer:

- Source: `relayer/src/`
- Entry: `relayer/src/index.ts` → `server.ts` → `handler.ts`
- Endpoints: `POST /privacy-swap` (submit), `GET /privacy-swap/:jobId` (status), `GET /health`
- Config via env vars: `RELAYER_PRIVATE_KEY`, `PRIVACY_SWAP_CONTRACT`, `RPC_URL`, `CHAIN_ID`
- Flow: validate → simulate (eth_call) → submit → poll receipt

## Key Types

### SwapParams (Solidity struct / SDK input)

```
SwapParams {
  withdrawInput: WithdrawInput   // OCash ZK proof + nullifiers + recipient + amount + relayer + relayerFee
  tokenIn: address               // ERC-20 of Token A
  tokenOut: address              // ERC-20 of Token B
  swapFee: uint24                // PancakeSwap fee tier (100/500/2500/10000)
  amountOutMinimum: uint256      // Slippage protection
  sqrtPriceLimitX96: uint160     // Price limit (0 = none)
  deadline: uint256              // Revert after this timestamp
  swapPath: bytes                // Multi-hop path (empty = single-hop)
  depositPoolId: uint256         // OCash pool ID for Token B
  depositUserPK: uint256[2]      // BabyJubjub PK to receive deposit
  depositNonce: uint256          // Commitment nonce
  depositData: bytes             // Extra data (can be empty)
}
```

### WithdrawInput (nested in SwapParams)

```
WithdrawInput {
  poolId, merkleRootIndex, arrayHashIndex: uint256
  inputNullifiers: bytes32[]     // Spent UTXO nullifiers (prevents double-spend)
  outputs: bytes32[]             // New commitment outputs
  proof: bytes                   // Groth16 ZK-SNARK proof
  viewerData, extraData: bytes
  recipient: address             // MUST be PrivacySwap contract address
  amount: uint256                // Total withdrawal amount
  relayer: address               // Relayer EOA (receives fee)
  relayerFee: uint256            // Fee deducted from amount, sent to relayer
}
```

## Contract Addresses

| Contract | BSC Address |
|---|---|
| PancakeSwap SmartRouter | `0x13f4EA83D0bd40E75C8222255bc855a974568Dd4` |
| PancakeSwap Factory | `0x0BFbCF9fa4f9C56B0F40a671Ad40E0805A091865` |
| PancakeSwap QuoterV2 | `0xB048Bbc1Ee6b733FFfCFb9e9CeF7375518e25997` |
| PrivacySwap | TBD (deploy via `contracts/script/Deploy.s.sol`) |
| OCash | TBD (depends on OCash deployment) |

## Common Pitfalls

- PancakeSwap fee tier is **2500** (0.25%), not 3000 like Uniswap
- SmartRouter structs have **no deadline field** — deadline is enforced via `multicall(deadline, data)` wrapper, but our contract enforces it directly with `block.timestamp`
- The `recipient` in `WithdrawInput` MUST equal `address(PrivacySwap)` — the contract checks this and reverts with `InvalidRecipient()` otherwise
- Actual swap amount = `withdrawInput.amount - withdrawInput.relayerFee`
- QuoterV2 is NOT a view function — must call via `eth_call`, never in a transaction
