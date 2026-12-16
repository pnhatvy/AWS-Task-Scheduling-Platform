import { describe, expect, it, vi } from "vitest";

import {
  CreateScheduleCommand,
  UpdateScheduleCommand,
  DeleteScheduleCommand,
} from "@aws-sdk/client-scheduler";

import { SchedulerService } from "../../shared/services/scheduler.service.mjs";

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

const scheduleArn = `arn:aws:scheduler:us-east-1:123456789012:schedule/${job.scheduleGroup}/${job.scheduleName}`;

function createTestService() {
  const client = {
    send: vi.fn().mockResolvedValue({
      ScheduleArn: scheduleArn,
    }),
  };

  const service = new SchedulerService({
    config,
    client,
  });

  return { service, client };
}

describe("Scheduler Service - Create Schedule", () => {
  it("sends CreateScheduleCommand", async () => {
    const { service, client } = createTestService();

    await service.createSchedule(job);

    expect(client.send).toHaveBeenCalledTimes(1);

    expect(client.send.mock.calls[0][0]).toBeInstanceOf(CreateScheduleCommand);
  });

  it("uses the correct schedule name and group", async () => {
    const { service, client } = createTestService();

    await service.createSchedule(job);

    const command = client.send.mock.calls[0][0];

    expect(command.input.Name).toBe(job.scheduleName);

    expect(command.input.GroupName).toBe(config.scheduleGroup);
  });

  it("uses jobId as the client token", async () => {
    const { service, client } = createTestService();

    await service.createSchedule(job);

    const command = client.send.mock.calls[0][0];

    expect(command.input.ClientToken).toBe(job.jobId);
  });

  it("returns the schedule ARN", async () => {
    const { service } = createTestService();

    const result = await service.createSchedule(job);

    expect(result).toEqual({
      scheduleArn,
    });
  });

  it("creates a disabled schedule", async () => {
    const { service, client } = createTestService();

    await service.createSchedule(job);

    const command = client.send.mock.calls[0][0];

    expect(command.input.State).toBe("DISABLED");
  });

  it("uses the correct Lambda target", async () => {
    const { service, client } = createTestService();

    await service.createSchedule(job);

    const command = client.send.mock.calls[0][0];

    expect(command.input.Target.Arn).toBe(config.workerArn);
  });

  it("normalizes AWS SDK errors", async () => {
    const { service, client } = createTestService();

    client.send.mockRejectedValueOnce(new Error("AWS request failed"));

    await expect(service.createSchedule(job)).rejects.toMatchObject({
      code: "SCHEDULER_ERROR",
      statusCode: 502,
    });
  });

  it("rejects invalid schedule identity before calling AWS", async () => {
    const { service, client } = createTestService();

    await expect(
      service.createSchedule({
        ...job,
        scheduleName: "invalid-name",
      }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("rejects missing configuration before calling AWS", async () => {
    const { client } = createTestService();

    const service = new SchedulerService({
      config: {
        ...config,
        workerArn: "",
      },
      client,
    });

    await expect(service.createSchedule(job)).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });

    expect(client.send).not.toHaveBeenCalled();
  });
});

describe("Scheduler Service - Update Schedule", () => {
  const updatedJob = {
    ...job,
    version: 3,
    scheduleExpression: "rate(10 minutes)",
  };

  it("sends UpdateScheduleCommand", async () => {
    const { service, client } = createTestService();

    await service.updateSchedule(updatedJob);

    expect(client.send).toHaveBeenCalledTimes(1);

    expect(client.send.mock.calls[0][0]).toBeInstanceOf(UpdateScheduleCommand);
  });

  it("uses the correct schedule identity", async () => {
    const { service, client } = createTestService();

    await service.updateSchedule(updatedJob);

    const command = client.send.mock.calls[0][0];

    expect(command.input.Name).toBe(job.scheduleName);
    expect(command.input.GroupName).toBe(job.scheduleGroup);
  });

  it("uses the updated schedule expression", async () => {
    const { service, client } = createTestService();

    await service.updateSchedule(updatedJob);

    const command = client.send.mock.calls[0][0];

    expect(command.input.ScheduleExpression).toBe("rate(10 minutes)");
  });

  it("uses job version in the client token", async () => {
    const { service, client } = createTestService();

    await service.updateSchedule(updatedJob);

    const command = client.send.mock.calls[0][0];

    expect(command.input.ClientToken).toBe(`${job.jobId}-3`);
  });

  it("preserves the complete target configuration", async () => {
    const { service, client } = createTestService();

    await service.updateSchedule(updatedJob);

    const command = client.send.mock.calls[0][0];

    expect(command.input.Target.Arn).toBe(config.workerArn);

    expect(command.input.Target.RoleArn).toBe(config.schedulerRoleArn);

    expect(command.input.Target.DeadLetterConfig.Arn).toBe(config.dlqArn);

    expect(command.input.Target.RetryPolicy).toEqual({
      MaximumEventAgeInSeconds: 300,
      MaximumRetryAttempts: 2,
    });
  });

  it("preserves timezone and flexible time window", async () => {
    const { service, client } = createTestService();

    await service.updateSchedule(updatedJob);

    const command = client.send.mock.calls[0][0];

    expect(command.input.ScheduleExpressionTimezone).toBe(job.timezone);

    expect(command.input.FlexibleTimeWindow).toEqual({
      Mode: "OFF",
    });
  });

  it("keeps the schedule disabled", async () => {
    const { service, client } = createTestService();

    await service.updateSchedule(updatedJob);

    expect(client.send.mock.calls[0][0].input.State).toBe("DISABLED");
  });

  it("returns the schedule ARN", async () => {
    const { service } = createTestService();

    await expect(service.updateSchedule(updatedJob)).resolves.toEqual({
      scheduleArn,
    });
  });

  it("normalizes AWS update errors", async () => {
    const { service, client } = createTestService();

    client.send.mockRejectedValueOnce(new Error("AWS update failed"));

    await expect(service.updateSchedule(updatedJob)).rejects.toMatchObject({
      code: "SCHEDULER_ERROR",
      statusCode: 502,
    });
  });

  it("rejects invalid identity before calling AWS", async () => {
    const { service, client } = createTestService();

    await expect(
      service.updateSchedule({
        ...updatedJob,
        scheduleName: "invalid-name",
      }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });
});

describe("Scheduler Service - Delete Schedule", () => {
  it("sends DeleteScheduleCommand", async () => {
    const { service, client } = createTestService();

    await service.deleteSchedule(job);

    expect(client.send).toHaveBeenCalledTimes(1);

    expect(client.send.mock.calls[0][0]).toBeInstanceOf(DeleteScheduleCommand);
  });

  it("uses the correct schedule name and group", async () => {
    const { service, client } = createTestService();

    await service.deleteSchedule(job);

    const command = client.send.mock.calls[0][0];

    expect(command.input.Name).toBe(job.scheduleName);

    expect(command.input.GroupName).toBe(config.scheduleGroup);
  });

  it("uses a deterministic delete client token", async () => {
    const { service, client } = createTestService();

    await service.deleteSchedule(job);

    const command = client.send.mock.calls[0][0];

    expect(command.input.ClientToken).toBe(`delete-${job.jobId}`);
  });

  it("returns successfully after deleting a schedule", async () => {
    const { service, client } = createTestService();

    client.send.mockResolvedValueOnce({});

    await expect(service.deleteSchedule(job)).resolves.toBeUndefined();
  });

  it("treats a missing schedule as already deleted", async () => {
    const { service, client } = createTestService();

    const error = new Error("Schedule not found");

    error.name = "ResourceNotFoundException";

    client.send.mockRejectedValueOnce(error);

    await expect(service.deleteSchedule(job)).resolves.toBeUndefined();
  });

  it("normalizes other AWS deletion errors", async () => {
    const { service, client } = createTestService();

    client.send.mockRejectedValueOnce(new Error("AWS deletion failed"));

    await expect(service.deleteSchedule(job)).rejects.toMatchObject({
      code: "SCHEDULER_ERROR",
      statusCode: 502,
    });
  });

  it("rejects an invalid schedule name", async () => {
    const { service, client } = createTestService();

    await expect(
      service.deleteSchedule({
        ...job,
        scheduleName: "invalid-name",
      }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("rejects an unexpected schedule group", async () => {
    const { service, client } = createTestService();

    await expect(
      service.deleteSchedule({
        ...job,
        scheduleGroup: "another-group",
      }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("rejects an invalid job ID", async () => {
    const { service, client } = createTestService();

    await expect(
      service.deleteSchedule({
        ...job,
        jobId: "invalid-id",
        scheduleName: "job-invalid-id",
      }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("does not require target ARN configuration", async () => {
    const { client } = createTestService();

    const service = new SchedulerService({
      config: {
        ...config,
        workerArn: "",
        schedulerRoleArn: "",
        dlqArn: "",
      },
      client,
    });

    await expect(service.deleteSchedule(job)).resolves.toBeUndefined();

    expect(client.send).toHaveBeenCalledTimes(1);
  });
});

describe("Scheduler Service - Version Validation", () => {
  it.each([undefined, null, 0, -1, 1.5, "3", NaN, Number.MAX_SAFE_INTEGER + 1])(
    "rejects invalid version: %s",
    async (version) => {
      const { service, client } = createTestService();

      await expect(
        service.updateSchedule({
          ...job,
          version,
        }),
      ).rejects.toMatchObject({
        code: "VALIDATION_ERROR",
        statusCode: 400,
      });

      expect(client.send).not.toHaveBeenCalled();
    },
  );

  it("accepts a valid positive integer version", async () => {
    const { service, client } = createTestService();

    await service.updateSchedule({
      ...job,
      version: 5,
    });

    expect(client.send.mock.calls[0][0].input.ClientToken).toBe(`${job.jobId}-5`);
  });
});
