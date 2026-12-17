import { describe, expect, it } from "vitest";

import { buildScheduleInput } from "../../shared/utils/schedule-builder.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const config = {
  region: "us-east-1",
  scheduleGroup: "task-scheduling-group",
  workerArn: "arn:aws:lambda:us-east-1:123456789012:function:task-scheduling-worker",
  schedulerRoleArn: "arn:aws:iam::123456789012:role/LabRole",
  dlqArn: "arn:aws:sqs:us-east-1:123456789012:task-scheduling-dlq",
};

const job = {
  jobId,
  scheduleName: `job-${jobId}`,
  scheduleGroup: "task-scheduling-group",
  scheduleExpression: "rate(5 minutes)",
  timezone: "Asia/Ho_Chi_Minh",
};

describe("Schedule builder desired state", () => {
  it("defaults to DISABLED", () => {
    expect(buildScheduleInput(job, config).State).toBe("DISABLED");
  });

  it("accepts ENABLED when explicitly requested", () => {
    expect(buildScheduleInput(job, config, "ENABLED").State).toBe("ENABLED");
  });

  it("rejects unsupported states", () => {
    expect(() => buildScheduleInput(job, config, "UNKNOWN")).toThrow();
  });
});
