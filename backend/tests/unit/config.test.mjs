import { describe, expect, it } from "vitest";

import { loadConfig } from "../../shared/config/env.mjs";
import { JOB_STATUS } from "../../shared/constants/job-status.mjs";
import { ERROR_CODE, ERROR_HTTP_STATUS } from "../../shared/constants/error-codes.mjs";
import { JOB_LIMITS } from "../../shared/constants/limits.mjs";

describe("Shared Constants", () => {
  it("includes the ACTIVATING job status", () => {
    expect(JOB_STATUS.ACTIVATING).toBe("ACTIVATING");
    expect(Object.keys(JOB_STATUS)).toHaveLength(8);
  });

  it("protects job statuses from modification", () => {
    expect(Object.isFrozen(JOB_STATUS)).toBe(true);
  });

  it("maps every application error to an HTTP status", () => {
    for (const code of Object.values(ERROR_CODE)) {
      expect(ERROR_HTTP_STATUS[code]).toBeDefined();
    }
  });

  it("maps JOB_NOT_FOUND to HTTP 404", () => {
    expect(ERROR_HTTP_STATUS[ERROR_CODE.JOB_NOT_FOUND]).toBe(404);
  });

  it("defines the maximum request body size", () => {
    expect(JOB_LIMITS.REQUEST_BODY_MAX_BYTES).toBe(16384);
  });
});

describe("Environment Configuration", () => {
  it("loads default configuration", () => {
    const config = loadConfig({});

    expect(config.region).toBe("us-east-1");
    expect(config.jobsTable).toBe("TaskSchedulingJobs");
    expect(config.maxActiveJobs).toBe(10);
  });

  it("supports environment overrides", () => {
    const config = loadConfig({
      JOBS_TABLE: "TestJobs",
      MAX_ACTIVE_JOBS: "5",
    });

    expect(config.jobsTable).toBe("TestJobs");
    expect(config.maxActiveJobs).toBe(5);
  });

  it.each(["0", "-1", "abc", "2.5", ""])("rejects invalid active job limit: %s", (value) => {
    expect(() => loadConfig({ MAX_ACTIVE_JOBS: value })).toThrow("Invalid environment variable");
  });
});
