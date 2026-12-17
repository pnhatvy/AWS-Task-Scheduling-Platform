import { describe, expect, it } from "vitest";

import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";
import { validateJobExecutionConfiguration } from "../../shared/validators/job-execution.validator.mjs";

const config = {
  demoApiUrl: "https://example.invalid",
};

const validJob = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  version: 2,
  endpoint: "https://example.invalid/health",
  httpMethod: "GET",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 2,
    baseDelayMs: 1000,
  },
};

describe("validateJobExecutionConfiguration", () => {
  it("accepts a valid GET job", () => {
    expect(validateJobExecutionConfiguration(validJob, config)).toEqual(validJob);
  });

  it("accepts a valid POST job", () => {
    const job = {
      ...validJob,
      endpoint: "https://example.invalid/demo/reports",
      httpMethod: "POST",
      requestBody: {
        reportType: "daily-sales",
      },
    };

    expect(validateJobExecutionConfiguration(job, config)).toEqual(job);
  });

  it("removes unrelated job attributes", () => {
    const result = validateJobExecutionConfiguration(
      {
        ...validJob,
        name: "Daily Report",
        status: "ACTIVE",
        scheduleState: "ENABLED",
        scheduleName: "example-schedule",
      },
      config,
    );

    expect(result).toEqual(validJob);
  });

  it("accepts zero retries", () => {
    const job = {
      ...validJob,
      retryPolicy: {
        maxRetries: 0,
        baseDelayMs: 500,
      },
    };

    expect(validateJobExecutionConfiguration(job, config)).toEqual(job);
  });

  it.each([
    ["missing job", null],
    ["invalid job ID", { ...validJob, jobId: "invalid" }],
    ["invalid version", { ...validJob, version: 0 }],
    ["unsupported HTTP method", { ...validJob, httpMethod: "DELETE" }],
    ["missing timeout", { ...validJob, timeoutMs: undefined }],
    ["timeout below minimum", { ...validJob, timeoutMs: 999 }],
    ["timeout above maximum", { ...validJob, timeoutMs: 10001 }],
    ["fractional timeout", { ...validJob, timeoutMs: 5000.5 }],
    ["missing retry policy", { ...validJob, retryPolicy: undefined }],
    [
      "negative retry count",
      {
        ...validJob,
        retryPolicy: {
          maxRetries: -1,
          baseDelayMs: 1000,
        },
      },
    ],
    [
      "excessive retry count",
      {
        ...validJob,
        retryPolicy: {
          maxRetries: 3,
          baseDelayMs: 1000,
        },
      },
    ],
    [
      "base delay below minimum",
      {
        ...validJob,
        retryPolicy: {
          maxRetries: 2,
          baseDelayMs: 499,
        },
      },
    ],
    [
      "base delay above maximum",
      {
        ...validJob,
        retryPolicy: {
          maxRetries: 2,
          baseDelayMs: 2001,
        },
      },
    ],
    [
      "GET request body",
      {
        ...validJob,
        requestBody: { value: 1 },
      },
    ],
    [
      "array request body",
      {
        ...validJob,
        httpMethod: "POST",
        requestBody: [1, 2, 3],
      },
    ],
    [
      "oversized request body",
      {
        ...validJob,
        httpMethod: "POST",
        endpoint: "https://example.invalid/demo/reports",
        requestBody: {
          value: "a".repeat(16385),
        },
      },
    ],
  ])("rejects %s", (_name, job) => {
    expect(() => validateJobExecutionConfiguration(job, config)).toThrow(
      expect.objectContaining({
        code: ERROR_CODE.VALIDATION_ERROR,
      }),
    );
  });

  it.each([
    "https://external.invalid/health",
    "http://example.invalid/health",
    "https://example.invalid/private",
    "https://example.invalid/health?test=1",
  ])("rejects unauthorized endpoint %s", (endpoint) => {
    expect(() => validateJobExecutionConfiguration({ ...validJob, endpoint }, config)).toThrow(
      expect.objectContaining({
        code: ERROR_CODE.ENDPOINT_NOT_ALLOWED,
      }),
    );
  });

  it("rejects missing Demo API configuration", () => {
    expect(() => validateJobExecutionConfiguration(validJob, { demoApiUrl: "" })).toThrow(
      expect.objectContaining({
        code: ERROR_CODE.SERVICE_UNAVAILABLE,
      }),
    );
  });
});
