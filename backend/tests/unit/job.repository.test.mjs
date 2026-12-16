import { beforeEach, describe, expect, it, vi } from "vitest";

import { PutCommand, GetCommand, ScanCommand } from "@aws-sdk/lib-dynamodb";

import { JobRepository } from "../../shared/repositories/job.repository.mjs";
import { encodeCursor } from "../../shared/utils/pagination.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const job = {
  jobId,
  name: "Daily Report",
  status: "ACTIVE",
  version: 1,
};

describe("Job Repository", () => {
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

  it("creates a new job", async () => {
    client.send.mockResolvedValue({});

    expect(await repository.create(job)).toEqual(job);

    const command = client.send.mock.calls[0][0];

    expect(command).toBeInstanceOf(PutCommand);
    expect(command.input.TableName).toBe("TestJobs");
    expect(command.input.Item).toEqual(job);
  });

  it("prevents overwriting an existing job", async () => {
    client.send.mockResolvedValue({});

    await repository.create(job);

    expect(client.send.mock.calls[0][0].input.ConditionExpression).toBe(
      "attribute_not_exists(jobId)",
    );
  });

  it("handles a duplicate job conflict", async () => {
    client.send.mockRejectedValue(
      Object.assign(new Error(), {
        name: "ConditionalCheckFailedException",
      }),
    );

    await expect(repository.create(job)).rejects.toMatchObject({
      code: "VERSION_CONFLICT",
      statusCode: 409,
    });
  });

  it("finds a job by ID", async () => {
    client.send.mockResolvedValue({
      Item: job,
    });

    expect(await repository.findById(jobId)).toEqual(job);

    const command = client.send.mock.calls[0][0];

    expect(command).toBeInstanceOf(GetCommand);
    expect(command.input.Key).toEqual({ jobId });
    expect(command.input.ConsistentRead).toBe(true);
  });

  it("returns null for a missing job", async () => {
    client.send.mockResolvedValue({});

    expect(await repository.findById(jobId)).toBeNull();
  });

  it("lists jobs and returns a cursor", async () => {
    client.send.mockResolvedValue({
      Items: [job],
      LastEvaluatedKey: { jobId },
    });

    const result = await repository.list({ limit: 1 });

    expect(result.items).toEqual([job]);
    expect(result.nextCursor).toBe(encodeCursor({ jobId }));

    expect(client.send.mock.calls[0][0]).toBeInstanceOf(ScanCommand);
  });

  it("excludes deleted jobs in the scan filter", async () => {
    client.send.mockResolvedValue({
      Items: [],
    });

    await repository.list();

    const input = client.send.mock.calls[0][0].input;

    expect(input.FilterExpression).toBe("#status <> :deleted");

    expect(input.ExpressionAttributeValues).toEqual({
      ":deleted": "DELETED",
    });
  });

  it("continues scanning after filtered items", async () => {
    client.send
      .mockResolvedValueOnce({
        Items: [],
        LastEvaluatedKey: { jobId },
      })
      .mockResolvedValueOnce({
        Items: [job],
      });

    const result = await repository.list({ limit: 1 });

    expect(client.send).toHaveBeenCalledTimes(2);
    expect(result.items).toEqual([job]);
    expect(result.nextCursor).toBeNull();
  });

  it("uses the decoded pagination cursor", async () => {
    client.send.mockResolvedValue({
      Items: [],
    });

    await repository.list({
      cursor: encodeCursor({ jobId }),
    });

    expect(client.send.mock.calls[0][0].input.ExclusiveStartKey).toEqual({ jobId });
  });

  it("rejects invalid cursors before calling DynamoDB", async () => {
    await expect(repository.list({ cursor: "!!!" })).rejects.toMatchObject({
      code: "INVALID_CURSOR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("increments the version during update", async () => {
    client.send.mockResolvedValue({});

    const result = await repository.update({ ...job, name: "Updated Report" }, 1, "ACTIVE");

    expect(result.name).toBe("Updated Report");
    expect(result.version).toBe(2);
    expect(result.updatedAt).toBeDefined();
  });

  it("checks the expected version and status", async () => {
    client.send.mockResolvedValue({});

    await repository.update(job, 1, "ACTIVE");

    const input = client.send.mock.calls[0][0].input;

    expect(input.ConditionExpression).toContain("#version = :expectedVersion");

    expect(input.ConditionExpression).toContain("#status = :expectedStatus");

    expect(input.ExpressionAttributeValues).toEqual({
      ":expectedVersion": 1,
      ":expectedStatus": "ACTIVE",
      ":deleted": "DELETED",
    });
  });

  it("handles an update version conflict", async () => {
    client.send.mockRejectedValue(
      Object.assign(new Error(), {
        name: "ConditionalCheckFailedException",
      }),
    );

    await expect(repository.update(job, 1, "ACTIVE")).rejects.toMatchObject({
      code: "VERSION_CONFLICT",
      statusCode: 409,
    });
  });

  it("soft deletes a job", async () => {
    client.send.mockResolvedValue({});

    const result = await repository.softDelete(
      {
        ...job,
        status: "DELETING",
      },
      1,
    );

    expect(result.status).toBe("DELETED");
    expect(result.version).toBe(2);
    expect(result.deletedAt).toBeDefined();

    const command = client.send.mock.calls[0][0];

    expect(command).toBeInstanceOf(PutCommand);

    expect(command.input.ExpressionAttributeValues[":expectedStatus"]).toBe("DELETING");
  });

  it("counts active jobs across multiple pages", async () => {
    client.send
      .mockResolvedValueOnce({
        Count: 3,
        LastEvaluatedKey: { jobId },
      })
      .mockResolvedValueOnce({
        Count: 2,
      });

    expect(await repository.countActive()).toBe(5);
    expect(client.send).toHaveBeenCalledTimes(2);
  });

  it("returns zero when no active jobs exist", async () => {
    client.send.mockResolvedValue({
      Count: 0,
    });

    expect(await repository.countActive()).toBe(0);
  });

  it("normalizes database errors", async () => {
    client.send.mockRejectedValue(new Error("Internal AWS error"));

    await expect(repository.findById(jobId)).rejects.toMatchObject({
      code: "DATABASE_ERROR",
      statusCode: 500,
    });
  });
});
