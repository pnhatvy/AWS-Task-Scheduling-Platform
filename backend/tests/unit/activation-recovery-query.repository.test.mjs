import { beforeEach, describe, expect, it, vi } from "vitest";
import { QueryCommand } from "@aws-sdk/lib-dynamodb";

import { loadConfig } from "../../shared/config/env.mjs";
import { RESOURCE_DEFAULTS } from "../../shared/constants/limits.mjs";
import { JobRepository } from "../../shared/repositories/job.repository.mjs";
import { encodeCursor } from "../../shared/utils/pagination.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const nextJobId = "550e8400-e29b-41d4-a716-446655440001";

const request = {
  staleBefore: "2026-12-25T10:05:00.000Z",
  limit: 10,
};

const key = {
  jobId,
  status: "ACTIVATING",
  updatedAt: "2026-12-25T10:00:00.000Z",
};

describe("Activation recovery index configuration", () => {
  it("loads the default index name", () => {
    expect(loadConfig({}).activationRecoveryIndex).toBe(
      RESOURCE_DEFAULTS.ACTIVATION_RECOVERY_INDEX,
    );
  });

  it("accepts an explicit index name", () => {
    expect(
      loadConfig({ ACTIVATION_RECOVERY_INDEX: "CustomRecoveryIndex" }).activationRecoveryIndex,
    ).toBe("CustomRecoveryIndex");
  });

  it.each(["", "bad/name", "x"])("rejects invalid index configuration: %s", (value) => {
    expect(() => loadConfig({ ACTIVATION_RECOVERY_INDEX: value })).toThrow(
      "Invalid environment variable: ACTIVATION_RECOVERY_INDEX",
    );
  });
});

describe("Activation recovery GSI query", () => {
  let client;
  let repository;

  beforeEach(() => {
    client = {
      send: vi.fn(),
    };

    repository = new JobRepository({
      client,
      config: {
        jobsTable: "TestJobs",
        activationRecoveryIndex: "TestRecoveryIndex",
      },
    });
  });

  it("queries only stale activating jobs, oldest first", async () => {
    client.send.mockResolvedValue({
      Items: [{ jobId }],
      ScannedCount: 1,
    });

    expect(await repository.queryStaleActivations(request)).toEqual({
      items: [{ jobId }],
      scannedCount: 1,
      nextCursor: null,
    });

    const command = client.send.mock.calls[0][0];

    expect(command).toBeInstanceOf(QueryCommand);
    expect(command.input).toMatchObject({
      TableName: "TestJobs",
      IndexName: "TestRecoveryIndex",
      KeyConditionExpression: "#status = :activating AND #updatedAt <= :staleBefore",
      ProjectionExpression: "#jobId",
      ScanIndexForward: true,
      ConsistentRead: false,
      Limit: 10,
      ExpressionAttributeValues: {
        ":activating": "ACTIVATING",
        ":staleBefore": request.staleBefore,
      },
    });
    expect(command.input.FilterExpression).toBeUndefined();
  });

  it("preserves all base-table and index keys in pagination", async () => {
    client.send
      .mockResolvedValueOnce({
        Items: [{ jobId }],
        ScannedCount: 1,
        LastEvaluatedKey: key,
      })
      .mockResolvedValueOnce({
        Items: [{ jobId: nextJobId }],
        ScannedCount: 1,
      });

    const firstPage = await repository.queryStaleActivations(request);

    expect(firstPage.nextCursor).toBe(encodeCursor(key));

    const secondPage = await repository.queryStaleActivations({
      ...request,
      cursor: firstPage.nextCursor,
    });

    expect(client.send.mock.calls[1][0].input.ExclusiveStartKey).toEqual(key);
    expect(secondPage.nextCursor).toBeNull();
    expect(secondPage.items).toEqual([{ jobId: nextJobId }]);
  });

  it("keeps a continuation cursor even when no items are returned", async () => {
    client.send.mockResolvedValue({
      Items: [],
      ScannedCount: 0,
      LastEvaluatedKey: key,
    });

    const result = await repository.queryStaleActivations(request);

    expect(result.items).toEqual([]);
    expect(result.nextCursor).toBe(encodeCursor(key));
    expect(client.send).toHaveBeenCalledTimes(1);
  });

  it.each([{ limit: 0 }, { limit: 101 }, { limit: 1.5 }, { staleBefore: "invalid" }])(
    "rejects invalid parameters before DynamoDB: %j",
    async (changes) => {
      await expect(
        repository.queryStaleActivations({ ...request, ...changes }),
      ).rejects.toMatchObject({
        code: "VALIDATION_ERROR",
      });

      expect(client.send).not.toHaveBeenCalled();
    },
  );

  it.each([
    "!!!",
    encodeCursor({ jobId }),
    encodeCursor({ ...key, status: "ACTIVE" }),
    encodeCursor({ ...key, updatedAt: "invalid" }),
    encodeCursor({ ...key, updatedAt: "2026-12-25T10:06:00.000Z" }),
    encodeCursor({ ...key, unexpected: true }),
  ])("rejects an invalid GSI cursor before DynamoDB: %s", async (cursor) => {
    await expect(repository.queryStaleActivations({ ...request, cursor })).rejects.toMatchObject({
      code: "INVALID_CURSOR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("rejects an invalid injected index name before DynamoDB", async () => {
    repository = new JobRepository({
      client,
      config: {
        jobsTable: "TestJobs",
        activationRecoveryIndex: "bad/name",
      },
    });

    await expect(repository.queryStaleActivations(request)).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("normalizes query failures", async () => {
    client.send.mockRejectedValue(new Error("Index unavailable"));

    await expect(repository.queryStaleActivations(request)).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });
  });

  it.each([undefined, -1, 11])("rejects an unconfirmed query count: %s", async (count) => {
    client.send.mockResolvedValue({
      Items: [],
      ScannedCount: count,
    });

    await expect(repository.queryStaleActivations(request)).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });
  });
});
