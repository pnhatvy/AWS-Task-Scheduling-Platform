import { z } from "zod";

import {
  ACTIVATION_RECOVERY_MAX_INVOCATION_MS,
  loadActivationRecoveryConfig,
} from "../../shared/config/activation-recovery.mjs";
import { loadConfig } from "../../shared/config/env.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";
import { JobRepository } from "../../shared/repositories/job.repository.mjs";
import { ActivationRecoveryBatchService } from "../../shared/services/activation-recovery-batch.service.mjs";
import { ActivationRecoveryService } from "../../shared/services/activation-recovery.service.mjs";
import { SchedulerService } from "../../shared/services/scheduler.service.mjs";
import { AppError } from "../../shared/utils/app-error.mjs";

export const RECOVERY_EVENT_SOURCE = "task-scheduling.activation-recovery";

const eventSchema = z.strictObject({
  source: z.literal(RECOVERY_EVENT_SOURCE),
  version: z.literal(1),
  cursor: z
    .string()
    .min(1)
    .max(1024)
    .regex(/^[A-Za-z0-9_-]+$/)
    .optional(),
});

export function createHandler({
  batch,
  enabled = false,
  runBudgetMs = 50_000,
  clock = Date.now,
  logger = console,
} = {}) {
  if (
    !Number.isSafeInteger(runBudgetMs) ||
    runBudgetMs <= 0 ||
    runBudgetMs >= ACTIVATION_RECOVERY_MAX_INVOCATION_MS ||
    (enabled === true && typeof batch?.run !== "function")
  ) {
    throw new AppError(
      ERROR_CODE.VALIDATION_ERROR,
      "Invalid activation recovery handler configuration",
    );
  }

  return async function handleRecovery(event, context) {
    if (enabled !== true) {
      logger.info("Activation recovery is disabled");
      return { outcome: "DISABLED" };
    }

    try {
      const parsed = eventSchema.safeParse(event);

      if (!parsed.success) {
        throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid activation recovery event");
      }

      if (typeof context?.getRemainingTimeInMillis !== "function") {
        throw new AppError(
          ERROR_CODE.SERVICE_UNAVAILABLE,
          "Recovery Lambda context is unavailable",
        );
      }

      const remainingMs = context.getRemainingTimeInMillis();

      if (
        !Number.isSafeInteger(remainingMs) ||
        remainingMs <= 0 ||
        remainingMs > ACTIVATION_RECOVERY_MAX_INVOCATION_MS
      ) {
        throw new AppError(
          ERROR_CODE.SERVICE_UNAVAILABLE,
          "Recovery Lambda remaining time must be between 1 and 60000 milliseconds",
        );
      }

      const nowMs = clock();

      if (!Number.isSafeInteger(nowMs) || nowMs < 0) {
        throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid recovery clock");
      }

      const summary = await batch.run({
        deadlineMs: nowMs + Math.min(remainingMs, runBudgetMs),
        ...(parsed.data.cursor === undefined ? {} : { cursor: parsed.data.cursor }),
      });

      logger.info("Activation recovery batch result", {
        ...summary,
        requestId: context.awsRequestId,
      });

      if (summary.failedCount > 0) {
        throw new AppError(
          ERROR_CODE.SERVICE_UNAVAILABLE,
          "Activation recovery batch requires investigation",
        );
      }

      return summary;
    } catch (error) {
      logger.error("Activation recovery invocation failed", {
        requestId: context?.awsRequestId,
        errorCode: typeof error?.code === "string" ? error.code : ERROR_CODE.INTERNAL_ERROR,
      });

      throw error;
    }
  };
}

export function createRuntimeHandler(
  env = process.env,
  { logger = console, clock = Date.now } = {},
) {
  const recoveryConfig = loadActivationRecoveryConfig(env);

  if (!recoveryConfig.enabled) {
    return createHandler({ enabled: false, logger, clock });
  }

  const config = loadConfig(env);
  const repository = new JobRepository({ config });
  const scheduler = new SchedulerService({ config });

  const recoveryService = new ActivationRecoveryService({
    config,
    repository,
    scheduler,
    staleAfterMs: recoveryConfig.staleAfterMs,
    leaseMs: recoveryConfig.leaseMs,
    minimumRemainingMs: recoveryConfig.minimumRemainingMs,
    clock,
  });

  const batch = new ActivationRecoveryBatchService({
    repository,
    recoveryService,
    maxJobs: recoveryConfig.maxJobs,
    maxEvaluatedItems: recoveryConfig.maxEvaluatedItems,
    pageSize: recoveryConfig.pageSize,
    maxPages: recoveryConfig.maxPages,
    clock,
    logger,
  });

  return createHandler({
    batch,
    enabled: true,
    runBudgetMs: recoveryConfig.runBudgetMs,
    clock,
    logger,
  });
}

let runtimeHandler;

export async function handler(event, context) {
  runtimeHandler ??= createRuntimeHandler();
  return runtimeHandler(event, context);
}
