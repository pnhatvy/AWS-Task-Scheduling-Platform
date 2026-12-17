import { describe, expect, it, vi } from "vitest";

import { JobRepository } from "../../shared/repositories/job.repository.mjs";

describe("Active job count during activation", () => {
  it("counts ACTIVE and ACTIVATING jobs across pages", async () => {
    const lastKey = {
      jobId: "550e8400-e29b-41d4-a716-446655440000",
    };

    const client = {
      send: vi
        .fn()
        .mockResolvedValueOnce({ Count: 2, LastEvaluatedKey: lastKey })
        .mockResolvedValueOnce({ Count: 1 }),
    };

    const repository = new JobRepository({
      config: { jobsTable: "TestJobs" },
      client,
    });

    const count = await repository.countActive();

    expect(count).toBe(3);
    expect(client.send).toHaveBeenCalledTimes(2);

    const firstCommand = client.send.mock.calls[0][0];
    const secondCommand = client.send.mock.calls[1][0];

    expect(firstCommand.input).toMatchObject({
      TableName: "TestJobs",
      Select: "COUNT",
      ConsistentRead: true,
      FilterExpression: "#status IN (:active, :activating)",
      ExpressionAttributeNames: {
        "#status": "status",
      },
      ExpressionAttributeValues: {
        ":active": "ACTIVE",
        ":activating": "ACTIVATING",
      },
    });

    expect(secondCommand.input.ExclusiveStartKey).toEqual(lastKey);
  });
});
