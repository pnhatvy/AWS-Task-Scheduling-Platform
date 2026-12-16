import { describe, expect, it } from "vitest";

import { mapSchedulerError, isScheduleNotFound } from "../../shared/utils/scheduler-error.mjs";

import { AppError } from "../../shared/utils/app-error.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

function createAwsError(name) {
  const error = new Error("AWS request failed");

  error.name = name;

  return error;
}

describe("Scheduler Error Utility", () => {
  it.each([
    "AccessDeniedException",
    "ThrottlingException",
    "InternalServerException",
    "ServiceQuotaExceededException",
  ])("maps %s to SERVICE_UNAVAILABLE", (name) => {
    const error = mapSchedulerError(createAwsError(name), "create");

    expect(error.code).toBe("SERVICE_UNAVAILABLE");
    expect(error.statusCode).toBe(503);
  });

  it.each([
    "ValidationException",
    "ConflictException",
    "ResourceNotFoundException",
    "UnknownException",
  ])("maps %s to SCHEDULER_ERROR", (name) => {
    const error = mapSchedulerError(createAwsError(name), "update");

    expect(error.code).toBe("SCHEDULER_ERROR");
    expect(error.statusCode).toBe(502);
  });

  it("preserves the original error cause", () => {
    const original = createAwsError("ConflictException");

    const error = mapSchedulerError(original, "create");

    expect(error.cause).toBe(original);
  });

  it("preserves an existing AppError", () => {
    const original = new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid schedule");

    expect(mapSchedulerError(original, "create")).toBe(original);
  });

  it("handles an undefined error", () => {
    const error = mapSchedulerError(undefined, "delete");

    expect(error.code).toBe("SCHEDULER_ERROR");
  });

  it("recognizes a missing schedule", () => {
    expect(isScheduleNotFound(createAwsError("ResourceNotFoundException"))).toBe(true);
  });

  it("does not treat other AWS errors as missing schedules", () => {
    expect(isScheduleNotFound(createAwsError("AccessDeniedException"))).toBe(false);
  });

  it("handles an undefined not-found error", () => {
    expect(isScheduleNotFound(undefined)).toBe(false);
  });
});
