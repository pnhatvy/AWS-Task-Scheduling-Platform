import { describe, expect, it, vi } from "vitest";

import { ExecutionRepository } from "../../shared/repositories/execution.repository.mjs";
import { encodeCursor } from "../../shared/utils/pagination.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const executionKey = "2026-12-17T06:00:00.000Z#example";

function createRepository(response = {}) {
  const client = {
    send: vi.fn().mockResolvedValue(response),
  };

  const repository = new ExecutionRepository({
    config: { executionsTable: "TestExecutions" },
    client,
  });

  return { repository, client };
}

describe("ExecutionRepository.listByJob", () => {
  it("queries the job partition in descending key order", async () => {
    const item = { jobId, executionKey };

    const { repository, client } = createRepository({
      Items: [item],
    });

    const result = await repository.listByJob(jobId, { limit: 20 });

    expect(result).toEqual({
      items: [item],
      nextCursor: null,
    });

    const command = client.send.mock.calls[0][0];

    expect(command.input).toMatchObject({
      TableName: "TestExecutions",
      KeyConditionExpression: "jobId = :jobId",
      ExpressionAttributeValues: { ":jobId": jobId },
      Limit: 20,
      ScanIndexForward: false,
    });
  });

  it("uses the cursor as the exclusive start key", async () => {
    const cursor = encodeCursor({ jobId, executionKey });
    const { repository, client } = createRepository();

    await repository.listByJob(jobId, { limit: 10, cursor });

    expect(client.send.mock.calls[0][0].input.ExclusiveStartKey).toEqual({
      jobId,
      executionKey,
    });
  });

  it("returns a cursor when DynamoDB has another page", async () => {
    const lastKey = { jobId, executionKey };

    const { repository } = createRepository({
      Items: [],
      LastEvaluatedKey: lastKey,
    });

    const result = await repository.listByJob(jobId, { limit: 20 });

    expect(result.items).toEqual([]);
    expect(result.nextCursor).toBe(encodeCursor(lastKey));
  });

  it("rejects a cursor for another job before querying", async () => {
    const { repository, client } = createRepository();
    const cursor = encodeCursor({
      jobId: "550e8400-e29b-41d4-a716-446655440001",
      executionKey,
    });

    await expect(repository.listByJob(jobId, { cursor })).rejects.toMatchObject({
      code: "INVALID_CURSOR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("maps database failures to DATABASE_ERROR", async () => {
    const client = {
      send: vi.fn().mockRejectedValue(new Error("Database unavailable")),
    };

    const repository = new ExecutionRepository({
      config: { executionsTable: "TestExecutions" },
      client,
    });

    await expect(repository.listByJob(jobId, { limit: 20 })).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });
  });
});
