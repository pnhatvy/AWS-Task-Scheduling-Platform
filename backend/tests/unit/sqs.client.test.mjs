import { describe, expect, it } from "vitest";
import { SQSClient } from "@aws-sdk/client-sqs";

import { createSQSClient } from "../../shared/clients/sqs.mjs";

describe("SQS Client", () => {
  it("creates an SQS client", () => {
    const client = createSQSClient({
      region: "us-east-1",
    });

    expect(client).toBeInstanceOf(SQSClient);

    client.destroy();
  });

  it("uses the configured AWS region", async () => {
    const client = createSQSClient({
      region: "us-west-2",
    });

    expect(await client.config.region()).toBe("us-west-2");

    client.destroy();
  });
});
