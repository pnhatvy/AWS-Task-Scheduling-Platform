import { randomUUID } from "node:crypto";

import { loadConfig } from "../config/env.mjs";
import { JOB_STATUS } from "../constants/job-status.mjs";
import { JOB_LIMITS } from "../constants/limits.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";

import { JobRepository } from "../repositories/job.repository.mjs";
import { SchedulerService } from "./scheduler.service.mjs";
import { AppError } from "../utils/app-error.mjs";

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
    scheduler = new SchedulerService(),
  } = {}) {
    this.config = config;
    this.repository = repository;
    this.scheduler = scheduler;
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
      scheduleName: `job-${jobId}`,
      scheduleGroup: this.config.scheduleGroup,
      version: JOB_LIMITS.INITIAL_VERSION,
      createdAt: now,
      updatedAt: now,
    };

    await this.repository.create(job);

    try {
      await this.scheduler.createSchedule(job);
    } catch (error) {
      await this.repository.update(
        {
          ...job,
          status: JOB_STATUS.ERROR,
          lastError: "Schedule creation failed",
        },
        job.version,
        JOB_STATUS.CREATING,
      );

      throw new AppError(ERROR_CODE.SCHEDULER_ERROR, "Schedule creation failed", { cause: error });
    }

    try {
      return await this.repository.update(
        {
          ...job,
          status: JOB_STATUS.ACTIVE,
        },
        job.version,
        JOB_STATUS.CREATING,
      );
    } catch (error) {
      try {
        await this.scheduler.deleteSchedule(job);
      } catch {
        console.error("Schedule compensation failed", { jobId });
      }

      throw error;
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
      },
      version,
      JOB_STATUS.ACTIVE,
    );

    try {
      await this.scheduler.updateSchedule(updating);
    } catch (error) {
      await this.repository.update(
        {
          ...updating,
          status: JOB_STATUS.ERROR,
          lastError: "Schedule update failed",
        },
        updating.version,
        JOB_STATUS.UPDATING,
      );

      throw new AppError(ERROR_CODE.SCHEDULER_ERROR, "Schedule update failed", { cause: error });
    }

    return this.repository.update(
      {
        ...updating,
        status: JOB_STATUS.ACTIVE,
        lastError: undefined,
      },
      updating.version,
      JOB_STATUS.UPDATING,
    );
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
      },
      current.version,
      current.status,
    );

    try {
      await this.scheduler.deleteSchedule(deleting);
    } catch (error) {
      await this.repository.update(
        {
          ...deleting,
          status: JOB_STATUS.ERROR,
          lastError: "Schedule deletion failed",
        },
        deleting.version,
        JOB_STATUS.DELETING,
      );

      throw new AppError(ERROR_CODE.SCHEDULER_ERROR, "Schedule deletion failed", { cause: error });
    }

    await this.repository.softDelete(deleting, deleting.version);
  }
}
