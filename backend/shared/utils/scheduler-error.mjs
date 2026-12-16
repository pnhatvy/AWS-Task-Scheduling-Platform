import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "./app-error.mjs";

const UNAVAILABLE_ERRORS = new Set([
  "AccessDeniedException",
  "ThrottlingException",
  "InternalServerException",
  "ServiceQuotaExceededException",
]);

export function mapSchedulerError(error, operation) {
  if (error instanceof AppError) {
    return error;
  }

  if (UNAVAILABLE_ERRORS.has(error?.name)) {
    return new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, `Scheduler ${operation} is unavailable`, {
      cause: error,
    });
  }

  return new AppError(ERROR_CODE.SCHEDULER_ERROR, `Failed to ${operation} schedule`, {
    cause: error,
  });
}

export function isScheduleNotFound(error) {
  return error?.name === "ResourceNotFoundException";
}
