import { ERROR_CODE } from "../constants/error-codes.mjs";
import { SCHEDULER_LIMITS } from "../constants/limits.mjs";
import { AppError } from "./app-error.mjs";
import { SCHEDULE_STATE } from "../constants/job-status.mjs";
import { validateScheduleIdentity } from "../validators/schedule-identity.validator.mjs";

function validateSchedulerConfig(config) {
  if (!["us-east-1", "us-west-2"].includes(config?.region)) {
    throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Unsupported AWS region");
  }
  const requiredFields = ["workerArn", "schedulerRoleArn", "dlqArn", "scheduleGroup"];

  for (const field of requiredFields) {
    if (typeof config[field] !== "string" || !config[field].trim()) {
      throw new AppError(
        ERROR_CODE.SERVICE_UNAVAILABLE,
        `Missing scheduler configuration: ${field}`,
      );
    }
  }

  const workerPattern = /^arn:aws:lambda:([a-z0-9-]+):(\d{12}):function:task-scheduling-worker$/;

  const rolePattern = /^arn:aws:iam::(\d{12}):role\/LabRole$/;

  const dlqPattern = /^arn:aws:sqs:([a-z0-9-]+):(\d{12}):task-scheduling-dlq$/;

  const worker = config.workerArn.match(workerPattern);
  const role = config.schedulerRoleArn.match(rolePattern);
  const dlq = config.dlqArn.match(dlqPattern);

  if (
    !worker ||
    !role ||
    !dlq ||
    worker[1] !== config.region ||
    dlq[1] !== config.region ||
    worker[2] !== role[1] ||
    worker[2] !== dlq[2]
  ) {
    throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Invalid scheduler resource configuration");
  }
}

export function buildScheduleTarget(job, config) {
  validateScheduleIdentity(job, config);
  validateSchedulerConfig(config);

  return {
    Arn: config.workerArn,

    RoleArn: config.schedulerRoleArn,

    Input: JSON.stringify({
      jobId: job.jobId,
      scheduledAt: "<aws.scheduler.scheduled-time>",
      schedulerExecutionId: "<aws.scheduler.execution-id>",
    }),

    DeadLetterConfig: {
      Arn: config.dlqArn,
    },

    RetryPolicy: {
      MaximumEventAgeInSeconds: SCHEDULER_LIMITS.MAXIMUM_EVENT_AGE_SECONDS,

      MaximumRetryAttempts: SCHEDULER_LIMITS.MAXIMUM_RETRY_ATTEMPTS,
    },
  };
}

export function buildScheduleInput(job, config, state = SCHEDULE_STATE.DISABLED) {
  if (![SCHEDULE_STATE.DISABLED, SCHEDULE_STATE.ENABLED].includes(state)) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid desired schedule state");
  }
  validateScheduleIdentity(job, config);

  return {
    Name: job.scheduleName,

    GroupName: config.scheduleGroup,

    ScheduleExpression: job.scheduleExpression,

    ScheduleExpressionTimezone: job.timezone,

    FlexibleTimeWindow: {
      Mode: SCHEDULER_LIMITS.FLEXIBLE_TIME_WINDOW_MODE,
    },

    State: state,

    ActionAfterCompletion: SCHEDULER_LIMITS.ACTION_AFTER_COMPLETION,

    Target: buildScheduleTarget(job, config),
  };
}
