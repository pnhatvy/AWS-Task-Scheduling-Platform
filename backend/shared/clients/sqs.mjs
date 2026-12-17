import { SQSClient } from "@aws-sdk/client-sqs";
import { loadConfig } from "../config/env.mjs";

export function createSQSClient(config = loadConfig()) {
  return new SQSClient({
    region: config.region,
  });
}
