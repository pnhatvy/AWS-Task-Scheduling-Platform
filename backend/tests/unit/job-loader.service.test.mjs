import { beforeEach, describe, expect, it, vi } from "vitest";

import { JobLoaderService } from "../../shared/services/job-loader.service.mjs";

import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

import { JOB_STATUS, SCHEDULE_STATE } from "../../shared/constants/job-status.mjs";

import { AppError } from "../../shared/utils/app-error.mjs";

const config = {
  demoApiUrl: "https://example.invalid",
};

const validJob = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  name: "Health Check",
  version: 2,
  status: JOB_STATUS.ACTIVE,
  scheduleState: SCHEDULE_STATE.ENABLED,
  endpoint: "https://example.invalid/health",
  httpMethod: "GET",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 2,
    baseDelayMs: 1000,
  },
};

describe("JobLoaderService", () => {
  let repository;
  let service;

  beforeEach(() => {
    repository = {
      findById: vi.fn(),
    };

    service = new JobLoaderService({
      config,
      repository,
    });
  });

  it("loads an active and enabled job", async () => {
    repository.findById.mockResolvedValue(validJob);

    const result = await service.loadJob(validJob.jobId);

    expect(result).toMatchObject({
      jobId: validJob.jobId,
      version: 2,
      endpoint: validJob.endpoint,
      httpMethod: "GET",
      timeoutMs: 5000,
      retryPolicy: validJob.retryPolicy,
    });
  });

  it("reads the job using its identifier", async () => {
    repository.findById.mockResolvedValue(validJob);

    await service.loadJob(validJob.jobId);

    expect(repository.findById).toHaveBeenCalledOnce();

    expect(repository.findById).toHaveBeenCalledWith(validJob.jobId);
  });

  it("rejects a missing job", async () => {
    repository.findById.mockResolvedValue(null);

    await expect(service.loadJob(validJob.jobId)).rejects.toMatchObject({
      code: ERROR_CODE.JOB_NOT_FOUND,
    });
  });

  it("rejects a mismatched job identity", async () => {
    repository.findById.mockResolvedValue({
      ...validJob,
      jobId: "550e8400-e29b-41d4-a716-446655440001",
    });

    await expect(service.loadJob(validJob.jobId)).rejects.toMatchObject({
      code: ERROR_CODE.VALIDATION_ERROR,
    });
  });

  it.each([
    JOB_STATUS.CREATING,
    JOB_STATUS.UPDATING,
    JOB_STATUS.PAUSED,
    JOB_STATUS.DELETING,
    JOB_STATUS.DELETED,
    JOB_STATUS.ERROR,
  ])("rejects job status %s", async (status) => {
    repository.findById.mockResolvedValue({
      ...validJob,
      status,
    });

    await expect(service.loadJob(validJob.jobId)).rejects.toMatchObject({
      code: ERROR_CODE.INVALID_JOB_STATE,
    });
  });

  it.each([SCHEDULE_STATE.DISABLED, SCHEDULE_STATE.UNKNOWN, SCHEDULE_STATE.DELETED, undefined])(
    "rejects schedule state %s",
    async (scheduleState) => {
      repository.findById.mockResolvedValue({
        ...validJob,
        scheduleState,
      });

      await expect(service.loadJob(validJob.jobId)).rejects.toMatchObject({
        code: ERROR_CODE.INVALID_JOB_STATE,
      });
    },
  );

  it("rejects invalid stored configuration", async () => {
    repository.findById.mockResolvedValue({
      ...validJob,
      timeoutMs: 999999,
    });

    await expect(service.loadJob(validJob.jobId)).rejects.toMatchObject({
      code: ERROR_CODE.VALIDATION_ERROR,
    });
  });

  it("rejects unauthorized stored endpoints", async () => {
    repository.findById.mockResolvedValue({
      ...validJob,
      endpoint: "https://external.invalid/health",
    });

    await expect(service.loadJob(validJob.jobId)).rejects.toMatchObject({
      code: ERROR_CODE.ENDPOINT_NOT_ALLOWED,
    });
  });

  it("preserves database errors", async () => {
    const error = new AppError(ERROR_CODE.DATABASE_ERROR, "Database operation failed");

    repository.findById.mockRejectedValue(error);

    await expect(service.loadJob(validJob.jobId)).rejects.toBe(error);
  });

  it("returns only execution configuration", async () => {
    repository.findById.mockResolvedValue(validJob);

    const result = await service.loadJob(validJob.jobId);

    expect(result).not.toHaveProperty("name");
    expect(result).not.toHaveProperty("status");
    expect(result).not.toHaveProperty("scheduleState");
  });
});
