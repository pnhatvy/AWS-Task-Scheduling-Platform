import { describe, expect, it } from "vitest";

import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";
import { validateExecutionEvent } from "../../shared/validators/execution.validator.mjs";

const validEvent = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  scheduledAt: "2026-12-17T05:30:00Z",
  schedulerExecutionId: "scheduler-execution-001",
};

describe("validateExecutionEvent", () => {
  it("accepts a valid execution event", () => {
    expect(validateExecutionEvent(validEvent)).toEqual({
      ...validEvent,
      scheduledAt: "2026-12-17T05:30:00.000Z",
    });
  });

  it("normalizes the job ID", () => {
    const result = validateExecutionEvent({
      ...validEvent,
      jobId: validEvent.jobId.toUpperCase(),
    });

    expect(result.jobId).toBe(validEvent.jobId);
  });

  it("trims the scheduler execution ID", () => {
    const result = validateExecutionEvent({
      ...validEvent,
      schedulerExecutionId: "  execution-001  ",
    });

    expect(result.schedulerExecutionId).toBe("execution-001");
  });

  it.each([
    ["undefined event", undefined],
    ["null event", null],
    ["empty event", {}],
    ["array event", []],
    ["invalid job ID", { ...validEvent, jobId: "test-job" }],
    ["missing job ID", { ...validEvent, jobId: undefined }],
    ["invalid scheduled time", { ...validEvent, scheduledAt: "invalid-date" }],
    ["missing scheduled time", { ...validEvent, scheduledAt: undefined }],
    [
      "non-UTC scheduled time",
      {
        ...validEvent,
        scheduledAt: "2026-12-17T12:30:00+07:00",
      },
    ],
    ["missing scheduler execution ID", { ...validEvent, schedulerExecutionId: undefined }],
    ["empty scheduler execution ID", { ...validEvent, schedulerExecutionId: "" }],
    ["blank scheduler execution ID", { ...validEvent, schedulerExecutionId: "   " }],
    ["oversized scheduler execution ID", { ...validEvent, schedulerExecutionId: "a".repeat(257) }],
    ["unexpected path", { ...validEvent, path: "/health" }],
    [
      "unexpected endpoint",
      {
        ...validEvent,
        endpoint: "https://example.invalid",
      },
    ],
  ])("rejects %s", (_name, event) => {
    expect(() => validateExecutionEvent(event)).toThrow(
      expect.objectContaining({
        code: ERROR_CODE.VALIDATION_ERROR,
      }),
    );
  });
});
