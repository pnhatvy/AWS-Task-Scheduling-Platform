import { beforeEach, describe, expect, it, vi } from "vitest";

import { createHandler } from "../../functions/worker/index.mjs";

import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

import { AppError } from "../../shared/utils/app-error.mjs";

const event = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  scheduledAt: "2026-12-17T07:00:00.000Z",
  schedulerExecutionId: "scheduler-001",
};

const context = {
  awsRequestId: "request-001",
  getRemainingTimeInMillis: () => 60000,
};

describe("Worker Handler", () => {
  let executionService;
  let logger;
  let handler;

  beforeEach(() => {
    executionService = {
      execute: vi.fn().mockResolvedValue({
        outcome: "COMPLETED",
        status: "SUCCESS",
      }),
    };

    logger = {
      error: vi.fn(),
    };

    handler = createHandler({
      executionService,
      logger,
    });
  });

  it("delegates event and context to Execution Service", async () => {
    await handler(event, context);

    expect(executionService.execute).toHaveBeenCalledExactlyOnceWith(event, context);
  });

  it("returns successful execution results", async () => {
    await expect(handler(event, context)).resolves.toEqual({
      outcome: "COMPLETED",
      status: "SUCCESS",
    });
  });

  it("returns failed business execution results", async () => {
    executionService.execute.mockResolvedValue({
      outcome: "COMPLETED",
      status: "FAILED",
    });

    await expect(handler(event, context)).resolves.toMatchObject({
      status: "FAILED",
    });

    expect(logger.error).not.toHaveBeenCalled();
  });

  it("returns skipped execution results", async () => {
    executionService.execute.mockResolvedValue({
      outcome: "SKIPPED",
      reason: "JOB_NOT_FOUND",
    });

    await expect(handler(event, context)).resolves.toMatchObject({
      outcome: "SKIPPED",
    });
  });

  it("propagates infrastructure errors", async () => {
    const error = new AppError(ERROR_CODE.DATABASE_ERROR, "Database unavailable");

    executionService.execute.mockRejectedValue(error);

    await expect(handler(event, context)).rejects.toBe(error);
  });

  it("logs sanitized application error details", async () => {
    executionService.execute.mockRejectedValue(
      new AppError(ERROR_CODE.DATABASE_ERROR, "private-error-details"),
    );

    await expect(handler(event, context)).rejects.toThrow();

    expect(logger.error).toHaveBeenCalledWith("Worker invocation failed", {
      requestId: "request-001",
      errorCode: ERROR_CODE.DATABASE_ERROR,
    });

    expect(JSON.stringify(logger.error.mock.calls)).not.toContain("private-error-details");
  });

  it("uses a fallback code for unexpected errors", async () => {
    executionService.execute.mockRejectedValue(new Error("Unexpected failure"));

    await expect(handler(event, context)).rejects.toThrow();

    expect(logger.error).toHaveBeenCalledWith("Worker invocation failed", {
      requestId: "request-001",
      errorCode: "INTERNAL_ERROR",
    });
  });

  it("handles errors without Lambda context", async () => {
    executionService.execute.mockRejectedValue(new Error("Missing context"));

    await expect(handler(event)).rejects.toThrow();

    expect(logger.error).toHaveBeenCalledWith("Worker invocation failed", {
      requestId: undefined,
      errorCode: "INTERNAL_ERROR",
    });
  });
});
