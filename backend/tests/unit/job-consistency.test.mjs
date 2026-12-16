import { describe, expect, it, vi } from "vitest";

import { JobService } from "../../shared/services/job.service.mjs";
import { AppError } from "../../shared/utils/app-error.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

const config = {
  region: "us-east-1",
  demoApiUrl: "https://example.com",
  scheduleGroup: "task-scheduling-group",
  maxActiveJobs: 10,
};

const input = {
  name: "Consistency Test Job",
  endpoint: "https://example.com/health",
  httpMethod: "GET",
  scheduleExpression: "rate(5 minutes)",
};

const scheduleArn =
  "arn:aws:scheduler:us-east-1:123456789012:schedule/task-scheduling-group/test-job";

function createFixture() {
  let storedJob = null;

  const persistUpdate = async (job, expectedVersion, expectedStatus) => {
    if (
      !storedJob ||
      storedJob.version !== expectedVersion ||
      storedJob.status !== expectedStatus
    ) {
      throw new AppError(ERROR_CODE.VERSION_CONFLICT, "Version conflict");
    }

    storedJob = {
      ...job,
      version: expectedVersion + 1,
      updatedAt: new Date().toISOString(),
    };

    return structuredClone(storedJob);
  };

  const persistDelete = async (job, expectedVersion) => {
    return persistUpdate(
      {
        ...job,
        status: "DELETED",
        deletedAt: new Date().toISOString(),
      },
      expectedVersion,
      "DELETING",
    );
  };

  const repository = {
    countActive: vi.fn().mockResolvedValue(0),

    create: vi.fn(async (job) => {
      storedJob = structuredClone(job);

      return structuredClone(storedJob);
    }),

    findById: vi.fn(async (jobId) => {
      if (storedJob?.jobId !== jobId) {
        return null;
      }

      return structuredClone(storedJob);
    }),

    update: vi.fn(persistUpdate),

    softDelete: vi.fn(persistDelete),
  };

  const scheduler = {
    createSchedule: vi.fn().mockResolvedValue({
      scheduleArn,
    }),

    updateSchedule: vi.fn().mockResolvedValue({
      scheduleArn,
    }),

    deleteSchedule: vi.fn().mockResolvedValue(undefined),
  };

  const service = new JobService({
    config,
    repository,
    scheduler,
  });

  return {
    service,
    repository,
    scheduler,
    persistUpdate,
    persistDelete,
    getStoredJob: () => structuredClone(storedJob),
  };
}

describe("Job-Schedule State Consistency", () => {
  it("CT01 - persists schedule metadata after creation", async () => {
    const { service, getStoredJob } = createFixture();

    const result = await service.createJob(input);

    expect(result).toMatchObject({
      status: "ACTIVE",
      scheduleState: "DISABLED",
      scheduleArn,
      version: 2,
    });

    expect(getStoredJob()).toEqual(result);
  });

  it("CT02 - maintains metadata and version after update", async () => {
    const { service, getStoredJob } = createFixture();

    const created = await service.createJob(input);

    const updated = await service.updateJob(created.jobId, {
      version: created.version,
      scheduleExpression: "rate(10 minutes)",
    });

    expect(updated).toMatchObject({
      status: "ACTIVE",
      scheduleState: "DISABLED",
      scheduleArn,
      scheduleExpression: "rate(10 minutes)",
      version: 4,
    });

    expect(getStoredJob()).toEqual(updated);
  });

  it("CT03 - persists deleted job and schedule states", async () => {
    const { service, scheduler, getStoredJob } = createFixture();

    const created = await service.createJob(input);

    await service.deleteJob(created.jobId);

    expect(getStoredJob()).toMatchObject({
      status: "DELETED",
      scheduleState: "DELETED",
      version: 4,
    });

    expect(scheduler.deleteSchedule).toHaveBeenCalledTimes(1);
  });

  it("CT04 - preserves SERVICE_UNAVAILABLE from scheduler", async () => {
    const { service, scheduler } = createFixture();

    const error = new Error("Throttled");

    error.name = "ThrottlingException";

    scheduler.createSchedule.mockRejectedValue(error);

    await expect(service.createJob(input)).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
      statusCode: 503,
    });
  });

  it("CT05 - records unknown schedule state on failure", async () => {
    const { service, scheduler, getStoredJob } = createFixture();

    scheduler.createSchedule.mockRejectedValue(new Error("Scheduler failure"));

    await expect(service.createJob(input)).rejects.toMatchObject({
      code: "SCHEDULER_ERROR",
    });

    expect(getStoredJob()).toMatchObject({
      status: "ERROR",
      scheduleState: "UNKNOWN",
      version: 2,
    });
  });

  it("CT06 - recovers a committed create finalization", async () => {
    const { service, repository, scheduler, persistUpdate, getStoredJob } = createFixture();

    repository.update.mockImplementationOnce(async (...args) => {
      await persistUpdate(...args);

      throw new Error("Response lost");
    });

    const result = await service.createJob(input);

    expect(result).toEqual(getStoredJob());

    expect(result.status).toBe("ACTIVE");

    expect(repository.findById).toHaveBeenCalledWith(result.jobId);

    expect(scheduler.deleteSchedule).not.toHaveBeenCalled();
  });

  it("CT07 - recovers a committed update finalization", async () => {
    const { service, repository, persistUpdate, getStoredJob } = createFixture();

    const created = await service.createJob(input);

    repository.update
      .mockImplementationOnce(persistUpdate)
      .mockImplementationOnce(async (...args) => {
        await persistUpdate(...args);

        throw new Error("Response lost");
      });

    const result = await service.updateJob(created.jobId, {
      version: created.version,
      name: "Updated Job",
    });

    expect(result).toEqual(getStoredJob());

    expect(result).toMatchObject({
      name: "Updated Job",
      status: "ACTIVE",
      scheduleState: "DISABLED",
      version: 4,
    });
  });

  it("CT08 - recovers a committed delete finalization", async () => {
    const { service, repository, persistDelete, getStoredJob } = createFixture();

    const created = await service.createJob(input);

    repository.softDelete.mockImplementationOnce(async (...args) => {
      await persistDelete(...args);

      throw new Error("Response lost");
    });

    await expect(service.deleteJob(created.jobId)).resolves.toBeUndefined();

    expect(getStoredJob()).toMatchObject({
      status: "DELETED",
      scheduleState: "DELETED",
      version: 4,
    });
  });

  it("CT09 - preserves schedule when finalization is unconfirmed", async () => {
    const { service, repository, scheduler, getStoredJob } = createFixture();

    const originalError = new Error("Database unavailable");

    repository.update.mockRejectedValue(originalError);

    await expect(service.createJob(input)).rejects.toBe(originalError);

    expect(getStoredJob()).toMatchObject({
      status: "CREATING",
      scheduleState: "UNKNOWN",
      version: 1,
    });

    expect(scheduler.deleteSchedule).not.toHaveBeenCalled();
  });

  it("CT10 - preserves scheduler error when error persistence fails", async () => {
    const { service, repository, scheduler, getStoredJob } = createFixture();

    const originalError = new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Scheduler unavailable");

    scheduler.createSchedule.mockRejectedValue(originalError);

    repository.update.mockRejectedValue(new Error("Database unavailable"));

    await expect(service.createJob(input)).rejects.toBe(originalError);

    expect(getStoredJob().status).toBe("CREATING");

    expect(scheduler.deleteSchedule).not.toHaveBeenCalled();
  });
});
