import { describe, expect, it, vi } from "vitest";

import { JobService } from "../../shared/services/job.service.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const activatingJob = {
  jobId,
  version: 3,
  status: "ACTIVATING",
  scheduleState: "ENABLED",
  scheduleArn: "arn:example:schedule",
};

function setup(job = activatingJob) {
  const repository = {
    findById: vi.fn().mockResolvedValue(job),
    update: vi.fn(),
  };

  const scheduler = {
    getSchedule: vi.fn().mockResolvedValue({
      scheduleArn: "arn:example:schedule",
      state: "ENABLED",
    }),
    setScheduleState: vi.fn(),
  };

  return {
    repository,
    scheduler,
    service: new JobService({ config: {}, repository, scheduler }),
  };
}

describe("Job activation inspection", () => {
  it("reports actual schedule state without modifying anything", async () => {
    const { service, repository, scheduler } = setup();

    const result = await service.inspectActivation(jobId);

    expect(result).toEqual({
      jobId,
      version: 3,
      jobStatus: "ACTIVATING",
      desiredScheduleState: "ENABLED",
      actualScheduleState: "ENABLED",
      arnMatches: true,
    });

    expect(repository.update).not.toHaveBeenCalled();
    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
  });

  it("reports a schedule that is still disabled", async () => {
    const { service, scheduler } = setup();

    scheduler.getSchedule.mockResolvedValue({
      scheduleArn: "arn:example:schedule",
      state: "DISABLED",
    });

    const result = await service.inspectActivation(jobId);

    expect(result.actualScheduleState).toBe("DISABLED");
    expect(result.arnMatches).toBe(true);
  });

  it("reports an ARN mismatch", async () => {
    const { service, scheduler } = setup();

    scheduler.getSchedule.mockResolvedValue({
      scheduleArn: "arn:example:different",
      state: "ENABLED",
    });

    const result = await service.inspectActivation(jobId);

    expect(result.arnMatches).toBe(false);
  });

  it("rejects a job that is not activating", async () => {
    const { service, scheduler } = setup({
      ...activatingJob,
      status: "ACTIVE",
    });

    await expect(service.inspectActivation(jobId)).rejects.toMatchObject({
      code: "INVALID_JOB_STATE",
    });

    expect(scheduler.getSchedule).not.toHaveBeenCalled();
  });

  it("propagates an error if Scheduler cannot be read", async () => {
    const { service, repository, scheduler } = setup();

    const error = new Error("Scheduler read failed");
    scheduler.getSchedule.mockRejectedValue(error);

    await expect(service.inspectActivation(jobId)).rejects.toBe(error);

    expect(repository.update).not.toHaveBeenCalled();
    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
  });
});
