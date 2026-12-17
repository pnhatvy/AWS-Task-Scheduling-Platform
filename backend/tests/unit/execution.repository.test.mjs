import { beforeEach, describe, expect, it, vi } from "vitest";

import { GetCommand, PutCommand, UpdateCommand } from "@aws-sdk/lib-dynamodb";

import { ExecutionRepository } from "../../shared/repositories/execution.repository.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";
import { EXECUTION_STATUS } from "../../shared/constants/job-status.mjs";

const config = {
  executionsTable: "TaskSchedulingExecutions",
};

const execution = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  executionKey: "2026-12-17T05:30:00.000Z#execution-001",
  executionId: "execution-001",
  scheduledAt: "2026-12-17T05:30:00.000Z",
  startedAt: "2026-12-17T05:30:01.000Z",
  scheduleDelayMs: 1000,
  ownerToken: "invocation-001",
  status: EXECUTION_STATUS.RUNNING,
  revision: 1,
  attemptCount: 0,
};

const finalChanges = {
  status: EXECUTION_STATUS.SUCCESS,
  attemptCount: 1,
  httpStatusCode: 200,
  finishedAt: "2026-12-17T05:30:02.000Z",
  durationMs: 1000,
};

function conditionalError() {
  return Object.assign(new Error("Conditional check failed"), {
    name: "ConditionalCheckFailedException",
  });
}

describe("ExecutionRepository", () => {
  let client;
  let repository;

  beforeEach(() => {
    client = {
      send: vi.fn(),
    };

    repository = new ExecutionRepository({
      config,
      client,
    });
  });

  describe("claim", () => {
    it("creates a new execution", async () => {
      client.send.mockResolvedValue({});

      const result = await repository.claim(execution);

      expect(result.claimed).toBe(true);

      expect(result.execution).toMatchObject({
        status: EXECUTION_STATUS.RUNNING,
        attemptCount: 0,
        revision: 1,
        ownerToken: execution.ownerToken,
      });

      expect(result.execution.updatedAt).toBeDefined();
    });

    it("uses PutCommand", async () => {
      client.send.mockResolvedValue({});

      await repository.claim(execution);

      expect(client.send.mock.calls[0][0]).toBeInstanceOf(PutCommand);
    });

    it("uses the configured table", async () => {
      client.send.mockResolvedValue({});

      await repository.claim(execution);

      expect(client.send.mock.calls[0][0].input.TableName).toBe(config.executionsTable);
    });

    it("uses a conditional write", async () => {
      client.send.mockResolvedValue({});

      await repository.claim(execution);

      expect(client.send.mock.calls[0][0].input.ConditionExpression).toBe(
        "attribute_not_exists(jobId) AND " + "attribute_not_exists(executionKey)",
      );
    });

    it("returns an unclaimed result for duplicate execution", async () => {
      client.send.mockRejectedValue(conditionalError());

      await expect(repository.claim(execution)).resolves.toEqual({
        claimed: false,
        execution: null,
      });
    });

    it("does not treat database failures as duplicates", async () => {
      client.send.mockRejectedValue(new Error("Database unavailable"));

      await expect(repository.claim(execution)).rejects.toMatchObject({
        code: ERROR_CODE.DATABASE_ERROR,
      });
    });
  });

  describe("findByKey", () => {
    it("returns an existing execution", async () => {
      client.send.mockResolvedValue({
        Item: execution,
      });

      await expect(repository.findByKey(execution.jobId, execution.executionKey)).resolves.toEqual(
        execution,
      );
    });

    it("uses a consistent read with the composite key", async () => {
      client.send.mockResolvedValue({});

      await repository.findByKey(execution.jobId, execution.executionKey);

      const command = client.send.mock.calls[0][0];

      expect(command).toBeInstanceOf(GetCommand);

      expect(command.input).toMatchObject({
        TableName: config.executionsTable,
        Key: {
          jobId: execution.jobId,
          executionKey: execution.executionKey,
        },
        ConsistentRead: true,
      });
    });

    it("returns null for a missing execution", async () => {
      client.send.mockResolvedValue({});

      await expect(
        repository.findByKey(execution.jobId, execution.executionKey),
      ).resolves.toBeNull();
    });

    it("maps database read errors", async () => {
      client.send.mockRejectedValue(new Error("Read failed"));

      await expect(
        repository.findByKey(execution.jobId, execution.executionKey),
      ).rejects.toMatchObject({
        code: ERROR_CODE.DATABASE_ERROR,
      });
    });
  });

  describe("updateProgress", () => {
    const changes = {
      status: EXECUTION_STATUS.RETRYING,
      attemptCount: 1,
    };

    it("updates execution progress", async () => {
      const updated = {
        ...execution,
        ...changes,
        revision: 2,
      };

      client.send.mockResolvedValue({
        Attributes: updated,
      });

      await expect(repository.updateProgress(execution, changes)).resolves.toEqual(updated);
    });

    it("uses UpdateCommand", async () => {
      client.send.mockResolvedValue({});

      await repository.updateProgress(execution, changes);

      expect(client.send.mock.calls[0][0]).toBeInstanceOf(UpdateCommand);
    });

    it("checks execution ownership", async () => {
      client.send.mockResolvedValue({});

      await repository.updateProgress(execution, changes);

      const input = client.send.mock.calls[0][0].input;

      expect(input.ConditionExpression).toContain("#owner = :owner");

      expect(input.ExpressionAttributeValues[":owner"]).toBe(execution.ownerToken);
    });

    it("checks and increments the revision", async () => {
      client.send.mockResolvedValue({});

      await repository.updateProgress(execution, changes);

      const input = client.send.mock.calls[0][0].input;

      expect(input.ConditionExpression).toContain("#revision = :expectedRevision");

      expect(input.ExpressionAttributeValues).toMatchObject({
        ":expectedRevision": 1,
        ":nextRevision": 2,
      });
    });

    it("protects terminal execution states", async () => {
      client.send.mockResolvedValue({});

      await repository.updateProgress(execution, changes);

      const input = client.send.mock.calls[0][0].input;

      expect(input.ConditionExpression).toContain("(#status = :running OR #status = :retrying)");
    });

    it("rejects terminal progress status", async () => {
      await expect(
        repository.updateProgress(execution, {
          status: EXECUTION_STATUS.SUCCESS,
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });

      expect(client.send).not.toHaveBeenCalled();
    });

    it("rejects immutable field updates", async () => {
      await expect(
        repository.updateProgress(execution, {
          ...changes,
          jobId: "another-job",
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });

      expect(client.send).not.toHaveBeenCalled();
    });

    it("rejects missing ownership", async () => {
      await expect(
        repository.updateProgress({ ...execution, ownerToken: undefined }, changes),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("rejects invalid revision", async () => {
      await expect(
        repository.updateProgress({ ...execution, revision: 0 }, changes),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("maps conditional conflicts", async () => {
      client.send.mockRejectedValue(conditionalError());

      await expect(repository.updateProgress(execution, changes)).rejects.toMatchObject({
        code: ERROR_CODE.VERSION_CONFLICT,
      });
    });

    it("maps unexpected database errors", async () => {
      client.send.mockRejectedValue(new Error("Update failed"));

      await expect(repository.updateProgress(execution, changes)).rejects.toMatchObject({
        code: ERROR_CODE.DATABASE_ERROR,
      });
    });
  });

  describe("finalize", () => {
    it("finalizes a successful execution", async () => {
      const finalized = {
        ...execution,
        ...finalChanges,
        revision: 2,
      };

      client.send.mockResolvedValue({
        Attributes: finalized,
      });

      await expect(repository.finalize(execution, finalChanges)).resolves.toEqual(finalized);
    });

    it("finalizes a failed execution", async () => {
      const changes = {
        ...finalChanges,
        status: EXECUTION_STATUS.FAILED,
        httpStatusCode: 500,
        errorCode: "RETRY_EXHAUSTED",
        errorMessage: "HTTP execution failed",
        attemptCount: 3,
        retryCount: 2,
      };

      client.send.mockResolvedValue({
        Attributes: {
          ...execution,
          ...changes,
          revision: 2,
        },
      });

      const result = await repository.finalize(execution, changes);

      expect(result.status).toBe(EXECUTION_STATUS.FAILED);
      expect(result.retryCount).toBe(2);
    });

    it("rejects a non-terminal final status", async () => {
      await expect(
        repository.finalize(execution, {
          ...finalChanges,
          status: EXECUTION_STATUS.RUNNING,
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("rejects a missing finishedAt", async () => {
      await expect(
        repository.finalize(execution, {
          ...finalChanges,
          finishedAt: undefined,
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("rejects negative duration", async () => {
      await expect(
        repository.finalize(execution, {
          ...finalChanges,
          durationMs: -1,
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("requests the updated execution record", async () => {
      client.send.mockResolvedValue({});

      await repository.finalize(execution, finalChanges);

      expect(client.send.mock.calls[0][0].input.ReturnValues).toBe("ALL_NEW");
    });

    it("rejects immutable ownership updates", async () => {
      await expect(
        repository.finalize(execution, {
          ...finalChanges,
          ownerToken: "another-invocation",
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("maps finalization conflicts", async () => {
      client.send.mockRejectedValue(conditionalError());

      await expect(repository.finalize(execution, finalChanges)).rejects.toMatchObject({
        code: ERROR_CODE.VERSION_CONFLICT,
      });
    });
  });
});
