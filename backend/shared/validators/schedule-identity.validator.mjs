import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";

const JOB_ID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const SCHEDULE_GROUP_PATTERN = /^[A-Za-z0-9_.-]{1,64}$/;

export function validateScheduleIdentity(job, config) {
  if (
    typeof config?.scheduleGroup !== "string" ||
    !SCHEDULE_GROUP_PATTERN.test(config.scheduleGroup)
  ) {
    throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Invalid schedule group configuration");
  }

  if (
    typeof job?.jobId !== "string" ||
    !JOB_ID_PATTERN.test(job.jobId) ||
    job.scheduleGroup !== config.scheduleGroup ||
    job.scheduleName !== `job-${job.jobId}`
  ) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid job schedule identity");
  }
}

export function validateScheduleVersion(job) {
  if (!Number.isSafeInteger(job?.version) || job.version < 1) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid job schedule version");
  }
}
