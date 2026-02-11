# CLAUDE.md

Instructions for Claude Code working on this repository.

## Project Overview

Privacy Swap is an atomic privacy-preserving token swap protocol. It combines OCash (ZK privacy pool, UTXO + Groth16 proofs) with PancakeSwap V3 (DEX) in a single atomic transaction: **withdraw → swap → deposit**.

Target chain: BSC (Chain ID 56).

## Repository Structure

```
contracts/     Solidity (Foundry) — core PrivacySwap contract
sdk/           TypeScript SDK — getQuote, prepare, buildTransaction, submit
relayer/       TypeScript (Fastify) — reference relayer service
```

## Build & Test Commands

```bash
# Contracts
cd contracts && forge build          # Compile
cd contracts && forge test -vvv      # Run tests (16 tests)

# SDK (type check only, no runtime tests yet)
cd sdk && pnpm install && pnpm typecheck

# Relayer (type check only)
cd relayer && pnpm install && pnpm build
```

## Key Architecture Decisions

- **Atomic execution**: `PrivacySwap.executePrivacySwap()` does withdraw + swap + deposit in one tx. If any step reverts, everything reverts.
- **Recipient binding**: The ZK proof binds `recipient = address(PrivacySwap)`. The user's EOA never appears on-chain.
- **Relayer fee**: Uses OCash's native `relayerFee` field in `WithdrawInput`. OCash contract sends `relayerFee` to `relayer` address, the rest to `recipient` (the contract).
- **Swap routing**: Single-hop uses `exactInputSingle`, multi-hop uses `exactInput` with encoded path. `swapPath.length > 0` determines which.
- **No splits**: SDK sets `maxSplits: 0` in SmartRouter to avoid split routes (privacy consideration).

## Contract Details

- `contracts/src/PrivacySwap.sol` — Core contract. ~200 lines.
  - `executePrivacySwap(SwapParams)` — Main entry point, only callable by authorized relayers.
  - `setRelayer(address, bool)` — Owner-only relayer management.
  - `rescueTokens(token, amount, to)` — Owner-only emergency token recovery.
- `contracts/src/interfaces/IOCash.sol` — OCash withdraw/deposit interface.
- `contracts/src/interfaces/ISmartRouter.sol` — PancakeSwap SmartRouter interface.

## SDK Details

- `sdk/src/PrivacySwapSDK.ts` — Main SDK class with 4 methods:
  - `getQuote()` — Queries PancakeSwap via SmartRouter for best route. No on-chain footprint.
  - `prepare()` — Generates OCash ZK proof with `recipient = contract address`. Takes 10-30s.
  - `buildTransaction()` — Returns `{ to, data, value, gasLimit }` calldata without submitting.
  - `submit()` — Sends prepared tx to relayer and polls for result.
- `sdk/src/types.ts` — All TypeScript interfaces.
- `sdk/src/quote.ts` — PancakeSwap quoting logic using SmartRouter SDK.

## External Protocol References

When working with OCash types or PancakeSwap interfaces, refer to:
- OCash SDK docs: https://docs.o.cash
- OCash ABI: `@ocash/sdk` → `App_ABI`
- PancakeSwap V3 contracts: https://github.com/pancakeswap/pancake-v3-contracts
- PancakeSwap SmartRouter (BSC): `0x13f4EA83D0bd40E75C8222255bc855a974568Dd4`
- PancakeSwap default fee tier: 2500 (0.25%), NOT 3000

## Conventions

- Solidity: Foundry, Solc 0.8.27, OpenZeppelin 5.x
- TypeScript: ESM (`"type": "module"`), strict mode, viem for Ethereum
- Use `forceApprove` (not `approve` or `safeIncreaseAllowance`) for ERC-20 approvals in the contract
- Custom errors over require strings in Solidity
- All amounts in smallest token unit (wei / satoshi equivalent)
