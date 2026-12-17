import { z } from "zod";

import { ERROR_CODE } from "../constants/error-codes.mjs";
import { EXECUTION_LIMITS } from "../constants/limits.mjs";
import { AppError } from "../utils/app-error.mjs";

const executionEventSchema = z.strictObject({
  jobId: z.uuid(),

  scheduledAt: z.iso.datetime(),

  schedulerExecutionId: z
    .string()
    .trim()
    .min(1)
    .max(EXECUTION_LIMITS.SCHEDULER_EXECUTION_ID_MAX_LENGTH),
});

export function validateExecutionEvent(event) {
  const result = executionEventSchema.safeParse(event);

  if (!result.success) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution event");
  }

  const scheduledTime = Date.parse(result.data.scheduledAt);

  if (!Number.isFinite(scheduledTime)) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid scheduled execution time");
  }

  return {
    jobId: result.data.jobId.toLowerCase(),

    scheduledAt: new Date(scheduledTime).toISOString(),

    schedulerExecutionId: result.data.schedulerExecutionId,
  };
}
