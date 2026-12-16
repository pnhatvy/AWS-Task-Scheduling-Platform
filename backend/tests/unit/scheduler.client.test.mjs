import { describe, expect, it } from "vitest";
import { SchedulerClient } from "@aws-sdk/client-scheduler";
import { createSchedulerClient } from "../../shared/clients/scheduler.mjs";

describe("Scheduler Client", () => {
  it("creates an AWS Scheduler client", () => {
    const client = createSchedulerClient({
      region: "us-east-1",
    });

    expect(client).toBeInstanceOf(SchedulerClient);

    client.destroy();
  });

  it("uses the configured AWS region", async () => {
    const client = createSchedulerClient({
      region: "us-west-2",
    });

    expect(await client.config.region()).toBe("us-west-2");

    client.destroy();
  });
});
