import { JOB_LIMITS, RESOURCE_DEFAULTS } from "../constants/limits.mjs";

function readPositiveInteger(value, fallback, name) {
  if (value === undefined) {
    return fallback;
  }

  if (!/^[1-9]\d*$/.test(value)) {
    throw new Error(`Invalid environment variable: ${name}`);
  }

  const parsed = Number(value);

  if (!Number.isSafeInteger(parsed)) {
    throw new Error(`Invalid environment variable: ${name}`);
  }

  return parsed;
}

function readActivationRecoveryIndex(value) {
  const name = value ?? RESOURCE_DEFAULTS.ACTIVATION_RECOVERY_INDEX;

  if (typeof name !== "string" || !/^[A-Za-z0-9_.-]{3,255}$/.test(name)) {
    throw new Error("Invalid environment variable: ACTIVATION_RECOVERY_INDEX");
  }

  return name;
}

export function loadConfig(env = process.env) {
  return Object.freeze({
    region: env.AWS_REGION || RESOURCE_DEFAULTS.REGION,

    jobsTable: env.JOBS_TABLE || RESOURCE_DEFAULTS.JOBS_TABLE,

    activationRecoveryIndex: readActivationRecoveryIndex(env.ACTIVATION_RECOVERY_INDEX),

    executionsTable: env.EXECUTIONS_TABLE || RESOURCE_DEFAULTS.EXECUTIONS_TABLE,

    scheduleGroup: env.SCHEDULE_GROUP || RESOURCE_DEFAULTS.SCHEDULE_GROUP,

    dlqName: env.DLQ_NAME || RESOURCE_DEFAULTS.DLQ_NAME,

    demoApiUrl: env.DEMO_API_URL || "",

    workerArn: env.WORKER_ARN || "",

    schedulerRoleArn: env.SCHEDULER_ROLE_ARN || "",

    dlqArn: env.DLQ_ARN || "",

    maxActiveJobs: readPositiveInteger(
      env.MAX_ACTIVE_JOBS,
      JOB_LIMITS.DEFAULT_MAX_ACTIVE_JOBS,
      "MAX_ACTIVE_JOBS",
    ),
  });
}
