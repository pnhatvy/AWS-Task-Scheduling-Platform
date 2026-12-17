import { describe, expect, it, vi } from "vitest";

import { JobService } from "../../shared/services/job.service.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

describe("Job update with enabled schedule", () => {
  it("rejects an update before changing the job or schedule", async () => {
    const repository = {
      findById: vi.fn().mockResolvedValue({
        jobId,
        version: 2,
        status: "ACTIVE",
        scheduleState: "ENABLED",
      }),
      update: vi.fn(),
    };

    const scheduler = {
      updateSchedule: vi.fn(),
    };

    const service = new JobService({
      config: {},
      repository,
      scheduler,
    });

    await expect(service.updateJob(jobId, { version: 2, name: "Updated" })).rejects.toMatchObject({
      code: "INVALID_JOB_STATE",
    });

    expect(repository.update).not.toHaveBeenCalled();
    expect(scheduler.updateSchedule).not.toHaveBeenCalled();
  });
  it.each(["UNKNOWN", undefined])(
    "rejects an update when schedule state is %s",
    async (scheduleState) => {
      const repository = {
        findById: vi.fn().mockResolvedValue({
          jobId,
          version: 2,
          status: "ACTIVE",
          scheduleState,
        }),
        update: vi.fn(),
      };

      const scheduler = {
        updateSchedule: vi.fn(),
      };

      const service = new JobService({
        config: {},
        repository,
        scheduler,
      });

      await expect(service.updateJob(jobId, { version: 2, name: "Updated" })).rejects.toMatchObject(
        {
          code: "INVALID_JOB_STATE",
        },
      );

      expect(repository.update).not.toHaveBeenCalled();
      expect(scheduler.updateSchedule).not.toHaveBeenCalled();
    },
  );
});
