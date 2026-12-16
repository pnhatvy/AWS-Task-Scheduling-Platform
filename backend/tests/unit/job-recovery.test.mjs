import { describe, expect, it, vi } from "vitest";

import { recoverFinalizedJob } from "../../shared/utils/job-recovery.mjs";

const finalizedJob = {
  jobId: "test-job",
  version: 2,
  status: "ACTIVE",
  scheduleState: "DISABLED",
  scheduleArn: "test-schedule-arn",
};

function createFixture() {
  const repository = {
    findById: vi.fn().mockResolvedValue(finalizedJob),
  };

  const originalError = new Error("Database write failed");

  const options = {
    repository,
    jobId: finalizedJob.jobId,
    expectedVersion: 2,
    expectedStatus: "ACTIVE",
    expectedScheduleState: "DISABLED",
    expectedScheduleArn: "test-schedule-arn",
    operation: "create",
    originalError,
  };

  return { repository, originalError, options };
}

describe("Job Recovery Utility", () => {
  it("recovers a confirmed finalized job", async () => {
    const { options, repository } = createFixture();

    await expect(recoverFinalizedJob(options)).resolves.toEqual(finalizedJob);

    expect(repository.findById).toHaveBeenCalledWith(finalizedJob.jobId);
  });

  it.each([
    { version: 1 },
    { status: "CREATING" },
    { scheduleState: "UNKNOWN" },
    { scheduleArn: "different-arn" },
  ])("rejects mismatched job state: %j", async (changes) => {
    const { options, repository, originalError } = createFixture();

    repository.findById.mockResolvedValue({
      ...finalizedJob,
      ...changes,
    });

    await expect(recoverFinalizedJob(options)).rejects.toBe(originalError);
  });

  it("rejects a missing job", async () => {
    const { options, repository, originalError } = createFixture();

    repository.findById.mockResolvedValue(null);

    await expect(recoverFinalizedJob(options)).rejects.toBe(originalError);
  });

  it("preserves the original error when recovery read fails", async () => {
    const { options, repository, originalError } = createFixture();

    repository.findById.mockRejectedValue(new Error("Read failed"));

    await expect(recoverFinalizedJob(options)).rejects.toBe(originalError);
  });

  it("recovers a confirmed deleted job", async () => {
    const { options, repository } = createFixture();

    const deletedJob = {
      ...finalizedJob,
      version: 4,
      status: "DELETED",
      scheduleState: "DELETED",
    };

    repository.findById.mockResolvedValue(deletedJob);

    await expect(
      recoverFinalizedJob({
        ...options,
        expectedVersion: 4,
        expectedStatus: "DELETED",
        expectedScheduleState: "DELETED",
        operation: "delete",
      }),
    ).resolves.toEqual(deletedJob);
  });
});
