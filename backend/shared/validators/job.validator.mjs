import { z } from "zod";

import { JOB_LIMITS, PAGINATION_LIMITS } from "../constants/limits.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";

import { validateEndpoint } from "./endpoint.validator.mjs";

import { validateScheduleExpression, validateTimezone } from "./schedule.validator.mjs";

const retryPolicyFields = {
  maxRetries: z.number().int().min(JOB_LIMITS.MAX_RETRIES_MIN).max(JOB_LIMITS.MAX_RETRIES_MAX),

  baseDelayMs: z.number().int().min(JOB_LIMITS.BASE_DELAY_MIN_MS).max(JOB_LIMITS.BASE_DELAY_MAX_MS),
};

const retryPolicySchema = z.strictObject({
  maxRetries: retryPolicyFields.maxRetries.default(JOB_LIMITS.MAX_RETRIES_DEFAULT),
  baseDelayMs: retryPolicyFields.baseDelayMs.default(JOB_LIMITS.BASE_DELAY_DEFAULT_MS),
});

const jobFields = {
  name: z.string().trim().min(JOB_LIMITS.NAME_MIN_LENGTH).max(JOB_LIMITS.NAME_MAX_LENGTH),

  description: z.string().trim().max(JOB_LIMITS.DESCRIPTION_MAX_LENGTH),

  endpoint: z.string().url(),

  httpMethod: z.enum(["GET", "POST"]),

  requestBody: z.record(z.string(), z.json()),

  scheduleExpression: z.string().trim().min(1),

  timezone: z.string().trim().min(1),

  timeoutMs: z.number().int().min(JOB_LIMITS.TIMEOUT_MIN_MS).max(JOB_LIMITS.TIMEOUT_MAX_MS),
};

const createJobSchema = z.strictObject({
  ...jobFields,

  description: jobFields.description.optional(),

  requestBody: jobFields.requestBody.optional(),

  timezone: jobFields.timezone.default(JOB_LIMITS.DEFAULT_TIMEZONE),

  timeoutMs: jobFields.timeoutMs.default(JOB_LIMITS.TIMEOUT_DEFAULT_MS),

  retryPolicy: retryPolicySchema.default({
    maxRetries: JOB_LIMITS.MAX_RETRIES_DEFAULT,
    baseDelayMs: JOB_LIMITS.BASE_DELAY_DEFAULT_MS,
  }),
});

const updateJobSchema = z
  .strictObject({
    ...jobFields,

    retryPolicy: z.strictObject(retryPolicyFields).partial(),
  })
  .partial()
  .extend({
    version: z.number().int().min(1),
  });

const listJobsSchema = z.strictObject({
  limit: z
    .string()
    .regex(/^[1-9]\d*$/)
    .transform(Number)
    .pipe(z.number().int().min(PAGINATION_LIMITS.MIN_LIMIT).max(PAGINATION_LIMITS.MAX_LIMIT))
    .optional(),

  cursor: z.string().min(1).optional(),
});

function parseSchema(schema, input) {
  const result = schema.safeParse(input);

  if (!result.success) {
    const message = result.error.issues
      .map((issue) => {
        const path = issue.path.join(".") || "request";
        return `${path}: ${issue.message}`;
      })
      .join("; ");

    throw new AppError(ERROR_CODE.VALIDATION_ERROR, message.slice(0, 500));
  }

  return result.data;
}

export function validateJobConfiguration(job, config) {
  const endpoint = validateEndpoint(job.endpoint, job.httpMethod, config.demoApiUrl);

  const scheduleExpression = validateScheduleExpression(job.scheduleExpression);

  const timezone = validateTimezone(job.timezone);

  if (job.httpMethod === "GET" && job.requestBody !== undefined) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "GET requests must not contain a request body");
  }

  if (job.requestBody !== undefined) {
    const size = Buffer.byteLength(JSON.stringify(job.requestBody), "utf8");

    if (size > JOB_LIMITS.REQUEST_BODY_MAX_BYTES) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Request body exceeds 16 KB");
    }
  }

  return {
    ...job,
    endpoint,
    scheduleExpression,
    timezone,
  };
}

export function validateCreateJob(input, config) {
  const job = parseSchema(createJobSchema, input);

  return validateJobConfiguration(job, config);
}

export function validateUpdateJob(input) {
  const update = parseSchema(updateJobSchema, input);

  if (Object.keys(update).length === 1) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "At least one field must be updated");
  }

  if (update.retryPolicy && Object.keys(update.retryPolicy).length === 0) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Retry policy update must not be empty");
  }

  return update;
}

export function validateJobId(jobId) {
  return parseSchema(z.uuid(), jobId);
}

export function validateListJobsQuery(input = {}) {
  const query = parseSchema(listJobsSchema, input);

  return {
    limit: query.limit ?? PAGINATION_LIMITS.DEFAULT_LIMIT,
    cursor: query.cursor,
  };
}
