import type { FastifyInstance } from "fastify";
import type { RelayerConfig } from "./config.js";
import type { Submitter } from "./submitter.js";
import { validateRequest, type PrivacySwapRequest } from "./validator.js";

/**
 * Register privacy swap routes on the Fastify instance.
 */
export function registerRoutes(
  app: FastifyInstance,
  config: RelayerConfig,
  submitter: Submitter
) {
  // POST /privacy-swap — Submit a new privacy swap transaction
  app.post<{ Body: PrivacySwapRequest }>(
    "/privacy-swap",
    async (request, reply) => {
      const body = request.body;

      // Validate request
      const validation = validateRequest(body, config);
      if (!validation.valid) {
        return reply.status(400).send({ error: validation.error });
      }

      // Create job and start processing
      const job = submitter.createJob(body);

      return reply.status(202).send({
        jobId: job.id,
        status: job.status,
      });
    }
  );

  // GET /privacy-swap/:jobId — Check job status
  app.get<{ Params: { jobId: string } }>(
    "/privacy-swap/:jobId",
    async (request, reply) => {
      const { jobId } = request.params;
      const job = submitter.getJob(jobId);

      if (!job) {
        return reply.status(404).send({ error: "Job not found" });
      }

      return reply.send({
        status: job.status,
        txHash: job.txHash ?? null,
        error: job.error ?? null,
      });
    }
  );

  // GET /health — Health check
  app.get("/health", async () => ({ status: "ok", chainId: config.chainId }));
}
