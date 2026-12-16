import { describe, expect, it } from "vitest";

import { validateScheduleIdentity } from "../../shared/validators/schedule-identity.validator.mjs";

const config = {
  scheduleGroup: "task-scheduling-group",
};

const job = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  scheduleName: "job-550e8400-e29b-41d4-a716-446655440000",
  scheduleGroup: "task-scheduling-group",
};

describe("Schedule Identity Validator", () => {
  it("accepts a valid schedule identity", () => {
    expect(() => validateScheduleIdentity(job, config)).not.toThrow();
  });

  it("rejects a missing job", () => {
    expect(() => validateScheduleIdentity(undefined, config)).toThrow();
  });

  it("rejects an invalid job ID", () => {
    expect(() =>
      validateScheduleIdentity(
        {
          ...job,
          jobId: "invalid-id",
          scheduleName: "job-invalid-id",
        },
        config,
      ),
    ).toThrow();
  });

  it("rejects an incorrect schedule name", () => {
    expect(() =>
      validateScheduleIdentity({ ...job, scheduleName: "invalid-name" }, config),
    ).toThrow();
  });

  it("rejects an unexpected schedule group", () => {
    expect(() =>
      validateScheduleIdentity({ ...job, scheduleGroup: "another-group" }, config),
    ).toThrow();
  });

  it.each(["", "invalid group", "a".repeat(65)])(
    "rejects invalid group configuration: %s",
    (scheduleGroup) => {
      expect(() => validateScheduleIdentity(job, { scheduleGroup })).toThrow();
    },
  );

  it("rejects missing configuration", () => {
    expect(() => validateScheduleIdentity(job, undefined)).toThrow();
  });
});
