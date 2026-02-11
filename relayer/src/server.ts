import Fastify from "fastify";
import type { RelayerConfig } from "./config.js";
import { Submitter } from "./submitter.js";
import { registerRoutes } from "./handler.js";

export async function createServer(config: RelayerConfig) {
  const app = Fastify({ logger: true });
  const submitter = new Submitter(config);

  registerRoutes(app, config, submitter);

  return app;
}
