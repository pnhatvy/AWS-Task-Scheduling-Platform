import { setTimeout as sleep } from "node:timers/promises";

import { ERROR_CODE } from "../constants/error-codes.mjs";
import { HTTP_METHOD } from "../constants/job-status.mjs";

import { JOB_LIMITS, RETRY_LIMITS } from "../constants/limits.mjs";

import { AppError } from "./app-error.mjs";

export const RETRY_DECISION = Object.freeze({
  RETRY: "RETRY",
  SUCCESS: "SUCCESS",
  NON_RETRYABLE: "NON_RETRYABLE",
  RETRY_EXHAUSTED: "RETRY_EXHAUSTED",
  POST_RETRY_DISABLED: "POST_RETRY_DISABLED",
  INSUFFICIENT_TIME: "INSUFFICIENT_TIME",
});

export function calculateBackoffMs(baseDelayMs, retryNumber) {
  if (
    !Number.isInteger(baseDelayMs) ||
    baseDelayMs < JOB_LIMITS.BASE_DELAY_MIN_MS ||
    baseDelayMs > JOB_LIMITS.BASE_DELAY_MAX_MS ||
    !Number.isInteger(retryNumber) ||
    retryNumber < 1 ||
    retryNumber > JOB_LIMITS.MAX_RETRIES_MAX
  ) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid retry configuration");
  }

  return baseDelayMs * 2 ** (retryNumber - 1);
}

export function hasTimeForAttempt({ remainingTimeMs, timeoutMs, delayMs = 0 }) {
  if (
    !Number.isFinite(remainingTimeMs) ||
    !Number.isInteger(timeoutMs) ||
    timeoutMs < JOB_LIMITS.TIMEOUT_MIN_MS ||
    timeoutMs > JOB_LIMITS.TIMEOUT_MAX_MS ||
    !Number.isFinite(delayMs) ||
    delayMs < 0
  ) {
    return false;
  }

  const requiredTimeMs = delayMs + timeoutMs + RETRY_LIMITS.FINALIZATION_RESERVE_MS;

  return remainingTimeMs >= requiredTimeMs;
}

export function decideRetry({ job, classification, attemptCount, remainingTimeMs }) {
  if (
    !Number.isInteger(attemptCount) ||
    attemptCount < 1 ||
    attemptCount > JOB_LIMITS.MAX_RETRIES_MAX + 1
  ) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid attempt count");
  }

  const stop = (reason) => ({
    shouldRetry: false,
    reason,
    delayMs: 0,
  });

  if (classification.success) {
    return stop(RETRY_DECISION.SUCCESS);
  }

  if (!classification.retryable) {
    return stop(RETRY_DECISION.NON_RETRYABLE);
  }

  // POST retries remain disabled until the endpoint
  // provides a verified idempotency contract.
  if (job.httpMethod !== HTTP_METHOD.GET) {
    return stop(RETRY_DECISION.POST_RETRY_DISABLED);
  }

  if (attemptCount >= job.retryPolicy.maxRetries + 1) {
    return stop(RETRY_DECISION.RETRY_EXHAUSTED);
  }

  const delayMs = calculateBackoffMs(job.retryPolicy.baseDelayMs, attemptCount);

  if (
    !hasTimeForAttempt({
      remainingTimeMs,
      timeoutMs: job.timeoutMs,
      delayMs,
    })
  ) {
    return stop(RETRY_DECISION.INSUFFICIENT_TIME);
  }

  return {
    shouldRetry: true,
    reason: RETRY_DECISION.RETRY,
    delayMs,
  };
}

export async function waitForRetry(delayMs) {
  if (
    !Number.isInteger(delayMs) ||
    delayMs < 0 ||
    delayMs > JOB_LIMITS.BASE_DELAY_MAX_MS * 2 ** (JOB_LIMITS.MAX_RETRIES_MAX - 1)
  ) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid retry delay");
  }

  await sleep(delayMs);
}
