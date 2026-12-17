import { loadConfig } from "../config/env.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";

import { JOB_STATUS, SCHEDULE_STATE } from "../constants/job-status.mjs";

import { JobRepository } from "../repositories/job.repository.mjs";
import { AppError } from "../utils/app-error.mjs";

import { validateJobExecutionConfiguration } from "../validators/job-execution.validator.mjs";

export class JobLoaderService {
  constructor({ config = loadConfig(), repository = new JobRepository({ config }) } = {}) {
    this.config = config;
    this.repository = repository;
  }

  async loadJob(jobId) {
    const job = await this.repository.findById(jobId);

    if (!job) {
      throw new AppError(ERROR_CODE.JOB_NOT_FOUND, "Job does not exist");
    }

    if (job.jobId !== jobId) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Job identity does not match");
    }

    const executableStatuses = [JOB_STATUS.ACTIVE, JOB_STATUS.ACTIVATING];

    if (!executableStatuses.includes(job.status) || job.scheduleState !== SCHEDULE_STATE.ENABLED) {
      throw new AppError(ERROR_CODE.INVALID_JOB_STATE, "Job is not enabled for execution");
    }

    return validateJobExecutionConfiguration(job, this.config);
  }
}
