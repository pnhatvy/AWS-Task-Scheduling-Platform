import { describe, expect, it, vi } from "vitest";

import {
  createHandler,
  createRuntimeHandler,
  RECOVERY_EVENT_SOURCE,
} from "../../functions/activation-recovery/index.mjs";
import { loadActivationRecoveryConfig } from "../../shared/config/activation-recovery.mjs";
import { encodeCursor } from "../../shared/utils/pagination.mjs";

const nowMs = Date.parse("2026-12-25T10:10:00.000Z");

const event = {
  source: RECOVERY_EVENT_SOURCE,
  version: 1,
};

function setup({ enabled = true, remainingMs = 60_000 } = {}) {
  const summary = {
    outcome: "COMPLETED",
    queryComplete: true,
    failedCount: 0,
    recoveredCount: 1,
  };

  const batch = {
    run: vi.fn().mockResolvedValue(summary),
  };

  const logger = {
    info: vi.fn(),
    error: vi.fn(),
  };

  const context = {
    awsRequestId: "test-request",
    getRemainingTimeInMillis: vi.fn(() => remainingMs),
  };

  return {
    batch,
    logger,
    context,
    summary,
    handler: createHandler({
      batch,
      enabled,
      clock: () => nowMs,
      logger,
    }),
  };
}

describe("Activation recovery runtime configuration", () => {
  it("defaults to disabled with the agreed timing limits", () => {
    expect(loadActivationRecoveryConfig({})).toMatchObject({
      enabled: false,
      staleAfterMs: 300_000,
      leaseMs: 120_000,
      minimumRemainingMs: 10_000,
      runBudgetMs: 50_000,
      maxJobs: 10,
      maxEvaluatedItems: 100,
      pageSize: 10,
      maxPages: 20,
    });
  });

  it("accepts explicit environment overrides", () => {
    expect(
      loadActivationRecoveryConfig({
        ENABLE_ACTIVATION_RECOVERY: "true",
        ACTIVATION_RECOVERY_MAX_JOBS: "2",
        ACTIVATION_RECOVERY_PAGE_SIZE: "5",
        ACTIVATION_RECOVERY_RUN_BUDGET_MS: "40000",
      }),
    ).toMatchObject({
      enabled: true,
      maxJobs: 2,
      pageSize: 5,
      runBudgetMs: 40_000,
    });
  });

  it.each(["TRUE", "1", "", "yes"])("rejects an invalid enable flag: %s", (value) => {
    expect(() => loadActivationRecoveryConfig({ ENABLE_ACTIVATION_RECOVERY: value })).toThrow(
      "Invalid environment variable: ENABLE_ACTIVATION_RECOVERY",
    );
  });

  it.each([
    { ACTIVATION_RECOVERY_MAX_JOBS: "0" },
    { ACTIVATION_RECOVERY_PAGE_SIZE: "101" },
    { ACTIVATION_RECOVERY_MAX_PAGES: "abc" },
    { ACTIVATION_RECOVERY_LEASE_MS: "60000" },
    { ACTIVATION_RECOVERY_RUN_BUDGET_MS: "60000" },
  ])("rejects invalid environment limits: %j", (env) => {
    expect(() => loadActivationRecoveryConfig(env)).toThrow("Invalid environment variable");
  });

  it.each([
    { ACTIVATION_RECOVERY_STALE_AFTER_MS: "60000" },
    { ACTIVATION_RECOVERY_RUN_BUDGET_MS: "55000" },
    { ACTIVATION_RECOVERY_RUN_BUDGET_MS: "5000" },
  ])("rejects inconsistent timing settings: %j", (env) => {
    expect(() => loadActivationRecoveryConfig(env)).toThrow(
      "Invalid activation recovery timing configuration",
    );
  });

  it("keeps the runtime handler disabled when the flag is absent", async () => {
    const logger = { info: vi.fn(), error: vi.fn() };
    const handler = createRuntimeHandler({}, { logger });

    expect(await handler(undefined, undefined)).toEqual({ outcome: "DISABLED" });
  });

  it("keeps the runtime handler disabled when the flag is false", async () => {
    const logger = { info: vi.fn(), error: vi.fn() };
    const handler = createRuntimeHandler({ ENABLE_ACTIVATION_RECOVERY: "false" }, { logger });

    expect(await handler(undefined, undefined)).toEqual({ outcome: "DISABLED" });
  });
});

describe("Activation recovery handler", () => {
  it("does not invoke the batch when disabled", async () => {
    const { handler, batch } = setup({ enabled: false });

    expect(await handler(undefined, undefined)).toEqual({ outcome: "DISABLED" });
    expect(batch.run).not.toHaveBeenCalled();
  });

  it("caps the deadline at the configured processing budget", async () => {
    const { handler, batch, context, summary } = setup();

    expect(await handler(event, context)).toEqual(summary);
    expect(batch.run).toHaveBeenCalledWith({
      deadlineMs: nowMs + 50_000,
    });
  });

  it("uses the shorter remaining Lambda time", async () => {
    const { handler, batch, context } = setup({ remainingMs: 20_000 });

    await handler(event, context);

    expect(batch.run).toHaveBeenCalledWith({
      deadlineMs: nowMs + 20_000,
    });
  });

  it("passes a continuation cursor to the batch", async () => {
    const { handler, batch, context } = setup();
    const cursor = encodeCursor({
      jobId: "550e8400-e29b-41d4-a716-446655440000",
      status: "ACTIVATING",
      updatedAt: "2026-12-25T10:00:00.000Z",
    });

    await handler({ ...event, cursor }, context);

    expect(batch.run).toHaveBeenCalledWith({
      deadlineMs: nowMs + 50_000,
      cursor,
    });
  });

  it.each([
    undefined,
    null,
    {},
    { ...event, source: "another-source" },
    { ...event, version: 2 },
    { ...event, jobId: "unexpected-field" },
    { ...event, cursor: "!!!" },
  ])("rejects an invalid event before invoking the batch: %j", async (input) => {
    const { handler, batch, context } = setup();

    await expect(handler(input, context)).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(batch.run).not.toHaveBeenCalled();
  });

  it("requires Lambda context before invoking the batch", async () => {
    const { handler, batch } = setup();

    await expect(handler(event, {})).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });

    expect(batch.run).not.toHaveBeenCalled();
  });

  it.each([0, -1, 60_001, NaN])(
    "rejects an unsupported remaining invocation time: %s",
    async (remainingMs) => {
      const { handler, batch, context } = setup({ remainingMs });

      await expect(handler(event, context)).rejects.toMatchObject({
        code: "SERVICE_UNAVAILABLE",
      });

      expect(batch.run).not.toHaveBeenCalled();
    },
  );

  it("returns a partial summary without changing it to completed", async () => {
    const { handler, batch, context } = setup();
    const partial = {
      outcome: "PARTIAL",
      stopReason: "JOB_LIMIT",
      queryComplete: false,
      failedCount: 0,
    };

    batch.run.mockResolvedValue(partial);

    expect(await handler(event, context)).toEqual(partial);
  });

  it("logs the batch summary and fails the invocation when jobs failed", async () => {
    const { handler, batch, logger, context } = setup();

    batch.run.mockResolvedValue({
      outcome: "COMPLETED_WITH_ERRORS",
      queryComplete: true,
      failedCount: 1,
    });

    await expect(handler(event, context)).rejects.toMatchObject({
      code: "SERVICE_UNAVAILABLE",
    });

    expect(logger.info).toHaveBeenCalledWith(
      "Activation recovery batch result",
      expect.objectContaining({ failedCount: 1, requestId: "test-request" }),
    );
  });

  it("preserves a batch error and logs its code without its message", async () => {
    const { handler, batch, logger, context } = setup();
    const error = Object.assign(new Error("Private diagnostic details"), {
      code: "DATABASE_ERROR",
    });

    batch.run.mockRejectedValue(error);

    await expect(handler(event, context)).rejects.toBe(error);

    expect(logger.error).toHaveBeenCalledWith("Activation recovery invocation failed", {
      requestId: "test-request",
      errorCode: "DATABASE_ERROR",
    });
  });
});
