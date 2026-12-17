import { beforeEach, describe, expect, it, vi } from "vitest";

import { ExecutionService } from "../../shared/services/execution.service.mjs";

import { ERROR_CODE, EXECUTION_ERROR_CODE } from "../../shared/constants/error-codes.mjs";

import {
  EXECUTION_CLAIM_RESULT,
  EXECUTION_STATUS,
  HTTP_RESULT_TYPE,
} from "../../shared/constants/job-status.mjs";

import { AppError } from "../../shared/utils/app-error.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const executionId = "a".repeat(64);
const scheduledAt = "2026-12-17T07:00:00.000Z";

const event = {
  jobId,
  scheduledAt,
  schedulerExecutionId: "scheduler-001",
};

const baseJob = {
  jobId,
  version: 2,
  endpoint: "https://example.invalid/demo/health",
  httpMethod: "GET",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 2,
    baseDelayMs: 1000,
  },
};

const initialExecution = {
  jobId,
  executionId,
  executionKey: `${scheduledAt}#${executionId}`,
  scheduledAt,
  startedAt: scheduledAt,
  updatedAt: scheduledAt,
  ownerToken: "owner-001",
  revision: 1,
  status: EXECUTION_STATUS.RUNNING,
  attemptCount: 0,
};

function httpResponse(statusCode) {
  return {
    type: HTTP_RESULT_TYPE.RESPONSE,
    httpStatusCode: statusCode,
    durationMs: 100,
  };
}

function transportFailure(type) {
  return {
    type,
    httpStatusCode: null,
    durationMs: 5000,
  };
}

describe("Execution Service Integration", () => {
  let jobLoader;
  let lifecycle;
  let httpService;
  let dlqService;
  let wait;
  let logger;
  let context;
  let service;

  beforeEach(() => {
    jobLoader = {
      loadJob: vi.fn().mockResolvedValue({
        ...baseJob,
        retryPolicy: { ...baseJob.retryPolicy },
      }),
    };

    lifecycle = {
      begin: vi.fn().mockResolvedValue({
        outcome: EXECUTION_CLAIM_RESULT.CLAIMED,
        execution: { ...initialExecution },
      }),

      markRunning: vi.fn().mockImplementation(async (execution, attemptCount) => ({
        ...execution,
        status: EXECUTION_STATUS.RUNNING,
        attemptCount,
        revision: execution.revision + 1,
      })),

      markRetrying: vi.fn().mockImplementation(async (execution) => ({
        ...execution,
        status: EXECUTION_STATUS.RETRYING,
        revision: execution.revision + 1,
      })),

      complete: vi.fn().mockImplementation(async (execution, result) => ({
        ...execution,
        ...result,
        retryCount: Math.max(0, execution.attemptCount - 1),
        finishedAt: "2026-12-17T07:00:05.000Z",
        durationMs: 5000,
        revision: execution.revision + 1,
      })),
    };

    httpService = {
      execute: vi.fn().mockResolvedValue(httpResponse(200)),
    };

    dlqService = {
      sendFailedExecution: vi.fn().mockResolvedValue({
        delivered: true,
        messageId: "message-001",
      }),
    };

    wait = vi.fn().mockResolvedValue(undefined);

    logger = {
      info: vi.fn(),
      warn: vi.fn(),
      error: vi.fn(),
    };

    context = {
      awsRequestId: "request-001",
      getRemainingTimeInMillis: vi.fn().mockReturnValue(60000),
    };

    service = new ExecutionService({
      jobLoader,
      lifecycle,
      httpService,
      dlqService,
      wait,
      logger,
    });
  });

  it("IT01 - completes a successful GET", async () => {
    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      outcome: "COMPLETED",
      status: "SUCCESS",
      attemptCount: 1,
      retryCount: 0,
      httpStatusCode: 200,
      dlqDelivery: "NOT_REQUIRED",
    });

    expect(httpService.execute).toHaveBeenCalledOnce();

    expect(dlqService.sendFailedExecution).not.toHaveBeenCalled();

    expect(wait).not.toHaveBeenCalled();
  });

  it("IT02 - succeeds after a retry", async () => {
    httpService.execute
      .mockResolvedValueOnce(httpResponse(503))
      .mockResolvedValueOnce(httpResponse(200));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "SUCCESS",
      attemptCount: 2,
      retryCount: 1,
    });

    expect(wait).toHaveBeenCalledExactlyOnceWith(1000);

    expect(lifecycle.markRetrying).toHaveBeenCalledOnce();
  });

  it("IT03 - exhausts retries and sends DLQ", async () => {
    httpService.execute.mockResolvedValue(httpResponse(500));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      attemptCount: 3,
      retryCount: 2,
      httpStatusCode: 500,
      errorCode: EXECUTION_ERROR_CODE.RETRY_EXHAUSTED,
      dlqDelivery: "DELIVERED",
    });

    expect(wait.mock.calls).toEqual([[1000], [2000]]);

    expect(httpService.execute).toHaveBeenCalledTimes(3);

    expect(dlqService.sendFailedExecution).toHaveBeenCalledOnce();
  });

  it("IT04 - does not retry HTTP 400", async () => {
    httpService.execute.mockResolvedValue(httpResponse(400));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      attemptCount: 1,
      retryCount: 0,
      errorCode: EXECUTION_ERROR_CODE.HTTP_CLIENT_ERROR,
    });

    expect(wait).not.toHaveBeenCalled();
  });

  it("IT05 - completes a successful POST", async () => {
    jobLoader.loadJob.mockResolvedValue({
      ...baseJob,
      httpMethod: "POST",
      endpoint: "https://example.invalid/demo/reports",
      requestBody: { reportType: "daily-summary" },
    });

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "SUCCESS",
      attemptCount: 1,
    });

    expect(httpService.execute).toHaveBeenCalledWith(
      expect.objectContaining({
        httpMethod: "POST",
      }),
      executionId,
    );
  });

  it("IT06 - does not retry failed POST", async () => {
    jobLoader.loadJob.mockResolvedValue({
      ...baseJob,
      httpMethod: "POST",
    });

    httpService.execute.mockResolvedValue(httpResponse(503));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      attemptCount: 1,
      retryCount: 0,
      errorCode: EXECUTION_ERROR_CODE.HTTP_SERVER_ERROR,
    });

    expect(wait).not.toHaveBeenCalled();
  });

  it("IT07 - retries an HTTP timeout", async () => {
    httpService.execute
      .mockResolvedValueOnce(transportFailure(HTTP_RESULT_TYPE.TIMEOUT))
      .mockResolvedValueOnce(httpResponse(200));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "SUCCESS",
      attemptCount: 2,
      retryCount: 1,
    });
  });

  it("IT08 - retries a network failure", async () => {
    httpService.execute
      .mockResolvedValueOnce(transportFailure(HTTP_RESULT_TYPE.NETWORK_ERROR))
      .mockResolvedValueOnce(httpResponse(200));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "SUCCESS",
      attemptCount: 2,
    });
  });

  it("IT09 - respects zero configured retries", async () => {
    jobLoader.loadJob.mockResolvedValue({
      ...baseJob,
      retryPolicy: {
        maxRetries: 0,
        baseDelayMs: 1000,
      },
    });

    httpService.execute.mockResolvedValue(httpResponse(500));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      attemptCount: 1,
      retryCount: 0,
    });

    expect(wait).not.toHaveBeenCalled();
  });

  it.each([
    ["IT10", ERROR_CODE.JOB_NOT_FOUND],
    ["IT11", ERROR_CODE.INVALID_JOB_STATE],
  ])("%s - skips unavailable jobs", async (_, code) => {
    jobLoader.loadJob.mockRejectedValue(new AppError(code, "Job unavailable"));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      outcome: "SKIPPED",
      reason: code,
    });

    expect(lifecycle.begin).not.toHaveBeenCalled();
    expect(httpService.execute).not.toHaveBeenCalled();

    expect(dlqService.sendFailedExecution).not.toHaveBeenCalled();
  });

  it.each([
    ["IT12", EXECUTION_CLAIM_RESULT.ALREADY_COMPLETED],
    ["IT13", EXECUTION_CLAIM_RESULT.ALREADY_RUNNING],
    ["IT14", EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED],
  ])("%s - does not replay existing executions", async (_, outcome) => {
    lifecycle.begin.mockResolvedValue({
      outcome,
      execution: initialExecution,
    });

    const result = await service.execute(event, context);

    expect(result.outcome).toBe(outcome);

    expect(httpService.execute).not.toHaveBeenCalled();
    expect(lifecycle.complete).not.toHaveBeenCalled();

    expect(dlqService.sendFailedExecution).not.toHaveBeenCalled();

    if (outcome === EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED) {
      expect(logger.warn).toHaveBeenCalledOnce();
    }
  });

  it("IT15 - stops before the first attempt when time is insufficient", async () => {
    context.getRemainingTimeInMillis.mockReturnValue(12000);

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      attemptCount: 0,
      errorCode: EXECUTION_ERROR_CODE.EXECUTION_TIME_BUDGET_EXCEEDED,
    });

    expect(httpService.execute).not.toHaveBeenCalled();
    expect(lifecycle.markRunning).not.toHaveBeenCalled();
  });

  it("IT16 - stops when time is insufficient for retry", async () => {
    context.getRemainingTimeInMillis
      .mockReturnValueOnce(60000)
      .mockReturnValueOnce(55000)
      .mockReturnValue(15000);

    httpService.execute.mockResolvedValue(httpResponse(503));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      attemptCount: 1,
      errorCode: EXECUTION_ERROR_CODE.EXECUTION_TIME_BUDGET_EXCEEDED,
    });

    expect(wait).not.toHaveBeenCalled();
  });

  it("IT17 - preserves FAILED when DLQ delivery fails", async () => {
    httpService.execute.mockResolvedValue(httpResponse(400));

    dlqService.sendFailedExecution.mockRejectedValue(new Error("SQS unavailable"));

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      dlqDelivery: "UNCONFIRMED",
    });

    expect(lifecycle.complete).toHaveBeenCalledOnce();
    expect(logger.error).toHaveBeenCalledOnce();
  });

  it("IT18 - propagates database loading failure", async () => {
    const error = new AppError(ERROR_CODE.DATABASE_ERROR, "Database unavailable");

    jobLoader.loadJob.mockRejectedValue(error);

    await expect(service.execute(event, context)).rejects.toBe(error);

    expect(httpService.execute).not.toHaveBeenCalled();
  });

  it("IT19 - does not execute HTTP when claim fails", async () => {
    lifecycle.begin.mockRejectedValue(new AppError(ERROR_CODE.DATABASE_ERROR, "Claim failed"));

    await expect(service.execute(event, context)).rejects.toMatchObject({
      code: ERROR_CODE.DATABASE_ERROR,
    });

    expect(httpService.execute).not.toHaveBeenCalled();
  });

  it("IT20 - does not send DLQ before finalization", async () => {
    httpService.execute.mockResolvedValue(httpResponse(400));

    lifecycle.complete.mockRejectedValue(
      new AppError(ERROR_CODE.DATABASE_ERROR, "Finalization failed"),
    );

    await expect(service.execute(event, context)).rejects.toMatchObject({
      code: ERROR_CODE.DATABASE_ERROR,
    });

    expect(dlqService.sendFailedExecution).not.toHaveBeenCalled();
  });

  it("IT21 - rejects invalid scheduler events", async () => {
    await expect(service.execute({ jobId }, context)).rejects.toMatchObject({
      code: ERROR_CODE.VALIDATION_ERROR,
    });

    expect(jobLoader.loadJob).not.toHaveBeenCalled();
  });

  it("IT22 - rejects missing Lambda context", async () => {
    await expect(service.execute(event)).rejects.toMatchObject({
      code: ERROR_CODE.VALIDATION_ERROR,
    });

    expect(jobLoader.loadJob).not.toHaveBeenCalled();
  });

  it("IT23 - finalizes before sending DLQ", async () => {
    httpService.execute.mockResolvedValue(httpResponse(400));

    await service.execute(event, context);

    expect(lifecycle.complete.mock.invocationCallOrder[0]).toBeLessThan(
      dlqService.sendFailedExecution.mock.invocationCallOrder[0],
    );

    expect(dlqService.sendFailedExecution).toHaveBeenCalledWith(
      expect.objectContaining({
        status: "FAILED",
        finishedAt: expect.any(String),
      }),
    );
  });

  it("IT24 - checks time again after recording attempt", async () => {
    context.getRemainingTimeInMillis.mockReturnValueOnce(60000).mockReturnValue(12000);

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      errorCode: EXECUTION_ERROR_CODE.EXECUTION_TIME_BUDGET_EXCEEDED,
    });

    expect(lifecycle.markRunning).toHaveBeenCalledOnce();
    expect(httpService.execute).not.toHaveBeenCalled();
  });

  it("IT25 - checks time again after retry backoff", async () => {
    httpService.execute.mockResolvedValue(httpResponse(503));

    wait.mockImplementation(async () => {
      context.getRemainingTimeInMillis.mockReturnValue(12000);
    });

    const result = await service.execute(event, context);

    expect(result).toMatchObject({
      status: "FAILED",
      attemptCount: 1,
      errorCode: EXECUTION_ERROR_CODE.EXECUTION_TIME_BUDGET_EXCEEDED,
    });

    expect(httpService.execute).toHaveBeenCalledOnce();
    expect(wait).toHaveBeenCalledOnce();
  });
});
