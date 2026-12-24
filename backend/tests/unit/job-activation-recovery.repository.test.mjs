import { beforeEach, describe, expect, it, vi } from "vitest";
import { UpdateCommand } from "@aws-sdk/lib-dynamodb";

import { JobRepository } from "../../shared/repositories/job.repository.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const now = "2026-12-25T10:10:00.000Z";
const token = "recovery-attempt-1";

const claimRequest = {
  jobId,
  expectedVersion: 3,
  token,
  now,
  staleBefore: "2026-12-25T10:05:00.000Z",
  leaseUntil: "2026-12-25T10:11:00.000Z",
};

const completionRequest = {
  jobId,
  expectedVersion: 4,
  token,
  now: "2026-12-25T10:10:20.000Z",
};

function conditionalFailure() {
  return Object.assign(new Error("Condition did not match"), {
    name: "ConditionalCheckFailedException",
  });
}

describe("Job activation recovery repository", () => {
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

  it("claims recovery without replacing unrelated job fields", async () => {
    const claimed = {
      jobId,
      name: "Existing job",
      status: "ACTIVATING",
      scheduleState: "ENABLED",
      version: 4,
      updatedAt: now,
      activationRecoveryToken: token,
      activationRecoveryLeaseUntil: claimRequest.leaseUntil,
    };

    client.send.mockResolvedValue({ Attributes: claimed });

    expect(await repository.claimActivationRecovery(claimRequest)).toEqual(claimed);

    const command = client.send.mock.calls[0][0];

    expect(command).toBeInstanceOf(UpdateCommand);
    expect(command.input.TableName).toBe("TestJobs");
    expect(command.input.Key).toEqual({ jobId });
    expect(command.input.ReturnValues).toBe("ALL_NEW");
    expect(command.input.UpdateExpression).not.toContain("#status");
    expect(command.input.ExpressionAttributeValues).toMatchObject({
      ":expectedVersion": 3,
      ":nextVersion": 4,
      ":now": now,
      ":token": token,
      ":leaseUntil": claimRequest.leaseUntil,
    });
  });

  it("requires a stale activating job and an available or expired lease", async () => {
    client.send.mockResolvedValue({ Attributes: { jobId } });

    await repository.claimActivationRecovery(claimRequest);

    const input = client.send.mock.calls[0][0].input;

    expect(input.ConditionExpression).toContain("attribute_exists(jobId)");
    expect(input.ConditionExpression).toContain("#version = :expectedVersion");
    expect(input.ConditionExpression).toContain("#status = :activating");
    expect(input.ConditionExpression).toContain("#scheduleState = :enabled");
    expect(input.ConditionExpression).toContain("#updatedAt <= :staleBefore");
    expect(input.ConditionExpression).toContain(
      "(attribute_not_exists(#recoveryToken) OR #recoveryLeaseUntil <= :now)",
    );
    expect(input.ExpressionAttributeValues[":activating"]).toBe("ACTIVATING");
    expect(input.ExpressionAttributeValues[":enabled"]).toBe("ENABLED");
  });

  it("reports a conflicting claim instead of retrying with stale data", async () => {
    client.send.mockRejectedValue(conditionalFailure());

    await expect(repository.claimActivationRecovery(claimRequest)).rejects.toMatchObject({
      code: "VERSION_CONFLICT",
      statusCode: 409,
    });

    expect(client.send).toHaveBeenCalledTimes(1);
  });

  it.each([
    { expectedVersion: 0 },
    { token: "" },
    { now: "invalid" },
    { staleBefore: "2026-12-25T10:15:00.000Z" },
    { leaseUntil: now },
  ])("rejects invalid claim input before DynamoDB: %j", async (changes) => {
    await expect(
      repository.claimActivationRecovery({ ...claimRequest, ...changes }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("does not report a confirmed claim when returned attributes are missing", async () => {
    client.send.mockResolvedValue({});

    await expect(repository.claimActivationRecovery(claimRequest)).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });
  });

  it("preserves uncertainty when DynamoDB claim delivery fails", async () => {
    client.send.mockRejectedValue(new Error("Connection lost"));

    await expect(repository.claimActivationRecovery(claimRequest)).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });

    expect(client.send).toHaveBeenCalledTimes(1);
  });

  it("completes recovery and removes the lease fields", async () => {
    const completed = {
      jobId,
      status: "ACTIVE",
      scheduleState: "ENABLED",
      version: 5,
      updatedAt: completionRequest.now,
    };

    client.send.mockResolvedValue({ Attributes: completed });

    expect(await repository.completeActivationRecovery(completionRequest)).toEqual(completed);

    const command = client.send.mock.calls[0][0];

    expect(command).toBeInstanceOf(UpdateCommand);
    expect(command.input.UpdateExpression).toContain("REMOVE #recoveryToken, #recoveryLeaseUntil");
    expect(command.input.ExpressionAttributeValues).toMatchObject({
      ":expectedVersion": 4,
      ":nextVersion": 5,
      ":active": "ACTIVE",
      ":enabled": "ENABLED",
      ":token": token,
    });
  });

  it("requires the current version, matching token and unexpired lease to complete", async () => {
    client.send.mockResolvedValue({ Attributes: { jobId } });

    await repository.completeActivationRecovery(completionRequest);

    const input = client.send.mock.calls[0][0].input;

    expect(input.ConditionExpression).toContain("#version = :expectedVersion");
    expect(input.ConditionExpression).toContain("#status = :activating");
    expect(input.ConditionExpression).toContain("#scheduleState = :enabled");
    expect(input.ConditionExpression).toContain("#recoveryToken = :token");
    expect(input.ConditionExpression).toContain("#recoveryLeaseUntil > :now");
  });

  it("rejects completion when ownership or job state has changed", async () => {
    client.send.mockRejectedValue(conditionalFailure());

    await expect(repository.completeActivationRecovery(completionRequest)).rejects.toMatchObject({
      code: "VERSION_CONFLICT",
      statusCode: 409,
    });

    expect(client.send).toHaveBeenCalledTimes(1);
  });

  it("does not confirm completion when returned attributes are missing", async () => {
    client.send.mockResolvedValue({});

    await expect(repository.completeActivationRecovery(completionRequest)).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });
  });

  it("rejects an invalid completion version before DynamoDB", async () => {
    await expect(
      repository.completeActivationRecovery({
        ...completionRequest,
        expectedVersion: Number.MAX_SAFE_INTEGER,
      }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });
});
