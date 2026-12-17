import { describe, expect, it } from "vitest";

import {
  calculateBackoffMs,
  hasTimeForAttempt,
  decideRetry,
  waitForRetry,
  RETRY_DECISION,
} from "../../shared/utils/retry.mjs";

import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

const job = {
  httpMethod: "GET",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 2,
    baseDelayMs: 1000,
  },
};

const retryableFailure = {
  success: false,
  retryable: true,
};

const defaultInput = {
  job,
  classification: retryableFailure,
  attemptCount: 1,
  remainingTimeMs: 60000,
};

describe("Retry Utility", () => {
  describe("calculateBackoffMs", () => {
    it.each([
      [500, 1, 500],
      [500, 2, 1000],
      [1000, 1, 1000],
      [1000, 2, 2000],
      [2000, 1, 2000],
      [2000, 2, 4000],
    ])("calculates backoff %s, retry %s", (base, retryNumber, expected) => {
      expect(calculateBackoffMs(base, retryNumber)).toBe(expected);
    });

    it.each([
      [499, 1],
      [2001, 1],
      [1000.5, 1],
      [1000, 0],
      [1000, 3],
      [1000, 1.5],
    ])("rejects invalid backoff configuration %s, %s", (base, retryNumber) => {
      expect(() => calculateBackoffMs(base, retryNumber)).toThrow(
        expect.objectContaining({
          code: ERROR_CODE.VALIDATION_ERROR,
        }),
      );
    });
  });

  describe("hasTimeForAttempt", () => {
    it("accepts sufficient execution time", () => {
      expect(
        hasTimeForAttempt({
          remainingTimeMs: 60000,
          timeoutMs: 5000,
        }),
      ).toBe(true);
    });

    it("accepts the exact time boundary", () => {
      expect(
        hasTimeForAttempt({
          remainingTimeMs: 16000,
          timeoutMs: 5000,
          delayMs: 1000,
        }),
      ).toBe(true);
    });

    it("rejects insufficient execution time", () => {
      expect(
        hasTimeForAttempt({
          remainingTimeMs: 15999,
          timeoutMs: 5000,
          delayMs: 1000,
        }),
      ).toBe(false);
    });

    it.each([NaN, Infinity, -1, undefined])(
      "rejects invalid remaining time %s",
      (remainingTimeMs) => {
        expect(
          hasTimeForAttempt({
            remainingTimeMs,
            timeoutMs: 5000,
          }),
        ).toBe(false);
      },
    );

    it("rejects a negative delay", () => {
      expect(
        hasTimeForAttempt({
          remainingTimeMs: 60000,
          timeoutMs: 5000,
          delayMs: -1,
        }),
      ).toBe(false);
    });

    it("rejects an invalid HTTP timeout", () => {
      expect(
        hasTimeForAttempt({
          remainingTimeMs: 60000,
          timeoutMs: 999,
        }),
      ).toBe(false);
    });
  });

  describe("decideRetry", () => {
    it("allows the first retry", () => {
      expect(decideRetry(defaultInput)).toEqual({
        shouldRetry: true,
        reason: RETRY_DECISION.RETRY,
        delayMs: 1000,
      });
    });

    it("allows the second retry", () => {
      expect(
        decideRetry({
          ...defaultInput,
          attemptCount: 2,
        }),
      ).toEqual({
        shouldRetry: true,
        reason: RETRY_DECISION.RETRY,
        delayMs: 2000,
      });
    });

    it("stops after successful execution", () => {
      expect(
        decideRetry({
          ...defaultInput,
          classification: {
            success: true,
            retryable: false,
          },
        }),
      ).toMatchObject({
        shouldRetry: false,
        reason: RETRY_DECISION.SUCCESS,
      });
    });

    it("stops after a non-retryable error", () => {
      expect(
        decideRetry({
          ...defaultInput,
          classification: {
            success: false,
            retryable: false,
          },
        }),
      ).toMatchObject({
        shouldRetry: false,
        reason: RETRY_DECISION.NON_RETRYABLE,
      });
    });

    it("disables POST retries", () => {
      expect(
        decideRetry({
          ...defaultInput,
          job: {
            ...job,
            httpMethod: "POST",
          },
        }),
      ).toMatchObject({
        shouldRetry: false,
        reason: RETRY_DECISION.POST_RETRY_DISABLED,
      });
    });

    it("stops when retries are exhausted", () => {
      expect(
        decideRetry({
          ...defaultInput,
          attemptCount: 3,
        }),
      ).toMatchObject({
        shouldRetry: false,
        reason: RETRY_DECISION.RETRY_EXHAUSTED,
      });
    });

    it("respects a zero-retry policy", () => {
      expect(
        decideRetry({
          ...defaultInput,
          job: {
            ...job,
            retryPolicy: {
              ...job.retryPolicy,
              maxRetries: 0,
            },
          },
        }),
      ).toMatchObject({
        shouldRetry: false,
        reason: RETRY_DECISION.RETRY_EXHAUSTED,
      });
    });

    it("respects a one-retry policy", () => {
      expect(
        decideRetry({
          ...defaultInput,
          attemptCount: 2,
          job: {
            ...job,
            retryPolicy: {
              ...job.retryPolicy,
              maxRetries: 1,
            },
          },
        }),
      ).toMatchObject({
        shouldRetry: false,
        reason: RETRY_DECISION.RETRY_EXHAUSTED,
      });
    });

    it("stops when Lambda has insufficient time", () => {
      expect(
        decideRetry({
          ...defaultInput,
          remainingTimeMs: 15000,
        }),
      ).toMatchObject({
        shouldRetry: false,
        reason: RETRY_DECISION.INSUFFICIENT_TIME,
      });
    });

    it.each([0, -1, 4, 1.5])("rejects invalid attempt count %s", (attemptCount) => {
      expect(() =>
        decideRetry({
          ...defaultInput,
          attemptCount,
        }),
      ).toThrow(
        expect.objectContaining({
          code: ERROR_CODE.VALIDATION_ERROR,
        }),
      );
    });
  });

  describe("waitForRetry", () => {
    it("supports a zero-millisecond delay", async () => {
      await expect(waitForRetry(0)).resolves.toBeUndefined();
    });

    it.each([-1, 4001, 1.5, NaN])("rejects invalid retry delay %s", async (delayMs) => {
      await expect(waitForRetry(delayMs)).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });
    });
  });
});
