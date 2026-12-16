import { SchedulerClient } from "@aws-sdk/client-scheduler";
import { loadConfig } from "../config/env.mjs";

export function createSchedulerClient(config = loadConfig()) {
  return new SchedulerClient({
    region: config.region,
  });
}
