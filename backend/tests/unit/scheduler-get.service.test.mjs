import { describe, expect, it, vi } from "vitest";

import { SchedulerService } from "../../shared/services/scheduler.service.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const config = {
  scheduleGroup: "task-scheduling-group",
};

const job = {
  jobId,
  scheduleName: `job-${jobId}`,
  scheduleGroup: "task-scheduling-group",
};

function setup() {
  const client = {
    send: vi.fn().mockResolvedValue({
      Arn: "arn:example:schedule",
      State: "ENABLED",
    }),
  };

  return {
    client,
    service: new SchedulerService({ config, client }),
  };
}

describe("SchedulerService.getSchedule", () => {
  it("reads the schedule by its validated name and group", async () => {
    const { service, client } = setup();

    const result = await service.getSchedule(job);

    const command = client.send.mock.calls[0][0];

    expect(command.constructor.name).toBe("GetScheduleCommand");
    expect(command.input).toEqual({
      Name: `job-${jobId}`,
      GroupName: "task-scheduling-group",
    });

    expect(result).toEqual({
      scheduleArn: "arn:example:schedule",
      state: "ENABLED",
    });
  });

  it("rejects a mismatched schedule name before calling AWS", async () => {
    const { service, client } = setup();

    await expect(
      service.getSchedule({ ...job, scheduleName: "different-schedule" }),
    ).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(client.send).not.toHaveBeenCalled();
  });

  it("maps AWS errors through the existing scheduler error handler", async () => {
    const { service, client } = setup();

    const error = new Error("AWS unavailable");
    error.name = "InternalServerException";
    client.send.mockRejectedValue(error);

    await expect(service.getSchedule(job)).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });
  });
});
