import { randomUUID } from "node:crypto";

import { loadConfig } from "../config/env.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { EXECUTION_LIMITS } from "../constants/limits.mjs";

import { EXECUTION_STATUS, EXECUTION_CLAIM_RESULT } from "../constants/job-status.mjs";

import { ExecutionRepository } from "../repositories/execution.repository.mjs";
import { AppError } from "../utils/app-error.mjs";
import { createExecutionIdentity } from "../utils/execution-key.mjs";
import { validateExecutionEvent } from "../validators/execution.validator.mjs";

export class ExecutionLifecycleService {
  constructor({
    config = loadConfig(),
    repository = new ExecutionRepository({ config }),
    clock = () => Date.now(),
    createOwnerToken = () => randomUUID(),
  } = {}) {
    this.repository = repository;
    this.clock = clock;
    this.createOwnerToken = createOwnerToken;
  }

  async begin(event, job) {
    const validatedEvent = validateExecutionEvent(event);

    if (job.jobId !== validatedEvent.jobId) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Execution job identity does not match");
    }

    const identity = createExecutionIdentity(validatedEvent);
    const now = this.clock();

    const execution = {
      jobId: validatedEvent.jobId,
      executionId: identity.executionId,
      executionKey: identity.executionKey,

      schedulerExecutionId: validatedEvent.schedulerExecutionId,

      jobVersion: job.version,
      endpoint: job.endpoint,
      httpMethod: job.httpMethod,

      scheduledAt: validatedEvent.scheduledAt,
      startedAt: new Date(now).toISOString(),

      scheduleDelayMs: now - Date.parse(validatedEvent.scheduledAt),

      ownerToken: this.createOwnerToken(),
    };

    const result = await this.repository.claim(execution);

    if (result.claimed) {
      return {
        outcome: EXECUTION_CLAIM_RESULT.CLAIMED,
        execution: result.execution,
      };
    }

    const existing = await this.repository.findByKey(execution.jobId, execution.executionKey);

    return this.classifyExistingExecution(existing);
  }

  classifyExistingExecution(execution) {
    if (!execution) {
      throw new AppError(ERROR_CODE.DATABASE_ERROR, "Existing execution could not be verified");
    }

    if (
      execution.status === EXECUTION_STATUS.SUCCESS ||
      execution.status === EXECUTION_STATUS.FAILED
    ) {
      return {
        outcome: EXECUTION_CLAIM_RESULT.ALREADY_COMPLETED,
        execution,
      };
    }

    if (
      execution.status === EXECUTION_STATUS.RUNNING ||
      execution.status === EXECUTION_STATUS.RETRYING
    ) {
      const updatedAt = Date.parse(execution.updatedAt);
      const age = this.clock() - updatedAt;

      if (
        !Number.isFinite(age) ||
        age < 0 ||
        age >= EXECUTION_LIMITS.STALE_EXECUTION_THRESHOLD_MS
      ) {
        return {
          outcome: EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED,
          execution,
        };
      }

      return {
        outcome: EXECUTION_CLAIM_RESULT.ALREADY_RUNNING,
        execution,
      };
    }

    return {
      outcome: EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED,
      execution,
    };
  }

  async markRunning(execution, attemptCount) {
    this.validateAttemptCount(attemptCount);

    if (attemptCount !== execution.attemptCount + 1) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution attempt sequence");
    }

    return this.repository.updateProgress(execution, {
      status: EXECUTION_STATUS.RUNNING,
      attemptCount,
    });
  }

  async markRetrying(execution) {
    if (execution.status !== EXECUTION_STATUS.RUNNING || execution.attemptCount < 1) {
      throw new AppError(ERROR_CODE.INVALID_JOB_STATE, "Execution cannot enter retry state");
    }

    return this.repository.updateProgress(execution, {
      status: EXECUTION_STATUS.RETRYING,
      attemptCount: execution.attemptCount,
    });
  }

  async complete(execution, result) {
    if (result.status !== EXECUTION_STATUS.SUCCESS && result.status !== EXECUTION_STATUS.FAILED) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution result status");
    }

    const attemptCount = execution.attemptCount;

    if (
      !Number.isSafeInteger(attemptCount) ||
      attemptCount < 0 ||
      attemptCount > 3 ||
      (result.status === EXECUTION_STATUS.SUCCESS && attemptCount === 0)
    ) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution attempt count");
    }

    const now = this.clock();
    const startedAt = Date.parse(execution.startedAt);

    if (!Number.isFinite(startedAt) || now < startedAt) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution timing");
    }

    const changes = {
      status: result.status,
      attemptCount,
      retryCount: Math.max(0, attemptCount - 1),
      finishedAt: new Date(now).toISOString(),
      durationMs: now - startedAt,
    };

    if (result.httpStatusCode !== undefined) {
      changes.httpStatusCode = result.httpStatusCode;
    }

    if (result.status === EXECUTION_STATUS.FAILED) {
      changes.errorCode = result.errorCode;

      changes.errorMessage = String(result.errorMessage ?? "Execution failed").slice(
        0,
        EXECUTION_LIMITS.ERROR_MESSAGE_MAX_LENGTH,
      );
    }

    return this.repository.finalize(execution, changes);
  }

  validateAttemptCount(attemptCount) {
    if (!Number.isSafeInteger(attemptCount) || attemptCount < 1 || attemptCount > 3) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution attempt count");
    }
  }
}
