import { describe, expect, it, vi } from "vitest";

import { SchedulerService } from "../../shared/services/scheduler.service.mjs";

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
  version: 2,
  scheduleName: `job-${jobId}`,
  scheduleGroup: "task-scheduling-group",
  scheduleExpression: "rate(5 minutes)",
  timezone: "Asia/Ho_Chi_Minh",
};

function setup() {
  const client = {
    send: vi.fn().mockResolvedValue({
      ScheduleArn: "arn:example:schedule",
    }),
  };

  return {
    client,
    service: new SchedulerService({ config, client }),
  };
}

describe("SchedulerService.setScheduleState", () => {
  it("requests ENABLED with a state-specific client token", async () => {
    const { service, client } = setup();

    const result = await service.setScheduleState(job, "ENABLED");

    const command = client.send.mock.calls[0][0];

    expect(command.constructor.name).toBe("UpdateScheduleCommand");
    expect(command.input.State).toBe("ENABLED");
    expect(command.input.ClientToken).toBe(`${jobId}-2-enabled`);
    expect(result.scheduleArn).toBe("arn:example:schedule");
  });

  it("requests DISABLED with a different client token", async () => {
    const { service, client } = setup();

    await service.setScheduleState(job, "DISABLED");

    const command = client.send.mock.calls[0][0];

    expect(command.input.State).toBe("DISABLED");
    expect(command.input.ClientToken).toBe(`${jobId}-2-disabled`);
  });

  it("rejects an invalid state before contacting Scheduler", async () => {
    const { service, client } = setup();

    await expect(service.setScheduleState(job, "UNKNOWN")).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("rejects an invalid job version before contacting Scheduler", async () => {
    const { service, client } = setup();

    await expect(service.setScheduleState({ ...job, version: 0 }, "ENABLED")).rejects.toThrow();

    expect(client.send).not.toHaveBeenCalled();
  });

  it("propagates a mapped Scheduler error", async () => {
    const { service, client } = setup();

    const error = new Error("Service unavailable");
    error.name = "InternalServerException";
    client.send.mockRejectedValue(error);

    await expect(service.setScheduleState(job, "ENABLED")).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });
  });
});
