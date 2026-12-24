import { describe, expect, it, vi } from "vitest";

import { ActivationRecoveryService } from "../../shared/services/activation-recovery.service.mjs";
import { buildScheduleInput } from "../../shared/utils/schedule-builder.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const nowMs = Date.parse("2026-12-25T10:10:00.000Z");
const token = "recovery-attempt-1";

const config = {
  region: "us-east-1",
  scheduleGroup: "task-scheduling-group",
  workerArn: "arn:aws:lambda:us-east-1:123456789012:function:task-scheduling-worker",
  schedulerRoleArn: "arn:aws:iam::123456789012:role/LabRole",
  dlqArn: "arn:aws:sqs:us-east-1:123456789012:task-scheduling-dlq",
};

const candidate = {
  jobId,
  version: 3,
  status: "ACTIVATING",
  scheduleState: "ENABLED",
  updatedAt: "2026-12-25T10:00:00.000Z",
  scheduleName: `job-${jobId}`,
  scheduleGroup: config.scheduleGroup,
  scheduleExpression: "rate(5 minutes)",
  timezone: "Asia/Ho_Chi_Minh",
  scheduleArn:
    "arn:aws:scheduler:us-east-1:123456789012:schedule/" + `task-scheduling-group/job-${jobId}`,
};

function schedule(state = "ENABLED") {
  return {
    ...buildScheduleInput(candidate, config, state),
    Arn: candidate.scheduleArn,
  };
}

function setup(job = candidate) {
  let currentTime = nowMs;

  const claimed = {
    ...candidate,
    version: 4,
    updatedAt: new Date(nowMs).toISOString(),
    activationRecoveryToken: token,
    activationRecoveryLeaseUntil: new Date(nowMs + 120_000).toISOString(),
  };

  const completed = {
    ...candidate,
    version: 5,
    status: "ACTIVE",
    updatedAt: new Date(nowMs).toISOString(),
  };

  const repository = {
    findById: vi.fn().mockResolvedValue(claimed).mockResolvedValueOnce(job),
    claimActivationRecovery: vi.fn().mockResolvedValue(claimed),
    completeActivationRecovery: vi.fn().mockResolvedValue(completed),
  };

  const scheduler = {
    getScheduleDetails: vi.fn().mockResolvedValue(schedule()),
    setScheduleState: vi.fn().mockResolvedValue({
      scheduleArn: candidate.scheduleArn,
    }),
  };

  const service = new ActivationRecoveryService({
    config,
    repository,
    scheduler,
    clock: () => currentTime,
    tokenFactory: () => token,
  });

  return {
    service,
    repository,
    scheduler,
    claimed,
    completed,
    options: { deadlineMs: nowMs + 60_000 },
    advanceTime(milliseconds) {
      currentTime += milliseconds;
    },
  };
}

describe("ActivationRecoveryService", () => {
  it("finalizes an already enabled schedule without updating Scheduler", async () => {
    const { service, repository, scheduler, options } = setup();

    expect(await service.recoverJob(jobId, options)).toEqual({
      jobId,
      outcome: "RECOVERED",
      version: 5,
      scheduleState: "ENABLED",
    });

    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
    expect(repository.claimActivationRecovery).toHaveBeenCalledWith({
      jobId,
      expectedVersion: 3,
      token,
      now: new Date(nowMs).toISOString(),
      staleBefore: new Date(nowMs - 300_000).toISOString(),
      leaseUntil: new Date(nowMs + 120_000).toISOString(),
    });
    expect(repository.completeActivationRecovery).toHaveBeenCalledWith({
      jobId,
      expectedVersion: 4,
      token,
      now: new Date(nowMs).toISOString(),
    });
  });

  it("enables a disabled schedule and reads it again before finalization", async () => {
    const { service, scheduler, claimed, options } = setup();

    scheduler.getScheduleDetails
      .mockResolvedValueOnce(schedule("DISABLED"))
      .mockResolvedValueOnce(schedule("ENABLED"));

    expect((await service.recoverJob(jobId, options)).outcome).toBe("RECOVERED");

    expect(scheduler.setScheduleState).toHaveBeenCalledWith(claimed, "ENABLED");
    expect(scheduler.getScheduleDetails).toHaveBeenCalledTimes(2);
  });

  it.each([
    ["JOB_NOT_FOUND", null],
    ["NOT_ACTIVATING", { ...candidate, status: "ACTIVE" }],
    ["NOT_STALE", { ...candidate, updatedAt: new Date(nowMs - 1_000).toISOString() }],
    [
      "LEASE_HELD",
      {
        ...candidate,
        activationRecoveryToken: "another-attempt",
        activationRecoveryLeaseUntil: new Date(nowMs + 30_000).toISOString(),
      },
    ],
  ])("skips a job with reason %s", async (reason, job) => {
    const { service, repository, scheduler, options } = setup(job);

    expect(await service.recoverJob(jobId, options)).toEqual({
      jobId,
      outcome: "SKIPPED",
      reason,
    });

    expect(repository.claimActivationRecovery).not.toHaveBeenCalled();
    expect(scheduler.getScheduleDetails).not.toHaveBeenCalled();
    expect(repository.completeActivationRecovery).not.toHaveBeenCalled();
  });

  it("stops when the recovery claim conflicts", async () => {
    const { service, repository, scheduler, options } = setup();
    const error = Object.assign(new Error("Claim conflict"), {
      code: "VERSION_CONFLICT",
    });

    repository.claimActivationRecovery.mockRejectedValue(error);

    await expect(service.recoverJob(jobId, options)).rejects.toBe(error);

    expect(scheduler.getScheduleDetails).not.toHaveBeenCalled();
    expect(repository.completeActivationRecovery).not.toHaveBeenCalled();
  });

  it("stops when ownership changes after claiming", async () => {
    const { service, repository, scheduler, claimed, options } = setup();

    repository.findById.mockResolvedValue({
      ...claimed,
      version: 5,
      activationRecoveryToken: "another-attempt",
    });

    await expect(service.recoverJob(jobId, options)).rejects.toMatchObject({
      code: "VERSION_CONFLICT",
    });

    expect(scheduler.getScheduleDetails).not.toHaveBeenCalled();
    expect(repository.completeActivationRecovery).not.toHaveBeenCalled();
  });

  it("does not finalize when Scheduler cannot be read", async () => {
    const { service, repository, scheduler, options } = setup();
    const error = new Error("Scheduler unavailable");

    scheduler.getScheduleDetails.mockRejectedValue(error);

    await expect(service.recoverJob(jobId, options)).rejects.toBe(error);

    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
    expect(repository.completeActivationRecovery).not.toHaveBeenCalled();
  });

  it("rejects mismatched schedule configuration", async () => {
    const { service, repository, scheduler, options } = setup();

    scheduler.getScheduleDetails.mockResolvedValue({
      ...schedule(),
      ScheduleExpression: "rate(1 minute)",
    });

    await expect(service.recoverJob(jobId, options)).rejects.toMatchObject({
      code: "INVALID_JOB_STATE",
    });

    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
    expect(repository.completeActivationRecovery).not.toHaveBeenCalled();
  });

  it("does not finalize when enable delivery fails", async () => {
    const { service, repository, scheduler, options } = setup();
    const error = new Error("Enable response unavailable");

    scheduler.getScheduleDetails.mockResolvedValue(schedule("DISABLED"));
    scheduler.setScheduleState.mockRejectedValue(error);

    await expect(service.recoverJob(jobId, options)).rejects.toBe(error);

    expect(repository.completeActivationRecovery).not.toHaveBeenCalled();
  });

  it("does not finalize if the post-update read still reports disabled", async () => {
    const { service, repository, scheduler, options } = setup();

    scheduler.getScheduleDetails.mockResolvedValue(schedule("DISABLED"));

    await expect(service.recoverJob(jobId, options)).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });

    expect(repository.completeActivationRecovery).not.toHaveBeenCalled();
  });

  it("accepts the exact finalized record after a lost completion response", async () => {
    const { service, repository, completed, options } = setup();

    repository.completeActivationRecovery.mockImplementation(async () => {
      repository.findById.mockResolvedValue(completed);
      throw new Error("Completion response lost");
    });

    expect((await service.recoverJob(jobId, options)).outcome).toBe("RECOVERED");
  });

  it("preserves the completion error when final state cannot be confirmed", async () => {
    const { service, repository, options } = setup();
    const error = new Error("Completion response lost");

    repository.completeActivationRecovery.mockRejectedValue(error);

    await expect(service.recoverJob(jobId, options)).rejects.toBe(error);
  });

  it("stops before claiming when the time budget is insufficient", async () => {
    const { service, repository } = setup();

    await expect(service.recoverJob(jobId, { deadlineMs: nowMs + 5_000 })).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });

    expect(repository.findById).not.toHaveBeenCalled();
    expect(repository.claimActivationRecovery).not.toHaveBeenCalled();
  });

  it("stops after a slow Scheduler read exhausts the time budget", async () => {
    const { service, repository, scheduler, advanceTime, options } = setup();

    scheduler.getScheduleDetails.mockImplementation(async () => {
      advanceTime(55_000);
      return schedule("DISABLED");
    });

    await expect(service.recoverJob(jobId, options)).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });

    expect(scheduler.setScheduleState).not.toHaveBeenCalled();
    expect(repository.completeActivationRecovery).not.toHaveBeenCalled();
  });

  it("rejects malformed existing lease metadata without claiming", async () => {
    const { service, repository, options } = setup({
      ...candidate,
      activationRecoveryToken: "old-attempt",
      activationRecoveryLeaseUntil: "invalid",
    });

    await expect(service.recoverJob(jobId, options)).rejects.toMatchObject({
      code: "INVALID_JOB_STATE",
    });

    expect(repository.claimActivationRecovery).not.toHaveBeenCalled();
  });
});
