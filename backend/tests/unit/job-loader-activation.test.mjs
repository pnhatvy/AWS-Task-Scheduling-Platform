import { describe, expect, it, vi } from "vitest";

import { JobLoaderService } from "../../shared/services/job-loader.service.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const config = {
  demoApiUrl: "https://example.com",
};

const baseJob = {
  jobId,
  version: 1,
  status: "ACTIVATING",
  scheduleState: "ENABLED",
  endpoint: "https://example.com/health",
  httpMethod: "GET",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 0,
    baseDelayMs: 1000,
  },
};

function setup(job) {
  const repository = {
    findById: vi.fn().mockResolvedValue(job),
  };

  return {
    repository,
    service: new JobLoaderService({ config, repository }),
  };
}

describe("Job Loader during schedule activation", () => {
  it("accepts an activating job marked as enabled", async () => {
    const { service } = setup(baseJob);

    const result = await service.loadJob(jobId);

    expect(result.jobId).toBe(jobId);
    expect(result.endpoint).toBe("https://example.com/health");
  });

  it("still rejects an activating job with a disabled schedule state", async () => {
    const { service } = setup({
      ...baseJob,
      scheduleState: "DISABLED",
    });

    await expect(service.loadJob(jobId)).rejects.toMatchObject({
      code: "INVALID_JOB_STATE",
    });
  });

  it("still rejects other non-executable job states", async () => {
    const { service } = setup({
      ...baseJob,
      status: "ERROR",
    });

    await expect(service.loadJob(jobId)).rejects.toMatchObject({
      code: "INVALID_JOB_STATE",
    });
  });
});
