import { describe, expect, it } from "vitest";

import {
  validateCreateJob,
  validateUpdateJob,
  validateJobId,
  validateListJobsQuery,
} from "../../shared/validators/job.validator.mjs";

const config = {
  demoApiUrl: "https://example.invalid",
};

const validJob = {
  name: "Daily Report",
  endpoint: "https://example.invalid/health",
  httpMethod: "GET",
  scheduleExpression: "rate(5 minutes)",
};

describe("Create Job Validation", () => {
  it("accepts valid input and applies defaults", () => {
    const job = validateCreateJob(validJob, config);

    expect(job.timezone).toBe("Asia/Ho_Chi_Minh");
    expect(job.timeoutMs).toBe(5000);
    expect(job.retryPolicy).toEqual({
      maxRetries: 2,
      baseDelayMs: 1000,
    });
  });

  it("trims the job name", () => {
    const job = validateCreateJob({ ...validJob, name: "  Daily Report  " }, config);

    expect(job.name).toBe("Daily Report");
  });

  it.each([
    { name: "" },
    { name: "a".repeat(101) },
    { description: "a".repeat(501) },
    { httpMethod: "PUT" },
    { timeoutMs: 999 },
    { timeoutMs: 10001 },
    { retryPolicy: { maxRetries: 3 } },
    { retryPolicy: { baseDelayMs: 499 } },
    { status: "ACTIVE" },
  ])("rejects invalid input: %j", (override) => {
    expect(() => validateCreateJob({ ...validJob, ...override }, config)).toThrow();
  });

  it("rejects a request body for GET", () => {
    expect(() => validateCreateJob({ ...validJob, requestBody: { value: 1 } }, config)).toThrow(
      "GET requests must not contain a request body",
    );
  });

  it("accepts a JSON body for POST", () => {
    const job = validateCreateJob(
      {
        ...validJob,
        httpMethod: "POST",
        endpoint: `${config.demoApiUrl}/demo/reports`,
        requestBody: { reportType: "daily" },
      },
      config,
    );

    expect(job.requestBody).toEqual({
      reportType: "daily",
    });
  });

  it("rejects a body exceeding 16 KB", () => {
    expect(() =>
      validateCreateJob(
        {
          ...validJob,
          httpMethod: "POST",
          endpoint: `${config.demoApiUrl}/demo/reports`,
          requestBody: { value: "a".repeat(16384) },
        },
        config,
      ),
    ).toThrow("Request body exceeds 16 KB");
  });

  it("rejects an external endpoint", () => {
    expect(() =>
      validateCreateJob(
        {
          ...validJob,
          endpoint: "https://external.invalid/health",
        },
        config,
      ),
    ).toThrow("Endpoint is not allowed");
  });
});

describe("Update Job Validation", () => {
  it("accepts a partial update without applying defaults", () => {
    expect(
      validateUpdateJob({
        name: "Updated Report",
        version: 1,
      }),
    ).toEqual({
      name: "Updated Report",
      version: 1,
    });
  });

  it("rejects missing version", () => {
    expect(() => validateUpdateJob({ name: "Updated Report" })).toThrow();
  });

  it("rejects invalid version", () => {
    expect(() => validateUpdateJob({ name: "Updated", version: 0 })).toThrow();
  });

  it("rejects an empty update", () => {
    expect(() => validateUpdateJob({ version: 1 })).toThrow("At least one field must be updated");
  });

  it("rejects backend-managed fields", () => {
    expect(() =>
      validateUpdateJob({
        version: 1,
        status: "ACTIVE",
      }),
    ).toThrow();
  });

  it("accepts a partial retry policy update", () => {
    expect(
      validateUpdateJob({
        version: 1,
        retryPolicy: { maxRetries: 1 },
      }),
    ).toEqual({
      version: 1,
      retryPolicy: { maxRetries: 1 },
    });
  });

  it("rejects an empty retry policy update", () => {
    expect(() =>
      validateUpdateJob({
        version: 1,
        retryPolicy: {},
      }),
    ).toThrow("Retry policy update must not be empty");
  });
});

describe("Job ID and Pagination Validation", () => {
  it("accepts a UUID", () => {
    const id = "550e8400-e29b-41d4-a716-446655440000";

    expect(validateJobId(id)).toBe(id);
  });

  it("rejects an invalid UUID", () => {
    expect(() => validateJobId("invalid-id")).toThrow();
  });

  it("uses the default pagination limit", () => {
    expect(validateListJobsQuery().limit).toBe(20);
  });

  it("accepts a valid pagination limit", () => {
    expect(validateListJobsQuery({ limit: "50" }).limit).toBe(50);
  });

  it.each(["0", "101", "-1", "abc", "2.5"])("rejects invalid pagination limit: %s", (limit) => {
    expect(() => validateListJobsQuery({ limit })).toThrow();
  });
});
