import {
  createPublicClient,
  createWalletClient,
  http,
  type Hex,
  type PublicClient,
  type WalletClient,
  type Chain,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { bsc } from "viem/chains";
import type { RelayerConfig } from "./config.js";
import type { PrivacySwapRequest } from "./validator.js";

export interface Job {
  id: string;
  status: "pending" | "submitted" | "confirmed" | "failed";
  txHash?: Hex;
  error?: string;
  request: PrivacySwapRequest;
  createdAt: number;
}

const CHAIN_MAP: Record<number, Chain> = {
  56: bsc,
};

/**
 * Transaction submitter — simulates, signs, and submits transactions.
 */
export class Submitter {
  private config: RelayerConfig;
  private publicClient: PublicClient;
  private walletClient: WalletClient;
  private jobs: Map<string, Job> = new Map();
  private jobCounter = 0;

  constructor(config: RelayerConfig) {
    this.config = config;

    const chain = CHAIN_MAP[config.chainId];
    if (!chain) throw new Error(`Unsupported chain: ${config.chainId}`);

    this.publicClient = createPublicClient({
      chain,
      transport: http(config.rpcUrl),
    });

    const account = privateKeyToAccount(config.relayerPrivateKey);
    this.walletClient = createWalletClient({
      chain,
      transport: http(config.rpcUrl),
      account,
    });
  }

  /**
   * Create a new job and start processing in the background.
   */
  createJob(request: PrivacySwapRequest): Job {
    const id = `ps-${++this.jobCounter}-${Date.now()}`;
    const job: Job = {
      id,
      status: "pending",
      request,
      createdAt: Date.now(),
    };

    this.jobs.set(id, job);
    this.processJob(job).catch((err) => {
      job.status = "failed";
      job.error = err instanceof Error ? err.message : String(err);
    });

    return job;
  }

  getJob(id: string): Job | undefined {
    return this.jobs.get(id);
  }

  /**
   * Process a job: simulate → submit → wait for receipt.
   */
  private async processJob(job: Job): Promise<void> {
    const { request } = job;
    const account = this.walletClient.account!;

    // Step 1: Simulate the transaction
    try {
      await this.publicClient.call({
        account: account.address,
        to: request.to,
        data: request.data,
        gas: this.config.gasLimit,
      });
    } catch (err: any) {
      job.status = "failed";
      job.error = `Simulation failed: ${err.message ?? err}`;
      return;
    }

    // Step 2: Submit the transaction
    try {
      const gasPrice = await this.publicClient.getGasPrice();
      if (gasPrice > this.config.maxGasPrice) {
        job.status = "failed";
        job.error = `Gas price too high: ${gasPrice} > ${this.config.maxGasPrice}`;
        return;
      }

      const txHash = await this.walletClient.sendTransaction({
        to: request.to,
        data: request.data,
        gas: this.config.gasLimit,
        gasPrice,
      });

      job.txHash = txHash;
      job.status = "submitted";
    } catch (err: any) {
      job.status = "failed";
      job.error = `Submission failed: ${err.message ?? err}`;
      return;
    }

    // Step 3: Wait for confirmation
    try {
      const receipt = await this.publicClient.waitForTransactionReceipt({
        hash: job.txHash!,
        confirmations: 1,
        timeout: 120_000,
      });

      if (receipt.status === "success") {
        job.status = "confirmed";
      } else {
        job.status = "failed";
        job.error = "Transaction reverted on-chain";
      }
    } catch (err: any) {
      job.status = "failed";
      job.error = `Confirmation failed: ${err.message ?? err}`;
    }
  }
}
