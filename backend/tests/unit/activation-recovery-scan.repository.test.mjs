import { beforeEach, describe, expect, it, vi } from "vitest";
import { ScanCommand } from "@aws-sdk/lib-dynamodb";

import { JobRepository } from "../../shared/repositories/job.repository.mjs";
import { encodeCursor } from "../../shared/utils/pagination.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const nextJobId = "550e8400-e29b-41d4-a716-446655440001";

const request = {
  now: "2026-12-25T10:10:00.000Z",
  staleBefore: "2026-12-25T10:05:00.000Z",
  limit: 10,
};

describe("Activation recovery discovery", () => {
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
      },
    });
  });

  it("reads only job IDs and reports the number of evaluated records", async () => {
    client.send.mockResolvedValue({
      Items: [{ jobId }],
      ScannedCount: 5,
    });

    expect(await repository.scanStaleActivations(request)).toEqual({
      items: [{ jobId }],
      scannedCount: 5,
      nextCursor: null,
    });

    const command = client.send.mock.calls[0][0];

    expect(command).toBeInstanceOf(ScanCommand);
    expect(command.input.TableName).toBe("TestJobs");
    expect(command.input.Limit).toBe(10);
    expect(command.input.ConsistentRead).toBe(true);
    expect(command.input.ProjectionExpression).toBe("#jobId");
    expect(command.input.ExpressionAttributeNames["#jobId"]).toBe("jobId");
  });

  it("filters by activation state, age and lease availability", async () => {
    client.send.mockResolvedValue({
      Items: [],
      ScannedCount: 0,
    });

    await repository.scanStaleActivations(request);

    const input = client.send.mock.calls[0][0].input;

    expect(input.FilterExpression).toContain("#status = :activating");
    expect(input.FilterExpression).toContain("#scheduleState = :enabled");
    expect(input.FilterExpression).toContain("#updatedAt <= :staleBefore");
    expect(input.FilterExpression).toContain(
      "(attribute_not_exists(#recoveryToken) OR #recoveryLeaseUntil <= :now)",
    );
    expect(input.ExpressionAttributeValues).toEqual({
      ":activating": "ACTIVATING",
      ":enabled": "ENABLED",
      ":staleBefore": request.staleBefore,
      ":now": request.now,
    });
  });

  it("preserves pagination when a page contains no matching jobs", async () => {
    client.send
      .mockResolvedValueOnce({
        Items: [],
        ScannedCount: 10,
        LastEvaluatedKey: { jobId },
      })
      .mockResolvedValueOnce({
        Items: [{ jobId: nextJobId }],
        ScannedCount: 3,
      });

    const firstPage = await repository.scanStaleActivations(request);

    expect(firstPage.items).toEqual([]);
    expect(firstPage.nextCursor).toBe(encodeCursor({ jobId }));

    const secondPage = await repository.scanStaleActivations({
      ...request,
      cursor: firstPage.nextCursor,
    });

    expect(client.send.mock.calls[1][0].input.ExclusiveStartKey).toEqual({ jobId });
    expect(secondPage).toEqual({
      items: [{ jobId: nextJobId }],
      scannedCount: 3,
      nextCursor: null,
    });
  });

  it("performs exactly one page read per call", async () => {
    client.send.mockResolvedValue({
      Items: [{ jobId }],
      ScannedCount: 10,
      LastEvaluatedKey: { jobId: nextJobId },
    });

    const result = await repository.scanStaleActivations(request);

    expect(client.send).toHaveBeenCalledTimes(1);
    expect(result.nextCursor).toBe(encodeCursor({ jobId: nextJobId }));
  });

  it.each([
    { limit: 0 },
    { limit: 101 },
    { limit: 1.5 },
    { now: "invalid" },
    { staleBefore: "2026-12-25T10:15:00.000Z" },
  ])("rejects invalid scan parameters before DynamoDB: %j", async (changes) => {
    await expect(repository.scanStaleActivations({ ...request, ...changes })).rejects.toMatchObject(
      {
        code: "VALIDATION_ERROR",
      },
    );

    expect(client.send).not.toHaveBeenCalled();
  });

  it("rejects an invalid cursor before DynamoDB", async () => {
    await expect(
      repository.scanStaleActivations({ ...request, cursor: "!!!" }),
    ).rejects.toMatchObject({
      code: "INVALID_CURSOR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("normalizes a DynamoDB scan failure", async () => {
    client.send.mockRejectedValue(new Error("DynamoDB unavailable"));

    await expect(repository.scanStaleActivations(request)).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });
  });

  it.each([undefined, -1, 11])("rejects an unconfirmed scan count: %s", async (count) => {
    client.send.mockResolvedValue({
      Items: [],
      ScannedCount: count,
    });

    await expect(repository.scanStaleActivations(request)).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });
  });
});
