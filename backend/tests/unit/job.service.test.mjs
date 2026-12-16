import { beforeEach, describe, expect, it, vi } from "vitest";

import { JobService } from "../../shared/services/job.service.mjs";
import { SchedulerService } from "../../shared/services/scheduler.service.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const config = {
  demoApiUrl: "https://example.invalid",
  scheduleGroup: "test-schedules",
  maxActiveJobs: 10,
};

const input = {
  name: "Daily Report",
  endpoint: "https://example.invalid/health",
  httpMethod: "GET",
  scheduleExpression: "rate(5 minutes)",
};

describe("Job Service", () => {
  let repository;
  let scheduler;
  let service;

  beforeEach(() => {
    repository = {
      create: vi.fn().mockResolvedValue(undefined),
      findById: vi.fn(),
      list: vi.fn(),
      countActive: vi.fn().mockResolvedValue(0),
      update: vi.fn().mockImplementation(async (job, version) => ({
        ...job,
        version: version + 1,
      })),
    };

    scheduler = {
      createSchedule: vi.fn().mockResolvedValue(undefined),
      updateSchedule: vi.fn().mockResolvedValue(undefined),
      deleteSchedule: vi.fn().mockResolvedValue(undefined),
    };

    service = new JobService({
      config,
      repository,
      scheduler,
    });
  });

  it("creates an active job", async () => {
    const result = await service.createJob(input);

    expect(result.status).toBe("ACTIVE");
    expect(result.jobId).toBeDefined();
    expect(result.version).toBe(2);
    expect(result.scheduleGroup).toBe("test-schedules");
  });

  it("stores the job before creating its schedule", async () => {
    await service.createJob(input);

    expect(repository.create).toHaveBeenCalledWith(
      expect.objectContaining({
        status: "CREATING",
        version: 1,
      }),
    );

    expect(repository.create.mock.invocationCallOrder[0]).toBeLessThan(
      scheduler.createSchedule.mock.invocationCallOrder[0],
    );
  });

  it("rejects invalid input before accessing DynamoDB", async () => {
    await expect(service.createJob({ ...input, name: "" })).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(repository.countActive).not.toHaveBeenCalled();
    expect(repository.create).not.toHaveBeenCalled();
  });

  it("rejects jobs when the active limit is reached", async () => {
    repository.countActive.mockResolvedValue(10);

    await expect(service.createJob(input)).rejects.toMatchObject({
      code: "JOB_LIMIT_EXCEEDED",
    });

    expect(repository.create).not.toHaveBeenCalled();
  });

  it("does not create a schedule if database creation fails", async () => {
    repository.create.mockRejectedValue(new Error("Database failure"));

    await expect(service.createJob(input)).rejects.toThrow();

    expect(scheduler.createSchedule).not.toHaveBeenCalled();
  });

  it("marks the job as ERROR when schedule creation fails", async () => {
    scheduler.createSchedule.mockRejectedValue(new Error("Scheduler failure"));

    await expect(service.createJob(input)).rejects.toMatchObject({
      code: "SCHEDULER_ERROR",
    });

    expect(repository.update).toHaveBeenCalledWith(
      expect.objectContaining({
        status: "ERROR",
        lastError: "Schedule creation failed",
      }),
      1,
      "CREATING",
    );
  });

  it("compensates when final database update fails", async () => {
    repository.update.mockRejectedValue(new Error("Database update failed"));

    await expect(service.createJob(input)).rejects.toThrow();

    expect(scheduler.deleteSchedule).toHaveBeenCalledTimes(1);
  });

  it("retrieves an existing job", async () => {
    const job = {
      jobId,
      status: "ACTIVE",
    };

    repository.findById.mockResolvedValue(job);

    expect(await service.getJob(jobId)).toEqual(job);
  });

  it("rejects a missing job", async () => {
    repository.findById.mockResolvedValue(null);

    await expect(service.getJob(jobId)).rejects.toMatchObject({
      code: "JOB_NOT_FOUND",
    });
  });

  it("hides deleted jobs", async () => {
    repository.findById.mockResolvedValue({
      jobId,
      status: "DELETED",
    });

    await expect(service.getJob(jobId)).rejects.toMatchObject({
      code: "JOB_NOT_FOUND",
    });
  });

  it("rejects an invalid job ID", async () => {
    await expect(service.getJob("invalid-id")).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(repository.findById).not.toHaveBeenCalled();
  });

  it("lists jobs using default pagination", async () => {
    repository.list.mockResolvedValue({
      items: [],
      nextCursor: null,
    });

    expect(await service.listJobs()).toEqual({
      items: [],
      nextCursor: null,
    });

    expect(repository.list).toHaveBeenCalledWith({
      limit: 20,
      cursor: undefined,
    });
  });

  it("supports a custom pagination limit", async () => {
    repository.list.mockResolvedValue({
      items: [],
      nextCursor: null,
    });

    await service.listJobs({ limit: "50" });

    expect(repository.list).toHaveBeenCalledWith({
      limit: 50,
      cursor: undefined,
    });
  });

  it("rejects invalid pagination parameters", async () => {
    await expect(service.listJobs({ limit: "101" })).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(repository.list).not.toHaveBeenCalled();
  });
});

describe("Scheduler Service Placeholder", () => {
  it.each(["createSchedule", "updateSchedule", "deleteSchedule"])(
    "does not simulate success for %s",
    async (method) => {
      const scheduler = new SchedulerService();

      await expect(scheduler[method]()).rejects.toMatchObject({
        code: "SERVICE_UNAVAILABLE",
      });
    },
  );
});
