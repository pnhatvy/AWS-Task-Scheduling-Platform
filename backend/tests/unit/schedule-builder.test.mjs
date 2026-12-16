import { describe, expect, it } from "vitest";
import { buildScheduleInput, buildScheduleTarget } from "../../shared/utils/schedule-builder.mjs";

const config = {
  region: "us-east-1",
  scheduleGroup: "task-scheduling-group",

  workerArn: "arn:aws:lambda:us-east-1:123456789012:function:task-scheduling-worker",

  schedulerRoleArn: "arn:aws:iam::123456789012:role/LabRole",

  dlqArn: "arn:aws:sqs:us-east-1:123456789012:task-scheduling-dlq",
};

const job = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",

  scheduleName: "job-550e8400-e29b-41d4-a716-446655440000",

  scheduleGroup: "task-scheduling-group",

  scheduleExpression: "rate(5 minutes)",

  timezone: "Asia/Ho_Chi_Minh",
};

describe("Schedule Builder", () => {
  it("builds the correct Lambda target", () => {
    const target = buildScheduleTarget(job, config);

    expect(target.Arn).toBe(config.workerArn);
    expect(target.RoleArn).toBe(config.schedulerRoleArn);
  });

  it("builds the execution payload", () => {
    const target = buildScheduleTarget(job, config);

    expect(JSON.parse(target.Input)).toEqual({
      jobId: job.jobId,
      scheduledAt: "<aws.scheduler.scheduled-time>",
      schedulerExecutionId: "<aws.scheduler.execution-id>",
    });
  });

  it("configures the dead letter queue", () => {
    const target = buildScheduleTarget(job, config);

    expect(target.DeadLetterConfig.Arn).toBe(config.dlqArn);
  });

  it("configures delivery retry", () => {
    const target = buildScheduleTarget(job, config);

    expect(target.RetryPolicy).toEqual({
      MaximumEventAgeInSeconds: 300,
      MaximumRetryAttempts: 2,
    });
  });

  it("builds the schedule identity", () => {
    const input = buildScheduleInput(job, config);

    expect(input.Name).toBe(job.scheduleName);
    expect(input.GroupName).toBe(config.scheduleGroup);
  });

  it("uses the job expression and timezone", () => {
    const input = buildScheduleInput(job, config);

    expect(input.ScheduleExpression).toBe("rate(5 minutes)");
    expect(input.ScheduleExpressionTimezone).toBe("Asia/Ho_Chi_Minh");
  });

  it("disables the flexible time window", () => {
    const input = buildScheduleInput(job, config);

    expect(input.FlexibleTimeWindow).toEqual({
      Mode: "OFF",
    });
  });

  it("keeps schedules disabled during development", () => {
    const input = buildScheduleInput(job, config);

    expect(input.State).toBe("DISABLED");
  });

  it("does not automatically delete schedules", () => {
    const input = buildScheduleInput(job, config);

    expect(input.ActionAfterCompletion).toBe("NONE");
  });

  it.each(["workerArn", "schedulerRoleArn", "dlqArn", "scheduleGroup"])(
    "rejects missing configuration: %s",
    (field) => {
      expect(() =>
        buildScheduleTarget(job, {
          ...config,
          [field]: "",
        }),
      ).toThrow();
    },
  );

  it("rejects an invalid worker ARN", () => {
    expect(() =>
      buildScheduleTarget(job, {
        ...config,
        workerArn: "invalid-arn",
      }),
    ).toThrow();
  });

  it("rejects resources from a different region", () => {
    expect(() =>
      buildScheduleTarget(job, {
        ...config,
        region: "us-west-2",
      }),
    ).toThrow();
  });

  it("rejects resources from different accounts", () => {
    expect(() =>
      buildScheduleTarget(job, {
        ...config,
        dlqArn: "arn:aws:sqs:us-east-1:999999999999:task-scheduling-dlq",
      }),
    ).toThrow();
  });

  it("rejects an unexpected IAM role", () => {
    expect(() =>
      buildScheduleTarget(job, {
        ...config,
        schedulerRoleArn: "arn:aws:iam::123456789012:role/OtherRole",
      }),
    ).toThrow();
  });

  it("rejects an unexpected schedule group", () => {
    expect(() =>
      buildScheduleInput(
        {
          ...job,
          scheduleGroup: "another-group",
        },
        config,
      ),
    ).toThrow();
  });

  it("rejects an invalid schedule name", () => {
    expect(() =>
      buildScheduleInput(
        {
          ...job,
          scheduleName: "invalid-name",
        },
        config,
      ),
    ).toThrow();
  });
});

describe("Scheduler Resource Restrictions", () => {
  it("rejects unsupported AWS regions", () => {
    expect(() =>
      buildScheduleTarget(job, {
        ...config,
        region: "eu-west-1",
        workerArn: "arn:aws:lambda:eu-west-1:123456789012:function:task-scheduling-worker",
        dlqArn: "arn:aws:sqs:eu-west-1:123456789012:task-scheduling-dlq",
      }),
    ).toThrow();
  });

  it("rejects an unexpected Lambda function", () => {
    expect(() =>
      buildScheduleTarget(job, {
        ...config,
        workerArn: "arn:aws:lambda:us-east-1:123456789012:function:another-worker",
      }),
    ).toThrow();
  });

  it("rejects an unexpected DLQ", () => {
    expect(() =>
      buildScheduleTarget(job, {
        ...config,
        dlqArn: "arn:aws:sqs:us-east-1:123456789012:another-queue",
      }),
    ).toThrow();
  });
});
