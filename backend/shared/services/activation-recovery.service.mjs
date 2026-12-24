import { randomUUID } from "node:crypto";

import { loadConfig } from "../config/env.mjs";
import { JOB_STATUS, SCHEDULE_STATE } from "../constants/job-status.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { JobRepository } from "../repositories/job.repository.mjs";
import { AppError } from "../utils/app-error.mjs";
import { assertActivationRecoverySchedule } from "../validators/activation-recovery.validator.mjs";
import { validateJobId } from "../validators/job.validator.mjs";
import { SchedulerService } from "./scheduler.service.mjs";

function parseTimestamp(value) {
  if (typeof value !== "string" || value.length !== 24) {
    return null;
  }

  const milliseconds = Date.parse(value);

  if (!Number.isFinite(milliseconds) || new Date(milliseconds).toISOString() !== value) {
    return null;
  }

  return milliseconds;
}

export class ActivationRecoveryService {
  constructor({
    config = loadConfig(),
    repository = new JobRepository({ config }),
    scheduler = new SchedulerService({ config }),
    staleAfterMs = 300_000,
    leaseMs = 120_000,
    minimumRemainingMs = 10_000,
    clock = Date.now,
    tokenFactory = randomUUID,
  } = {}) {
    if (
      ![staleAfterMs, leaseMs, minimumRemainingMs].every(
        (value) => Number.isSafeInteger(value) && value > 0,
      ) ||
      leaseMs <= minimumRemainingMs
    ) {
      throw new AppError(
        ERROR_CODE.VALIDATION_ERROR,
        "Invalid activation recovery timing configuration",
      );
    }

    this.config = config;
    this.repository = repository;
    this.scheduler = scheduler;
    this.staleAfterMs = staleAfterMs;
    this.leaseMs = leaseMs;
    this.minimumRemainingMs = minimumRemainingMs;
    this.clock = clock;
    this.tokenFactory = tokenFactory;
  }

  checkBudget(deadlineMs, leaseUntilMs = Infinity) {
    const nowMs = this.clock();

    if (!Number.isSafeInteger(nowMs) || nowMs < 0 || !Number.isSafeInteger(deadlineMs)) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "A valid recovery deadline is required");
    }

    if (
      nowMs + this.minimumRemainingMs >= deadlineMs ||
      nowMs + this.minimumRemainingMs >= leaseUntilMs
    ) {
      throw new AppError(
        ERROR_CODE.SERVICE_UNAVAILABLE,
        "Insufficient time to continue activation recovery",
      );
    }

    return nowMs;
  }

  async assertOwnership(claimed, deadlineMs) {
    const leaseUntilMs = parseTimestamp(claimed.activationRecoveryLeaseUntil);

    if (leaseUntilMs === null) {
      throw new AppError(ERROR_CODE.INVALID_JOB_STATE, "Invalid recovery lease");
    }

    this.checkBudget(deadlineMs, leaseUntilMs);

    const current = await this.repository.findById(claimed.jobId);

    if (
      !current ||
      current.jobId !== claimed.jobId ||
      current.status !== JOB_STATUS.ACTIVATING ||
      current.scheduleState !== SCHEDULE_STATE.ENABLED ||
      current.version !== claimed.version ||
      current.activationRecoveryToken !== claimed.activationRecoveryToken ||
      current.activationRecoveryLeaseUntil !== claimed.activationRecoveryLeaseUntil
    ) {
      throw new AppError(ERROR_CODE.VERSION_CONFLICT, "Activation recovery ownership has changed");
    }

    this.checkBudget(deadlineMs, leaseUntilMs);

    return current;
  }

  isFinalized(current, claimed) {
    return (
      current?.jobId === claimed.jobId &&
      current.status === JOB_STATUS.ACTIVE &&
      current.scheduleState === SCHEDULE_STATE.ENABLED &&
      current.scheduleArn === claimed.scheduleArn &&
      current.version === claimed.version + 1 &&
      current.activationRecoveryToken === undefined &&
      current.activationRecoveryLeaseUntil === undefined
    );
  }

  async recoverJob(jobId, { deadlineMs } = {}) {
    validateJobId(jobId);

    const startedAtMs = this.checkBudget(deadlineMs);
    const job = await this.repository.findById(jobId);

    if (!job) {
      return { jobId, outcome: "SKIPPED", reason: "JOB_NOT_FOUND" };
    }

    if (job.status !== JOB_STATUS.ACTIVATING || job.scheduleState !== SCHEDULE_STATE.ENABLED) {
      return { jobId, outcome: "SKIPPED", reason: "NOT_ACTIVATING" };
    }

    const updatedAtMs = parseTimestamp(job.updatedAt);

    if (updatedAtMs === null) {
      throw new AppError(
        ERROR_CODE.INVALID_JOB_STATE,
        "Activation timestamp requires investigation",
      );
    }

    if (updatedAtMs > startedAtMs - this.staleAfterMs) {
      return { jobId, outcome: "SKIPPED", reason: "NOT_STALE" };
    }

    const hasToken = job.activationRecoveryToken !== undefined;
    const hasLease = job.activationRecoveryLeaseUntil !== undefined;

    if (hasToken || hasLease) {
      const existingLeaseMs = parseTimestamp(job.activationRecoveryLeaseUntil);

      if (
        typeof job.activationRecoveryToken !== "string" ||
        !job.activationRecoveryToken.trim() ||
        existingLeaseMs === null
      ) {
        throw new AppError(
          ERROR_CODE.INVALID_JOB_STATE,
          "Existing recovery lease requires investigation",
        );
      }

      if (existingLeaseMs > startedAtMs) {
        return { jobId, outcome: "SKIPPED", reason: "LEASE_HELD" };
      }
    }

    const claimAtMs = this.checkBudget(deadlineMs);
    const leaseUntilMs = claimAtMs + this.leaseMs;

    // The lease must outlast the invocation deadline supplied by the handler.
    if (deadlineMs >= leaseUntilMs) {
      throw new AppError(
        ERROR_CODE.VALIDATION_ERROR,
        "Recovery lease must outlast the invocation deadline",
      );
    }

    const claimed = await this.repository.claimActivationRecovery({
      jobId,
      expectedVersion: job.version,
      token: this.tokenFactory(),
      now: new Date(claimAtMs).toISOString(),
      staleBefore: new Date(claimAtMs - this.staleAfterMs).toISOString(),
      leaseUntil: new Date(leaseUntilMs).toISOString(),
    });

    await this.assertOwnership(claimed, deadlineMs);

    let details = await this.scheduler.getScheduleDetails(claimed);
    let observed = assertActivationRecoverySchedule(claimed, details, this.config);

    if (observed.state === SCHEDULE_STATE.DISABLED) {
      await this.assertOwnership(claimed, deadlineMs);

      this.checkBudget(deadlineMs, leaseUntilMs);
      await this.scheduler.setScheduleState(claimed, SCHEDULE_STATE.ENABLED);

      this.checkBudget(deadlineMs, leaseUntilMs);
      details = await this.scheduler.getScheduleDetails(claimed);
      observed = assertActivationRecoverySchedule(claimed, details, this.config);

      if (observed.state !== SCHEDULE_STATE.ENABLED) {
        throw new AppError(
          ERROR_CODE.SERVICE_UNAVAILABLE,
          "Schedule activation could not be confirmed",
        );
      }
    }

    await this.assertOwnership(claimed, deadlineMs);

    const completedAtMs = this.checkBudget(deadlineMs, leaseUntilMs);
    let completed;

    try {
      completed = await this.repository.completeActivationRecovery({
        jobId,
        expectedVersion: claimed.version,
        token: claimed.activationRecoveryToken,
        now: new Date(completedAtMs).toISOString(),
      });

      if (!this.isFinalized(completed, claimed)) {
        throw new AppError(
          ERROR_CODE.DATABASE_ERROR,
          "Activation recovery completion could not be confirmed",
        );
      }
    } catch (originalError) {
      // A write can succeed even when its response is lost.
      // Accept only the exact expected finalized version and state.
      try {
        this.checkBudget(deadlineMs);
        const current = await this.repository.findById(jobId);

        if (this.isFinalized(current, claimed)) {
          completed = current;
        }
      } catch {
        // Preserve the original failure when verification is unavailable.
      }

      if (!completed || !this.isFinalized(completed, claimed)) {
        throw originalError;
      }
    }

    return {
      jobId,
      outcome: "RECOVERED",
      version: completed.version,
      scheduleState: completed.scheduleState,
    };
  }
}
