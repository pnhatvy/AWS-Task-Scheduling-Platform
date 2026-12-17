import { z } from "zod";

import { ERROR_CODE } from "../constants/error-codes.mjs";
import { JOB_LIMITS } from "../constants/limits.mjs";
import { HTTP_METHOD } from "../constants/job-status.mjs";
import { AppError } from "../utils/app-error.mjs";
import { validateEndpoint } from "./endpoint.validator.mjs";

const jobExecutionSchema = z.object({
  jobId: z.uuid(),

  version: z.number().int().positive(),

  endpoint: z.string().url(),

  httpMethod: z.enum([HTTP_METHOD.GET, HTTP_METHOD.POST]),

  requestBody: z.record(z.string(), z.json()).optional(),

  timeoutMs: z.number().int().min(JOB_LIMITS.TIMEOUT_MIN_MS).max(JOB_LIMITS.TIMEOUT_MAX_MS),

  retryPolicy: z.object({
    maxRetries: z.number().int().min(JOB_LIMITS.MAX_RETRIES_MIN).max(JOB_LIMITS.MAX_RETRIES_MAX),

    baseDelayMs: z
      .number()
      .int()
      .min(JOB_LIMITS.BASE_DELAY_MIN_MS)
      .max(JOB_LIMITS.BASE_DELAY_MAX_MS),
  }),
});

export function validateJobExecutionConfiguration(job, config) {
  const result = jobExecutionSchema.safeParse(job);

  if (!result.success) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid job execution configuration");
  }

  const data = result.data;

  if (data.httpMethod === HTTP_METHOD.GET && data.requestBody !== undefined) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "GET requests cannot contain a request body");
  }

  if (data.requestBody !== undefined) {
    const bodySize = Buffer.byteLength(JSON.stringify(data.requestBody), "utf8");

    if (bodySize > JOB_LIMITS.REQUEST_BODY_MAX_BYTES) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Request body exceeds the allowed size");
    }
  }

  const endpoint = validateEndpoint(data.endpoint, data.httpMethod, config.demoApiUrl);

  return {
    ...data,
    endpoint,
  };
}
