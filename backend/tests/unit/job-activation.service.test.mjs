import { describe, expect, it, vi } from "vitest";

import { JobService } from "../../shared/services/job.service.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const currentJob = {
  jobId,
  version: 2,
  status: "ACTIVE",
  scheduleState: "DISABLED",
  scheduleArn: "arn:example:schedule",
};

function setup(job = currentJob) {
  const repository = {
    findById: vi.fn().mockResolvedValue(job),
    update: vi.fn(async (next, expectedVersion) => ({
      ...next,
      version: expectedVersion + 1,
    })),
  };

  const scheduler = {
    setScheduleState: vi.fn().mockResolvedValue({
      scheduleArn: "arn:example:schedule",
    }),
  };

  return {
    repository,
    scheduler,
    service: new JobService({ config: {}, repository, scheduler }),
  };
}

describe("JobService.activateJob", () => {
  it("transitions through ACTIVATING before enabling the schedule", async () => {
    const { service, repository, scheduler } = setup();

    const result = await service.activateJob(jobId, 2);

    expect(repository.update).toHaveBeenCalledTimes(2);

    expect(repository.update.mock.calls[0]).toEqual([
      expect.objectContaining({
        status: "ACTIVATING",
        scheduleState: "ENABLED",
      }),
      2,
      "ACTIVE",
    ]);

    expect(scheduler.setScheduleState).toHaveBeenCalledWith(
      expect.objectContaining({
        status: "ACTIVATING",
        version: 3,
      }),
      "ENABLED",
    );

    expect(repository.update.mock.calls[1]).toEqual([
      expect.objectContaining({
        status: "ACTIVE",
        scheduleState: "ENABLED",
      }),
      3,
      "ACTIVATING",
    ]);

    expect(result.version).toBe(4);
    expect(result.status).toBe("ACTIVE");
  });

  it("rejects a stale version before changing anything", async () => {
    const { service, repository, scheduler } = setup();

    await expect(service.activateJob(jobId, 1)).rejects.toMatchObject({
      code: "VERSION_CONFLICT",
    });

    expect(repository.update).not.toHaveBeenCalled();
    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
  });

  it("rejects a job whose schedule is already enabled", async () => {
    const { service, repository, scheduler } = setup({
      ...currentJob,
      scheduleState: "ENABLED",
    });

    await expect(service.activateJob(jobId, 2)).rejects.toMatchObject({
      code: "INVALID_JOB_STATE",
    });

    expect(repository.update).not.toHaveBeenCalled();
    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
  });

  it("does not call Scheduler when the first conditional write fails", async () => {
    const { service, repository, scheduler } = setup();

    const error = new Error("Conditional write failed");
    repository.update.mockRejectedValueOnce(error);

    await expect(service.activateJob(jobId, 2)).rejects.toBe(error);

    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
  });

  it("does not blindly finalize or delete a schedule after an uncertain Scheduler error", async () => {
    const { service, repository, scheduler } = setup();

    const error = new Error("Scheduler response unavailable");
    scheduler.setScheduleState.mockRejectedValueOnce(error);

    const log = vi.spyOn(console, "error").mockImplementation(() => {});

    try {
      await expect(service.activateJob(jobId, 2)).rejects.toBe(error);
    } finally {
      log.mockRestore();
    }

    expect(repository.update).toHaveBeenCalledTimes(1);
    expect(scheduler.setScheduleState).toHaveBeenCalledTimes(1);
  });

  it("recovers when final write succeeded but its response was lost", async () => {
    const { service, repository } = setup();

    repository.update
      .mockImplementationOnce(async (next, expectedVersion) => ({
        ...next,
        version: expectedVersion + 1,
      }))
      .mockRejectedValueOnce(new Error("Final write response lost"));

    repository.findById.mockResolvedValueOnce(currentJob).mockResolvedValueOnce({
      ...currentJob,
      version: 4,
      status: "ACTIVE",
      scheduleState: "ENABLED",
      scheduleArn: "arn:example:schedule",
    });

    const result = await service.activateJob(jobId, 2);

    expect(result.version).toBe(4);
    expect(result.status).toBe("ACTIVE");
    expect(result.scheduleState).toBe("ENABLED");
    expect(repository.findById).toHaveBeenCalledTimes(2);
  });

  it("keeps the original error when final state cannot be confirmed", async () => {
    const { service, repository } = setup();

    const originalError = new Error("Final write response unavailable");

    repository.update
      .mockImplementationOnce(async (next, expectedVersion) => ({
        ...next,
        version: expectedVersion + 1,
      }))
      .mockRejectedValueOnce(originalError);

    repository.findById.mockResolvedValueOnce(currentJob).mockResolvedValueOnce({
      ...currentJob,
      version: 3,
      status: "ACTIVATING",
      scheduleState: "ENABLED",
    });

    const log = vi.spyOn(console, "error").mockImplementation(() => {});

    try {
      await expect(service.activateJob(jobId, 2)).rejects.toBe(originalError);
    } finally {
      log.mockRestore();
    }

    expect(repository.update).toHaveBeenCalledTimes(2);
    expect(repository.findById).toHaveBeenCalledTimes(2);
  });

  it("does not call Scheduler if the first write response is lost", async () => {
    const { service, repository, scheduler } = setup();

    const originalError = new Error("Initial write response lost");
    repository.update.mockRejectedValueOnce(originalError);

    await expect(service.activateJob(jobId, 2)).rejects.toBe(originalError);

    expect(repository.update).toHaveBeenCalledTimes(1);
    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
  });

  it("recovers when final write succeeded but its response was lost", async () => {
    const { service, repository } = setup();

    repository.update
      .mockImplementationOnce(async (next, expectedVersion) => ({
        ...next,
        version: expectedVersion + 1,
      }))
      .mockRejectedValueOnce(new Error("Final write response lost"));

    repository.findById.mockResolvedValueOnce(currentJob).mockResolvedValueOnce({
      ...currentJob,
      version: 4,
      status: "ACTIVE",
      scheduleState: "ENABLED",
      scheduleArn: "arn:example:schedule",
    });

    const result = await service.activateJob(jobId, 2);

    expect(result.version).toBe(4);
    expect(result.status).toBe("ACTIVE");
    expect(result.scheduleState).toBe("ENABLED");
    expect(repository.findById).toHaveBeenCalledTimes(2);
  });

  it("keeps the original error when final state cannot be confirmed", async () => {
    const { service, repository } = setup();

    const originalError = new Error("Final write response unavailable");

    repository.update
      .mockImplementationOnce(async (next, expectedVersion) => ({
        ...next,
        version: expectedVersion + 1,
      }))
      .mockRejectedValueOnce(originalError);

    repository.findById.mockResolvedValueOnce(currentJob).mockResolvedValueOnce({
      ...currentJob,
      version: 3,
      status: "ACTIVATING",
      scheduleState: "ENABLED",
    });

    const log = vi.spyOn(console, "error").mockImplementation(() => {});

    try {
      await expect(service.activateJob(jobId, 2)).rejects.toBe(originalError);
    } finally {
      log.mockRestore();
    }

    expect(repository.update).toHaveBeenCalledTimes(2);
    expect(repository.findById).toHaveBeenCalledTimes(2);
  });

  it("does not call Scheduler if the first write response is lost", async () => {
    const { service, repository, scheduler } = setup();

    const originalError = new Error("Initial write response lost");
    repository.update.mockRejectedValueOnce(originalError);

    await expect(service.activateJob(jobId, 2)).rejects.toBe(originalError);

    expect(repository.update).toHaveBeenCalledTimes(1);
    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
  });
});
