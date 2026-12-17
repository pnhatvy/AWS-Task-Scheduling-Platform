import { beforeEach, describe, expect, it, vi } from "vitest";

import { JobService } from "../../shared/services/job.service.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const config = {
  demoApiUrl: "https://example.invalid",
  scheduleGroup: "test-schedules",
  maxActiveJobs: 10,
};

const currentJob = {
  jobId,
  name: "Daily Report",
  endpoint: "https://example.invalid/health",
  httpMethod: "GET",
  scheduleExpression: "rate(5 minutes)",
  timezone: "Asia/Ho_Chi_Minh",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 2,
    baseDelayMs: 1000,
  },
  status: "ACTIVE",
  scheduleState: "DISABLED",
  version: 2,
  scheduleName: `job-${jobId}`,
  scheduleGroup: "test-schedules",
};

describe("Job Mutation Service", () => {
  let repository;
  let scheduler;
  let service;

  beforeEach(() => {
    repository = {
      findById: vi.fn().mockResolvedValue(structuredClone(currentJob)),

      update: vi.fn().mockImplementation(async (job, version) => ({
        ...job,
        version: version + 1,
      })),

      softDelete: vi.fn().mockResolvedValue(undefined),
    };

    scheduler = {
      updateSchedule: vi.fn().mockResolvedValue({
        scheduleArn: "arn:aws:scheduler:us-east-1:123456789012:schedule/test-schedules/test-job",
      }),
      deleteSchedule: vi.fn().mockResolvedValue(undefined),
    };

    service = new JobService({
      config,
      repository,
      scheduler,
    });
  });

  describe("Update Job", () => {
    it("updates an active job", async () => {
      const result = await service.updateJob(jobId, {
        name: "Weekly Report",
        version: 2,
      });

      expect(result.name).toBe("Weekly Report");
      expect(result.status).toBe("ACTIVE");
      expect(result.version).toBe(4);
    });

    it("preserves unchanged fields", async () => {
      const result = await service.updateJob(jobId, {
        name: "Updated Report",
        version: 2,
      });

      expect(result.endpoint).toBe(currentJob.endpoint);
      expect(result.timeoutMs).toBe(5000);
    });

    it("merges a partial retry policy", async () => {
      const result = await service.updateJob(jobId, {
        retryPolicy: { maxRetries: 1 },
        version: 2,
      });

      expect(result.retryPolicy).toEqual({
        maxRetries: 1,
        baseDelayMs: 1000,
      });
    });

    it("rejects an outdated version", async () => {
      await expect(
        service.updateJob(jobId, {
          name: "Updated Report",
          version: 1,
        }),
      ).rejects.toMatchObject({
        code: "VERSION_CONFLICT",
      });

      expect(scheduler.updateSchedule).not.toHaveBeenCalled();
    });

    it("rejects a non-active job", async () => {
      repository.findById.mockResolvedValue({
        ...currentJob,
        status: "UPDATING",
      });

      await expect(
        service.updateJob(jobId, {
          name: "Updated Report",
          version: 2,
        }),
      ).rejects.toMatchObject({
        code: "INVALID_JOB_STATE",
      });
    });

    it("rejects an external endpoint", async () => {
      await expect(
        service.updateJob(jobId, {
          endpoint: "https://external.invalid/health",
          version: 2,
        }),
      ).rejects.toMatchObject({
        code: "ENDPOINT_NOT_ALLOWED",
      });

      expect(repository.update).not.toHaveBeenCalled();
    });

    it("rejects an invalid schedule", async () => {
      await expect(
        service.updateJob(jobId, {
          scheduleExpression: "rate(0 minutes)",
          version: 2,
        }),
      ).rejects.toMatchObject({
        code: "INVALID_SCHEDULE",
      });
    });

    it("marks the job as UPDATING before scheduler update", async () => {
      await service.updateJob(jobId, {
        name: "Updated Report",
        version: 2,
      });

      expect(repository.update).toHaveBeenNthCalledWith(
        1,
        expect.objectContaining({
          status: "UPDATING",
        }),
        2,
        "ACTIVE",
      );

      expect(repository.update.mock.invocationCallOrder[0]).toBeLessThan(
        scheduler.updateSchedule.mock.invocationCallOrder[0],
      );
    });

    it("marks the job as ERROR when scheduler update fails", async () => {
      scheduler.updateSchedule.mockRejectedValue(new Error("Scheduler failure"));

      await expect(
        service.updateJob(jobId, {
          name: "Updated Report",
          version: 2,
        }),
      ).rejects.toMatchObject({
        code: "SCHEDULER_ERROR",
      });

      expect(repository.update).toHaveBeenLastCalledWith(
        expect.objectContaining({
          status: "ERROR",
          lastError: "Schedule update failed",
        }),
        3,
        "UPDATING",
      );
    });

    it("does not update the scheduler when database update fails", async () => {
      repository.update.mockRejectedValue(new Error("Database failure"));

      await expect(
        service.updateJob(jobId, {
          name: "Updated Report",
          version: 2,
        }),
      ).rejects.toThrow();

      expect(scheduler.updateSchedule).not.toHaveBeenCalled();
    });

    it("rejects a GET request body", async () => {
      await expect(
        service.updateJob(jobId, {
          requestBody: { value: 1 },
          version: 2,
        }),
      ).rejects.toMatchObject({
        code: "VALIDATION_ERROR",
      });
    });

    it("removes the old body when switching from POST to GET", async () => {
      repository.findById.mockResolvedValue({
        ...currentJob,
        endpoint: `${config.demoApiUrl}/demo/reports`,
        httpMethod: "POST",
        requestBody: { value: 1 },
      });

      const result = await service.updateJob(jobId, {
        endpoint: `${config.demoApiUrl}/health`,
        httpMethod: "GET",
        version: 2,
      });

      expect(result.httpMethod).toBe("GET");
      expect(result.requestBody).toBeUndefined();
    });
  });

  describe("Delete Job", () => {
    it("deletes an active job", async () => {
      await service.deleteJob(jobId);

      expect(scheduler.deleteSchedule).toHaveBeenCalledTimes(1);
      expect(repository.softDelete).toHaveBeenCalledTimes(1);
    });

    it("marks the job as DELETING first", async () => {
      await service.deleteJob(jobId);

      expect(repository.update).toHaveBeenCalledWith(
        expect.objectContaining({
          status: "DELETING",
        }),
        2,
        "ACTIVE",
      );
    });

    it("deletes the schedule before soft deletion", async () => {
      await service.deleteJob(jobId);

      expect(scheduler.deleteSchedule.mock.invocationCallOrder[0]).toBeLessThan(
        repository.softDelete.mock.invocationCallOrder[0],
      );
    });

    it("uses the latest version for soft deletion", async () => {
      await service.deleteJob(jobId);

      expect(repository.softDelete).toHaveBeenCalledWith(
        expect.objectContaining({
          status: "DELETING",
          version: 3,
        }),
        3,
      );
    });

    it("rejects a missing job", async () => {
      repository.findById.mockResolvedValue(null);

      await expect(service.deleteJob(jobId)).rejects.toMatchObject({
        code: "JOB_NOT_FOUND",
      });
    });

    it("rejects a job that is already updating", async () => {
      repository.findById.mockResolvedValue({
        ...currentJob,
        status: "UPDATING",
      });

      await expect(service.deleteJob(jobId)).rejects.toMatchObject({
        code: "INVALID_JOB_STATE",
      });
    });

    it("allows deletion of an ERROR job", async () => {
      repository.findById.mockResolvedValue({
        ...currentJob,
        status: "ERROR",
      });

      await service.deleteJob(jobId);

      expect(repository.softDelete).toHaveBeenCalledTimes(1);
    });

    it("marks the job as ERROR when scheduler deletion fails", async () => {
      scheduler.deleteSchedule.mockRejectedValue(new Error("Scheduler failure"));

      await expect(service.deleteJob(jobId)).rejects.toMatchObject({
        code: "SCHEDULER_ERROR",
      });

      expect(repository.update).toHaveBeenLastCalledWith(
        expect.objectContaining({
          status: "ERROR",
          lastError: "Schedule deletion failed",
        }),
        3,
        "DELETING",
      );

      expect(repository.softDelete).not.toHaveBeenCalled();
    });

    it("does not delete the schedule if database update fails", async () => {
      repository.update.mockRejectedValue(new Error("Database failure"));

      await expect(service.deleteJob(jobId)).rejects.toThrow();

      expect(scheduler.deleteSchedule).not.toHaveBeenCalled();
    });
  });
});
