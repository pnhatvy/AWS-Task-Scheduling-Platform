import { beforeEach, describe, expect, it, vi } from "vitest";

import { ExecutionLifecycleService } from "../../shared/services/execution-lifecycle.service.mjs";

import { EXECUTION_STATUS, EXECUTION_CLAIM_RESULT } from "../../shared/constants/job-status.mjs";

import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";
import { AppError } from "../../shared/utils/app-error.mjs";

const now = Date.parse("2026-12-17T05:30:01.000Z");

const event = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  scheduledAt: "2026-12-17T05:30:00Z",
  schedulerExecutionId: "scheduler-001",
};

const job = {
  jobId: event.jobId,
  version: 2,
  endpoint: "https://example.invalid/health",
  httpMethod: "GET",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 2,
    baseDelayMs: 1000,
  },
};

const execution = {
  jobId: event.jobId,
  executionKey: "execution-key",
  executionId: "execution-id",
  ownerToken: "owner-001",
  status: EXECUTION_STATUS.RUNNING,
  revision: 1,
  attemptCount: 1,
  startedAt: "2026-12-17T05:30:00.000Z",
  updatedAt: "2026-12-17T05:30:00.000Z",
};

describe("ExecutionLifecycleService", () => {
  let repository;
  let service;

  beforeEach(() => {
    repository = {
      claim: vi.fn(),
      findByKey: vi.fn(),
      updateProgress: vi.fn(),
      finalize: vi.fn(),
    };

    service = new ExecutionLifecycleService({
      repository,
      clock: () => now,
      createOwnerToken: () => "owner-001",
    });
  });

  describe("begin", () => {
    it("claims a new execution", async () => {
      repository.claim.mockResolvedValue({
        claimed: true,
        execution,
      });

      await expect(service.begin(event, job)).resolves.toEqual({
        outcome: EXECUTION_CLAIM_RESULT.CLAIMED,
        execution,
      });
    });

    it("creates stable execution metadata", async () => {
      repository.claim.mockResolvedValue({
        claimed: true,
        execution,
      });

      await service.begin(event, job);

      expect(repository.claim).toHaveBeenCalledWith(
        expect.objectContaining({
          jobId: event.jobId,
          executionId: expect.stringMatching(/^[a-f0-9]{64}$/),
          ownerToken: "owner-001",
          jobVersion: 2,
          scheduleDelayMs: 1000,
          endpoint: job.endpoint,
          httpMethod: "GET",
        }),
      );
    });

    it("does not store the request body", async () => {
      repository.claim.mockResolvedValue({
        claimed: true,
        execution,
      });

      await service.begin(event, {
        ...job,
        requestBody: { value: "private-data" },
      });

      expect(repository.claim.mock.calls[0][0]).not.toHaveProperty("requestBody");
    });

    it("rejects an invalid event", async () => {
      await expect(service.begin({}, job)).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });

      expect(repository.claim).not.toHaveBeenCalled();
    });

    it("rejects a mismatched job ID", async () => {
      await expect(
        service.begin(event, {
          ...job,
          jobId: "another-job",
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });

      expect(repository.claim).not.toHaveBeenCalled();
    });

    it("reads an existing execution after duplicate claim", async () => {
      repository.claim.mockResolvedValue({
        claimed: false,
        execution: null,
      });

      repository.findByKey.mockResolvedValue(execution);

      const result = await service.begin(event, job);

      expect(result.outcome).toBe(EXECUTION_CLAIM_RESULT.ALREADY_RUNNING);

      expect(repository.findByKey).toHaveBeenCalledWith(event.jobId, expect.any(String));
    });

    it("preserves database claim errors", async () => {
      const error = new AppError(ERROR_CODE.DATABASE_ERROR, "Claim failed");

      repository.claim.mockRejectedValue(error);

      await expect(service.begin(event, job)).rejects.toBe(error);
    });
  });

  describe("classifyExistingExecution", () => {
    it.each([EXECUTION_STATUS.SUCCESS, EXECUTION_STATUS.FAILED])(
      "recognizes completed status %s",
      (status) => {
        const result = service.classifyExistingExecution({
          ...execution,
          status,
        });

        expect(result.outcome).toBe(EXECUTION_CLAIM_RESULT.ALREADY_COMPLETED);
      },
    );

    it.each([EXECUTION_STATUS.RUNNING, EXECUTION_STATUS.RETRYING])(
      "recognizes active status %s",
      (status) => {
        const result = service.classifyExistingExecution({
          ...execution,
          status,
        });

        expect(result.outcome).toBe(EXECUTION_CLAIM_RESULT.ALREADY_RUNNING);
      },
    );

    it.each([EXECUTION_STATUS.RUNNING, EXECUTION_STATUS.RETRYING])(
      "detects stale status %s",
      (status) => {
        const result = service.classifyExistingExecution({
          ...execution,
          status,
          updatedAt: new Date(now - 120000).toISOString(),
        });

        expect(result.outcome).toBe(EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED);
      },
    );

    it("detects invalid update timestamps", () => {
      const result = service.classifyExistingExecution({
        ...execution,
        updatedAt: "invalid-date",
      });

      expect(result.outcome).toBe(EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED);
    });

    it("detects future update timestamps", () => {
      const result = service.classifyExistingExecution({
        ...execution,
        updatedAt: new Date(now + 1000).toISOString(),
      });

      expect(result.outcome).toBe(EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED);
    });

    it("detects unknown execution states", () => {
      const result = service.classifyExistingExecution({
        ...execution,
        status: "UNKNOWN",
      });

      expect(result.outcome).toBe(EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED);
    });

    it("rejects an unverified execution", () => {
      expect(() => service.classifyExistingExecution(null)).toThrow(
        expect.objectContaining({
          code: ERROR_CODE.DATABASE_ERROR,
        }),
      );
    });
  });

  describe("markRunning", () => {
    it("records the next HTTP attempt", async () => {
      repository.updateProgress.mockResolvedValue({
        ...execution,
        attemptCount: 2,
        revision: 2,
      });

      const result = await service.markRunning(execution, 2);

      expect(repository.updateProgress).toHaveBeenCalledWith(execution, {
        status: EXECUTION_STATUS.RUNNING,
        attemptCount: 2,
      });

      expect(result.revision).toBe(2);
    });

    it.each([0, -1, 4, 1.5])("rejects invalid attempt count %s", async (attemptCount) => {
      await expect(service.markRunning(execution, attemptCount)).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("rejects skipped attempt numbers", async () => {
      await expect(service.markRunning(execution, 3)).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });
  });

  describe("markRetrying", () => {
    it("records retry state", async () => {
      repository.updateProgress.mockResolvedValue({
        ...execution,
        status: EXECUTION_STATUS.RETRYING,
      });

      await service.markRetrying(execution);

      expect(repository.updateProgress).toHaveBeenCalledWith(execution, {
        status: EXECUTION_STATUS.RETRYING,
        attemptCount: 1,
      });
    });

    it("rejects retry before the first attempt", async () => {
      await expect(
        service.markRetrying({
          ...execution,
          attemptCount: 0,
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.INVALID_JOB_STATE,
      });
    });

    it("rejects retry after completion", async () => {
      await expect(
        service.markRetrying({
          ...execution,
          status: EXECUTION_STATUS.SUCCESS,
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.INVALID_JOB_STATE,
      });
    });
  });

  describe("complete", () => {
    it("finalizes a successful execution", async () => {
      repository.finalize.mockResolvedValue({
        ...execution,
        status: EXECUTION_STATUS.SUCCESS,
      });

      await service.complete(execution, {
        status: EXECUTION_STATUS.SUCCESS,
        httpStatusCode: 200,
      });

      expect(repository.finalize).toHaveBeenCalledWith(execution, {
        status: EXECUTION_STATUS.SUCCESS,
        httpStatusCode: 200,
        attemptCount: 1,
        retryCount: 0,
        finishedAt: new Date(now).toISOString(),
        durationMs: 1000,
      });
    });

    it("calculates retry count correctly", async () => {
      await service.complete(
        { ...execution, attemptCount: 3 },
        {
          status: EXECUTION_STATUS.FAILED,
          httpStatusCode: 500,
          errorCode: "RETRY_EXHAUSTED",
          errorMessage: "HTTP request failed",
        },
      );

      expect(repository.finalize).toHaveBeenCalledWith(
        expect.any(Object),
        expect.objectContaining({
          attemptCount: 3,
          retryCount: 2,
        }),
      );
    });

    it("supports failure before an HTTP attempt", async () => {
      await service.complete(
        { ...execution, attemptCount: 0 },
        {
          status: EXECUTION_STATUS.FAILED,
          errorCode: "EXECUTION_TIME_BUDGET_EXCEEDED",
        },
      );

      expect(repository.finalize).toHaveBeenCalledWith(
        expect.any(Object),
        expect.objectContaining({
          attemptCount: 0,
          retryCount: 0,
        }),
      );
    });

    it("limits stored error message length", async () => {
      await service.complete(execution, {
        status: EXECUTION_STATUS.FAILED,
        errorCode: "NETWORK_ERROR",
        errorMessage: "a".repeat(1000),
      });

      expect(repository.finalize.mock.calls[0][1].errorMessage.length).toBe(500);
    });

    it("does not store the response body by default", async () => {
      await service.complete(execution, {
        status: EXECUTION_STATUS.SUCCESS,
        httpStatusCode: 200,
        responseBody: "private-response",
      });

      expect(repository.finalize.mock.calls[0][1]).not.toHaveProperty("responseBody");
    });

    it("rejects non-terminal result status", async () => {
      await expect(
        service.complete(execution, {
          status: EXECUTION_STATUS.RUNNING,
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("rejects success without an HTTP attempt", async () => {
      await expect(
        service.complete({ ...execution, attemptCount: 0 }, { status: EXECUTION_STATUS.SUCCESS }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("rejects invalid execution timing", async () => {
      await expect(
        service.complete(
          { ...execution, startedAt: "invalid-date" },
          { status: EXECUTION_STATUS.SUCCESS },
        ),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });

    it("preserves finalization conflicts", async () => {
      const error = new AppError(ERROR_CODE.VERSION_CONFLICT, "Execution state has changed");

      repository.finalize.mockRejectedValue(error);

      await expect(
        service.complete(execution, {
          status: EXECUTION_STATUS.SUCCESS,
        }),
      ).rejects.toBe(error);
    });
  });
});
