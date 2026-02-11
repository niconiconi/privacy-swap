import { loadConfig } from "./config.js";
import { createServer } from "./server.js";

async function main() {
  const config = loadConfig();
  const server = await createServer(config);

  await server.listen({ port: config.port, host: "0.0.0.0" });
  console.log(`Privacy Swap Relayer running on port ${config.port}`);
  console.log(`  Chain ID: ${config.chainId}`);
  console.log(`  Contract: ${config.privacySwapContract}`);
}

main().catch((err) => {
  console.error("Failed to start relayer:", err);
  process.exit(1);
});
