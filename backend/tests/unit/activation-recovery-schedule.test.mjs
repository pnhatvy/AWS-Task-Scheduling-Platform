import { describe, expect, it, vi } from "vitest";

import { SchedulerService } from "../../shared/services/scheduler.service.mjs";
import { assertActivationRecoverySchedule } from "../../shared/validators/activation-recovery.validator.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const config = {
  region: "us-east-1",
  scheduleGroup: "task-scheduling-group",
  workerArn: "arn:aws:lambda:us-east-1:123456789012:function:task-scheduling-worker",
  schedulerRoleArn: "arn:aws:iam::123456789012:role/LabRole",
  dlqArn: "arn:aws:sqs:us-east-1:123456789012:task-scheduling-dlq",
};

const scheduleArn =
  "arn:aws:scheduler:us-east-1:123456789012:schedule/" + `task-scheduling-group/job-${jobId}`;

const job = {
  jobId,
  version: 4,
  status: "ACTIVATING",
  scheduleState: "ENABLED",
  scheduleName: `job-${jobId}`,
  scheduleGroup: config.scheduleGroup,
  scheduleArn,
  scheduleExpression: "rate(5 minutes)",
  timezone: "Asia/Ho_Chi_Minh",
};

function createSchedule(state = "ENABLED") {
  return {
    Arn: scheduleArn,
    Name: job.scheduleName,
    GroupName: config.scheduleGroup,
    State: state,
    ScheduleExpression: "rate(5 minutes)",
    ScheduleExpressionTimezone: "Asia/Ho_Chi_Minh",
    FlexibleTimeWindow: {
      Mode: "OFF",
    },
    ActionAfterCompletion: "NONE",
    Target: {
      Arn: config.workerArn,
      RoleArn: config.schedulerRoleArn,
      Input: JSON.stringify({
        jobId,
        scheduledAt: "<aws.scheduler.scheduled-time>",
        schedulerExecutionId: "<aws.scheduler.execution-id>",
      }),
      DeadLetterConfig: {
        Arn: config.dlqArn,
      },
      RetryPolicy: {
        MaximumEventAgeInSeconds: 300,
        MaximumRetryAttempts: 2,
      },
    },
  };
}

describe("Scheduler details for activation recovery", () => {
  it("returns full schedule configuration without issuing a mutation", async () => {
    const schedule = createSchedule();
    const client = {
      send: vi.fn().mockResolvedValue(schedule),
    };
    const service = new SchedulerService({ config, client });

    expect(await service.getScheduleDetails(job)).toEqual(schedule);
    expect(client.send).toHaveBeenCalledTimes(1);

    const command = client.send.mock.calls[0][0];

    expect(command.constructor.name).toBe("GetScheduleCommand");
    expect(command.input).toEqual({
      Name: job.scheduleName,
      GroupName: config.scheduleGroup,
    });
  });

  it("rejects a mismatched group before calling AWS", async () => {
    const client = {
      send: vi.fn(),
    };
    const service = new SchedulerService({ config, client });

    await expect(
      service.getScheduleDetails({ ...job, scheduleGroup: "another-group" }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("propagates a mapped Scheduler read failure", async () => {
    const client = {
      send: vi.fn().mockRejectedValue(
        Object.assign(new Error("AWS unavailable"), {
          name: "InternalServerException",
        }),
      ),
    };
    const service = new SchedulerService({ config, client });

    await expect(service.getScheduleDetails(job)).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });
  });
});

describe("Activation recovery schedule validation", () => {
  it.each(["ENABLED", "DISABLED"])("accepts matching configuration in state %s", (state) => {
    expect(assertActivationRecoverySchedule(job, createSchedule(state), config)).toEqual({
      scheduleArn,
      state,
    });
  });

  it("accepts equivalent target JSON with a different key order", () => {
    const schedule = createSchedule();

    schedule.Target.Input = JSON.stringify({
      schedulerExecutionId: "<aws.scheduler.execution-id>",
      scheduledAt: "<aws.scheduler.scheduled-time>",
      jobId,
    });

    expect(assertActivationRecoverySchedule(job, schedule, config).state).toBe("ENABLED");
  });

  it.each([
    ["missing schedule", () => null],
    ["wrong ARN", (schedule) => ({ ...schedule, Arn: "arn:another-schedule" })],
    ["wrong name", (schedule) => ({ ...schedule, Name: "another-schedule" })],
    ["wrong group", (schedule) => ({ ...schedule, GroupName: "another-group" })],
    ["unknown state", (schedule) => ({ ...schedule, State: "UNKNOWN" })],
    ["changed expression", (schedule) => ({ ...schedule, ScheduleExpression: "rate(1 minute)" })],
    ["changed timezone", (schedule) => ({ ...schedule, ScheduleExpressionTimezone: "UTC" })],
    ["changed completion action", (schedule) => ({ ...schedule, ActionAfterCompletion: "DELETE" })],
    [
      "flexible window",
      (schedule) => ({
        ...schedule,
        FlexibleTimeWindow: { Mode: "FLEXIBLE", MaximumWindowInMinutes: 5 },
      }),
    ],
    ["external start date", (schedule) => ({ ...schedule, StartDate: new Date() })],
    ["external end date", (schedule) => ({ ...schedule, EndDate: new Date() })],
    ["external encryption key", (schedule) => ({ ...schedule, KmsKeyArn: "external-key" })],
  ])("rejects %s", (_label, change) => {
    expect(() => assertActivationRecoverySchedule(job, change(createSchedule()), config)).toThrow(
      "Schedule does not match activation recovery configuration",
    );
  });

  it.each([
    ["worker", (target) => ({ ...target, Arn: "arn:another-worker" })],
    ["role", (target) => ({ ...target, RoleArn: "arn:another-role" })],
    ["DLQ", (target) => ({ ...target, DeadLetterConfig: { Arn: "arn:another-queue" } })],
    [
      "retry policy",
      (target) => ({
        ...target,
        RetryPolicy: { MaximumEventAgeInSeconds: 300, MaximumRetryAttempts: 0 },
      }),
    ],
    ["invalid JSON", (target) => ({ ...target, Input: "invalid-json" })],
    ["another job payload", (target) => ({ ...target, Input: JSON.stringify({ jobId: "other" }) })],
    ["missing target", () => undefined],
  ])("rejects changed target: %s", (_label, change) => {
    const schedule = createSchedule();
    schedule.Target = change(schedule.Target);

    expect(() => assertActivationRecoverySchedule(job, schedule, config)).toThrow(
      "Schedule does not match activation recovery configuration",
    );
  });

  it.each([
    { status: "ACTIVE" },
    { scheduleState: "DISABLED" },
    { scheduleArn: undefined },
    { scheduleArn: "arn:another-schedule" },
  ])("rejects an ineligible job: %j", (changes) => {
    expect(() =>
      assertActivationRecoverySchedule({ ...job, ...changes }, createSchedule(), config),
    ).toThrow("Schedule does not match activation recovery configuration");
  });
});
