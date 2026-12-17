import { loadConfig } from "../config/env.mjs";

import { ERROR_CODE, EXECUTION_ERROR_CODE } from "../constants/error-codes.mjs";

import { EXECUTION_STATUS, EXECUTION_CLAIM_RESULT } from "../constants/job-status.mjs";

import { JobLoaderService } from "./job-loader.service.mjs";
import { ExecutionLifecycleService } from "./execution-lifecycle.service.mjs";
import { HttpService } from "./http.service.mjs";
import { DlqService } from "./dlq.service.mjs";

import { validateExecutionEvent } from "../validators/execution.validator.mjs";
import { classifyHttpResult } from "../utils/http-error-classifier.mjs";

import { RETRY_DECISION, decideRetry, hasTimeForAttempt, waitForRetry } from "../utils/retry.mjs";

import { AppError } from "../utils/app-error.mjs";

export class ExecutionService {
  constructor({
    config = loadConfig(),
    jobLoader = new JobLoaderService({ config }),
    lifecycle = new ExecutionLifecycleService({ config }),
    httpService = new HttpService({ config }),
    dlqService = new DlqService({ config }),
    wait = waitForRetry,
    logger = console,
  } = {}) {
    this.jobLoader = jobLoader;
    this.lifecycle = lifecycle;
    this.httpService = httpService;
    this.dlqService = dlqService;
    this.wait = wait;
    this.logger = logger;
  }

  async execute(event, context) {
    const validatedEvent = validateExecutionEvent(event);

    if (typeof context?.getRemainingTimeInMillis !== "function") {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Lambda execution context is required");
    }

    const remainingTime = () => context.getRemainingTimeInMillis();

    let job;

    try {
      job = await this.jobLoader.loadJob(validatedEvent.jobId);
    } catch (error) {
      if (error.code === ERROR_CODE.JOB_NOT_FOUND || error.code === ERROR_CODE.INVALID_JOB_STATE) {
        this.logger.info("Execution skipped", {
          jobId: validatedEvent.jobId,
          reason: error.code,
        });

        return {
          outcome: "SKIPPED",
          jobId: validatedEvent.jobId,
          reason: error.code,
        };
      }

      throw error;
    }

    const claim = await this.lifecycle.begin(validatedEvent, job);

    if (claim.outcome !== EXECUTION_CLAIM_RESULT.CLAIMED) {
      const details = {
        jobId: validatedEvent.jobId,
        executionId: claim.execution?.executionId,
        outcome: claim.outcome,
      };

      if (claim.outcome === EXECUTION_CLAIM_RESULT.RECONCILIATION_REQUIRED) {
        this.logger.warn("Execution requires reconciliation", details);
      } else {
        this.logger.info("Duplicate execution skipped", details);
      }

      return details;
    }

    let execution = claim.execution;
    let lastHttpStatusCode = null;

    this.logger.info("Execution claimed", {
      jobId: execution.jobId,
      executionId: execution.executionId,
    });

    while (true) {
      if (
        !hasTimeForAttempt({
          remainingTimeMs: remainingTime(),
          timeoutMs: job.timeoutMs,
        })
      ) {
        return this.finish(execution, {
          status: EXECUTION_STATUS.FAILED,
          httpStatusCode: lastHttpStatusCode,
          errorCode: EXECUTION_ERROR_CODE.EXECUTION_TIME_BUDGET_EXCEEDED,
          errorMessage: "Insufficient Lambda execution time",
        });
      }

      execution = await this.lifecycle.markRunning(execution, execution.attemptCount + 1);

      if (
        !hasTimeForAttempt({
          remainingTimeMs: remainingTime(),
          timeoutMs: job.timeoutMs,
        })
      ) {
        return this.finish(execution, {
          status: EXECUTION_STATUS.FAILED,
          httpStatusCode: lastHttpStatusCode,
          errorCode: EXECUTION_ERROR_CODE.EXECUTION_TIME_BUDGET_EXCEEDED,
          errorMessage: "Insufficient time after recording attempt",
        });
      }

      const httpResult = await this.httpService.execute(job, execution.executionId);

      lastHttpStatusCode = httpResult.httpStatusCode;

      const classification = classifyHttpResult(httpResult);

      this.logger.info("HTTP attempt completed", {
        jobId: execution.jobId,
        executionId: execution.executionId,
        attemptCount: execution.attemptCount,
        httpStatusCode: lastHttpStatusCode,
        resultType: httpResult.type,
        durationMs: httpResult.durationMs,
      });

      if (classification.success) {
        return this.finish(execution, {
          status: EXECUTION_STATUS.SUCCESS,
          httpStatusCode: lastHttpStatusCode,
        });
      }

      const decision = decideRetry({
        job,
        classification,
        attemptCount: execution.attemptCount,
        remainingTimeMs: remainingTime(),
      });

      if (!decision.shouldRetry) {
        let errorCode = classification.errorCode;
        let errorMessage = classification.errorMessage;

        if (decision.reason === RETRY_DECISION.RETRY_EXHAUSTED) {
          errorCode = EXECUTION_ERROR_CODE.RETRY_EXHAUSTED;

          errorMessage = `Retry limit reached: ${errorMessage}`;
        }

        if (decision.reason === RETRY_DECISION.INSUFFICIENT_TIME) {
          errorCode = EXECUTION_ERROR_CODE.EXECUTION_TIME_BUDGET_EXCEEDED;

          errorMessage = "Insufficient time for another attempt";
        }

        return this.finish(execution, {
          status: EXECUTION_STATUS.FAILED,
          httpStatusCode: lastHttpStatusCode,
          errorCode,
          errorMessage,
        });
      }

      execution = await this.lifecycle.markRetrying(execution);

      if (
        !hasTimeForAttempt({
          remainingTimeMs: remainingTime(),
          timeoutMs: job.timeoutMs,
          delayMs: decision.delayMs,
        })
      ) {
        return this.finish(execution, {
          status: EXECUTION_STATUS.FAILED,
          httpStatusCode: lastHttpStatusCode,
          errorCode: EXECUTION_ERROR_CODE.EXECUTION_TIME_BUDGET_EXCEEDED,
          errorMessage: "Insufficient time for retry backoff",
        });
      }

      this.logger.info("Execution retry scheduled", {
        jobId: execution.jobId,
        executionId: execution.executionId,
        attemptCount: execution.attemptCount,
        delayMs: decision.delayMs,
      });

      await this.wait(decision.delayMs);
    }
  }

  async finish(execution, result) {
    const completed = await this.lifecycle.complete(execution, result);

    let dlqDelivery = "NOT_REQUIRED";

    if (completed.status === EXECUTION_STATUS.FAILED) {
      try {
        await this.dlqService.sendFailedExecution(completed);

        dlqDelivery = "DELIVERED";
      } catch {
        dlqDelivery = "UNCONFIRMED";

        this.logger.error("Execution DLQ delivery unconfirmed", {
          jobId: completed.jobId,
          executionId: completed.executionId,
          errorCode: EXECUTION_ERROR_CODE.DLQ_DELIVERY_FAILED,
        });
      }
    }

    const summary = {
      outcome: "COMPLETED",
      jobId: completed.jobId,
      executionId: completed.executionId,
      executionKey: completed.executionKey,
      status: completed.status,
      attemptCount: completed.attemptCount,
      retryCount: completed.retryCount,
      httpStatusCode: completed.httpStatusCode ?? null,
      errorCode: completed.errorCode ?? null,
      dlqDelivery,
    };

    this.logger.info("Execution completed", summary);

    return summary;
  }
}
