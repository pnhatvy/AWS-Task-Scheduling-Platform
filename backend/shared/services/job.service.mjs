import { randomUUID } from "node:crypto";

import { loadConfig } from "../config/env.mjs";
import { JOB_STATUS, SCHEDULE_STATE } from "../constants/job-status.mjs";
import { JOB_LIMITS } from "../constants/limits.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";

import { JobRepository } from "../repositories/job.repository.mjs";
import { SchedulerService } from "./scheduler.service.mjs";
import { AppError } from "../utils/app-error.mjs";
import { mapSchedulerError } from "../utils/scheduler-error.mjs";
import { recoverFinalizedJob } from "../utils/job-recovery.mjs";

import {
  validateCreateJob,
  validateUpdateJob,
  validateJobConfiguration,
  validateJobId,
  validateListJobsQuery,
} from "../validators/job.validator.mjs";

export class JobService {
  constructor({
    config = loadConfig(),
    repository = new JobRepository({ config }),
    scheduler = new SchedulerService({ config }),
  } = {}) {
    this.config = config;
    this.repository = repository;
    this.scheduler = scheduler;
  }

  async recordScheduleFailure(job, operation, error) {
    const mappedError = mapSchedulerError(error, operation);

    const messages = {
      create: "Schedule creation failed",
      update: "Schedule update failed",
      delete: "Schedule deletion failed",
    };

    try {
      await this.repository.update(
        {
          ...job,
          status: JOB_STATUS.ERROR,
          scheduleState: SCHEDULE_STATE.UNKNOWN,
          lastError: messages[operation],
        },
        job.version,
        job.status,
      );
    } catch {
      console.error("Failed to persist scheduler error", {
        jobId: job.jobId,
        operation,
        errorCode: mappedError.code,
      });
    }

    throw mappedError;
  }

  async createJob(input) {
    const data = validateCreateJob(input, this.config);

    const activeCount = await this.repository.countActive();

    if (activeCount >= this.config.maxActiveJobs) {
      throw new AppError(ERROR_CODE.JOB_LIMIT_EXCEEDED, "Maximum active job limit reached");
    }

    const jobId = randomUUID();
    const now = new Date().toISOString();

    const job = {
      ...data,
      jobId,
      status: JOB_STATUS.CREATING,
      scheduleState: SCHEDULE_STATE.UNKNOWN,
      scheduleName: `job-${jobId}`,
      scheduleGroup: this.config.scheduleGroup,
      version: JOB_LIMITS.INITIAL_VERSION,
      createdAt: now,
      updatedAt: now,
    };

    await this.repository.create(job);

    let schedule;

    try {
      schedule = await this.scheduler.createSchedule(job);
    } catch (error) {
      await this.recordScheduleFailure(job, "create", error);
    }

    try {
      return await this.repository.update(
        {
          ...job,
          status: JOB_STATUS.ACTIVE,
          scheduleArn: schedule.scheduleArn,
          scheduleState: SCHEDULE_STATE.DISABLED,
        },
        job.version,
        JOB_STATUS.CREATING,
      );
    } catch (error) {
      return recoverFinalizedJob({
        repository: this.repository,
        jobId,
        expectedVersion: job.version + 1,
        expectedStatus: JOB_STATUS.ACTIVE,
        expectedScheduleState: SCHEDULE_STATE.DISABLED,
        expectedScheduleArn: schedule.scheduleArn,
        operation: "create",
        originalError: error,
      });
    }
  }

  async getJob(jobId) {
    validateJobId(jobId);

    const job = await this.repository.findById(jobId);

    if (!job || job.status === JOB_STATUS.DELETED) {
      throw new AppError(ERROR_CODE.JOB_NOT_FOUND, "Job not found");
    }

    return job;
  }

  async listJobs(query = {}) {
    const pagination = validateListJobsQuery(query);

    return this.repository.list(pagination);
  }

  async updateJob(jobId, input) {
    const update = validateUpdateJob(input);
    const current = await this.getJob(jobId);

    if (current.scheduleState !== SCHEDULE_STATE.DISABLED) {
      throw new AppError(
        ERROR_CODE.INVALID_JOB_STATE,
        "Only jobs with a confirmed disabled schedule state can be updated",
      );
    }

    if (current.status !== JOB_STATUS.ACTIVE) {
      throw new AppError(ERROR_CODE.INVALID_JOB_STATE, "Only active jobs can be updated");
    }

    if (current.version !== update.version) {
      throw new AppError(ERROR_CODE.VERSION_CONFLICT, "Job version does not match");
    }

    const { version, retryPolicy, ...changes } = update;

    const merged = {
      ...current,
      ...changes,
      retryPolicy: {
        ...current.retryPolicy,
        ...retryPolicy,
      },
    };

    if (merged.httpMethod === "GET") {
      if (changes.requestBody !== undefined) {
        throw new AppError(
          ERROR_CODE.VALIDATION_ERROR,
          "GET requests must not contain a request body",
        );
      }

      delete merged.requestBody;
    }

    const validated = validateJobConfiguration(merged, this.config);

    const updating = await this.repository.update(
      {
        ...validated,
        status: JOB_STATUS.UPDATING,
        scheduleState: SCHEDULE_STATE.UNKNOWN,
      },
      version,
      JOB_STATUS.ACTIVE,
    );

    let schedule;

    try {
      schedule = await this.scheduler.updateSchedule(updating);
    } catch (error) {
      await this.recordScheduleFailure(updating, "update", error);
    }

    try {
      return await this.repository.update(
        {
          ...updating,
          status: JOB_STATUS.ACTIVE,
          scheduleArn: schedule.scheduleArn,
          scheduleState: SCHEDULE_STATE.DISABLED,
          lastError: undefined,
        },
        updating.version,
        JOB_STATUS.UPDATING,
      );
    } catch (error) {
      return recoverFinalizedJob({
        repository: this.repository,
        jobId,
        expectedVersion: updating.version + 1,
        expectedStatus: JOB_STATUS.ACTIVE,
        expectedScheduleState: SCHEDULE_STATE.DISABLED,
        expectedScheduleArn: schedule.scheduleArn,
        operation: "update",
        originalError: error,
      });
    }
  }

  async activateJob(jobId, version) {
    if (!Number.isSafeInteger(version) || version < 1) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Valid job version is required");
    }

    const current = await this.getJob(jobId);

    if (current.status !== JOB_STATUS.ACTIVE) {
      throw new AppError(ERROR_CODE.INVALID_JOB_STATE, "Only active jobs can be activated");
    }

    if (current.scheduleState !== SCHEDULE_STATE.DISABLED) {
      throw new AppError(
        ERROR_CODE.INVALID_JOB_STATE,
        "Only jobs with a disabled schedule can be activated",
      );
    }

    if (current.version !== version) {
      throw new AppError(ERROR_CODE.VERSION_CONFLICT, "Job version does not match");
    }

    const activating = await this.repository.update(
      {
        ...current,
        status: JOB_STATUS.ACTIVATING,
        scheduleState: SCHEDULE_STATE.ENABLED,
      },
      version,
      JOB_STATUS.ACTIVE,
    );

    let schedule;

    try {
      schedule = await this.scheduler.setScheduleState(activating, SCHEDULE_STATE.ENABLED);
    } catch (error) {
      console.error("Schedule activation requires reconciliation", { jobId });
      throw error;
    }

    const scheduleArn = schedule.scheduleArn ?? activating.scheduleArn;

    try {
      return await this.repository.update(
        {
          ...activating,
          status: JOB_STATUS.ACTIVE,
          scheduleState: SCHEDULE_STATE.ENABLED,
          scheduleArn,
        },
        activating.version,
        JOB_STATUS.ACTIVATING,
      );
    } catch (error) {
      return recoverFinalizedJob({
        repository: this.repository,
        jobId,
        expectedVersion: activating.version + 1,
        expectedStatus: JOB_STATUS.ACTIVE,
        expectedScheduleState: SCHEDULE_STATE.ENABLED,
        expectedScheduleArn: scheduleArn,
        operation: "activate",
        originalError: error,
      });
    }
  }

  async inspectActivation(jobId) {
    const job = await this.getJob(jobId);

    if (job.status !== JOB_STATUS.ACTIVATING) {
      throw new AppError(
        ERROR_CODE.INVALID_JOB_STATE,
        "Only activating jobs can be inspected for activation",
      );
    }

    const schedule = await this.scheduler.getSchedule(job);

    const arnMatches =
      typeof job.scheduleArn === "string" && typeof schedule.scheduleArn === "string"
        ? job.scheduleArn === schedule.scheduleArn
        : null;

    return {
      jobId: job.jobId,
      version: job.version,
      jobStatus: job.status,
      desiredScheduleState: job.scheduleState,
      actualScheduleState: schedule.state,
      arnMatches,
    };
  }

  async deleteJob(jobId) {
    const current = await this.getJob(jobId);

    const allowedStatuses = [JOB_STATUS.ACTIVE, JOB_STATUS.PAUSED, JOB_STATUS.ERROR];

    if (!allowedStatuses.includes(current.status)) {
      throw new AppError(
        ERROR_CODE.INVALID_JOB_STATE,
        "Job cannot be deleted in its current state",
      );
    }

    const deleting = await this.repository.update(
      {
        ...current,
        status: JOB_STATUS.DELETING,
        scheduleState: SCHEDULE_STATE.UNKNOWN,
      },
      current.version,
      current.status,
    );

    try {
      await this.scheduler.deleteSchedule(deleting);
    } catch (error) {
      await this.recordScheduleFailure(deleting, "delete", error);
    }

    try {
      await this.repository.softDelete(
        {
          ...deleting,
          scheduleState: SCHEDULE_STATE.DELETED,
        },
        deleting.version,
      );
    } catch (error) {
      await recoverFinalizedJob({
        repository: this.repository,
        jobId,
        expectedVersion: deleting.version + 1,
        expectedStatus: JOB_STATUS.DELETED,
        expectedScheduleState: SCHEDULE_STATE.DELETED,
        expectedScheduleArn: deleting.scheduleArn,
        operation: "delete",
        originalError: error,
      });
    }
  }
}
