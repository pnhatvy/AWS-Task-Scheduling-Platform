import { describe, expect, it, vi } from "vitest";

import { ActivationRecoveryBatchService } from "../../shared/services/activation-recovery-batch.service.mjs";
import { encodeCursor } from "../../shared/utils/pagination.mjs";

const ids = [
  "550e8400-e29b-41d4-a716-446655440000",
  "550e8400-e29b-41d4-a716-446655440001",
  "550e8400-e29b-41d4-a716-446655440002",
];

const nowMs = Date.parse("2026-12-25T10:10:00.000Z");

const cursor = encodeCursor({
  jobId: ids[0],
  status: "ACTIVATING",
  updatedAt: "2026-12-25T10:00:00.000Z",
});

function setup({
  pages = [
    {
      items: [{ jobId: ids[0] }],
      scannedCount: 1,
      nextCursor: null,
    },
  ],
  ...options
} = {}) {
  let currentTime = nowMs;

  const repository = {
    queryStaleActivations: vi.fn().mockRejectedValue(new Error("Unexpected extra query")),
  };

  for (const page of pages) {
    repository.queryStaleActivations.mockResolvedValueOnce(page);
  }

  const recoveryService = {
    staleAfterMs: 300_000,
    minimumRemainingMs: 10_000,
    recoverJob: vi.fn(async (jobId) => ({
      jobId,
      outcome: "RECOVERED",
    })),
  };

  const logger = {
    info: vi.fn(),
    error: vi.fn(),
  };

  const batch = new ActivationRecoveryBatchService({
    repository,
    recoveryService,
    clock: () => currentTime,
    logger,
    ...options,
  });

  return {
    batch,
    repository,
    recoveryService,
    logger,
    request: { deadlineMs: nowMs + 60_000 },
    advanceTime(milliseconds) {
      currentTime += milliseconds;
    },
  };
}

describe("ActivationRecoveryBatchService", () => {
  it("recovers jobs and reports an exhausted query", async () => {
    const { batch, repository, recoveryService, request } = setup({
      pages: [
        {
          items: [{ jobId: ids[0] }, { jobId: ids[1] }],
          scannedCount: 2,
          nextCursor: null,
        },
      ],
    });

    expect(await batch.run(request)).toMatchObject({
      outcome: "COMPLETED",
      stopReason: "QUERY_EXHAUSTED",
      queryComplete: true,
      pageCount: 1,
      evaluatedCount: 2,
      processedCount: 2,
      attemptedCount: 2,
      recoveredCount: 2,
      failedCount: 0,
      nextCursor: null,
    });

    expect(repository.queryStaleActivations).toHaveBeenCalledWith({
      staleBefore: "2026-12-25T10:05:00.000Z",
      limit: 10,
      cursor: null,
    });
    expect(recoveryService.recoverJob).toHaveBeenCalledWith(ids[0], request);
    expect(recoveryService.recoverJob).toHaveBeenCalledWith(ids[1], request);
  });

  it("continues after an empty page with a continuation cursor", async () => {
    const { batch, repository, request } = setup({
      pages: [
        { items: [], scannedCount: 0, nextCursor: cursor },
        { items: [{ jobId: ids[1] }], scannedCount: 1, nextCursor: null },
      ],
    });

    const result = await batch.run(request);

    expect(result.queryComplete).toBe(true);
    expect(result.recoveredCount).toBe(1);
    expect(repository.queryStaleActivations.mock.calls[1][0].cursor).toBe(cursor);
  });

  it("does not consume the mutation limit for a skipped stale index entry", async () => {
    const { batch, recoveryService, request } = setup({
      maxJobs: 1,
      pages: [
        { items: [{ jobId: ids[0] }], scannedCount: 1, nextCursor: cursor },
        { items: [{ jobId: ids[1] }], scannedCount: 1, nextCursor: null },
      ],
    });

    recoveryService.recoverJob.mockResolvedValueOnce({
      jobId: ids[0],
      outcome: "SKIPPED",
      reason: "NOT_ACTIVATING",
    });

    expect(await batch.run(request)).toMatchObject({
      queryComplete: true,
      processedCount: 2,
      attemptedCount: 1,
      skippedCount: 1,
      recoveredCount: 1,
    });
  });

  it("stops at the job limit without claiming the query is complete", async () => {
    const { batch, repository, request } = setup({
      maxJobs: 1,
      pages: [{ items: [{ jobId: ids[0] }], scannedCount: 1, nextCursor: cursor }],
    });

    expect(await batch.run(request)).toMatchObject({
      outcome: "PARTIAL",
      stopReason: "JOB_LIMIT",
      queryComplete: false,
      attemptedCount: 1,
      nextCursor: cursor,
    });

    expect(repository.queryStaleActivations).toHaveBeenCalledTimes(1);
  });

  it("stops at the evaluated item limit", async () => {
    const { batch, recoveryService, request } = setup({
      maxEvaluatedItems: 1,
      pages: [{ items: [{ jobId: ids[0] }], scannedCount: 1, nextCursor: cursor }],
    });

    recoveryService.recoverJob.mockResolvedValue({
      jobId: ids[0],
      outcome: "SKIPPED",
    });

    expect(await batch.run(request)).toMatchObject({
      outcome: "PARTIAL",
      stopReason: "EVALUATION_LIMIT",
      queryComplete: false,
      evaluatedCount: 1,
      nextCursor: cursor,
    });
  });

  it("bounds the number of pages even when pages contain no items", async () => {
    const { batch, repository, request } = setup({
      maxPages: 1,
      pages: [{ items: [], scannedCount: 0, nextCursor: cursor }],
    });

    expect(await batch.run(request)).toMatchObject({
      outcome: "PARTIAL",
      stopReason: "PAGE_LIMIT",
      pageCount: 1,
      queryComplete: false,
    });

    expect(repository.queryStaleActivations).toHaveBeenCalledTimes(1);
  });

  it("records conflicts and failures while continuing with other jobs", async () => {
    const { batch, recoveryService, logger, request } = setup({
      pages: [
        {
          items: ids.map((jobId) => ({ jobId })),
          scannedCount: 3,
          nextCursor: null,
        },
      ],
    });

    recoveryService.recoverJob
      .mockRejectedValueOnce(
        Object.assign(new Error("State changed"), { code: "VERSION_CONFLICT" }),
      )
      .mockRejectedValueOnce(
        Object.assign(new Error("Private diagnostic details"), { code: "DATABASE_ERROR" }),
      );

    expect(await batch.run(request)).toMatchObject({
      outcome: "COMPLETED_WITH_ERRORS",
      queryComplete: true,
      processedCount: 3,
      attemptedCount: 3,
      conflictCount: 1,
      failedCount: 1,
      recoveredCount: 1,
    });

    expect(logger.error).toHaveBeenCalledWith("Activation recovery failed", {
      jobId: ids[1],
      errorCode: "DATABASE_ERROR",
    });
  });

  it("returns the page start cursor when time runs out inside a page", async () => {
    const { batch, recoveryService, advanceTime, request } = setup({
      pages: [
        {
          items: [{ jobId: ids[0] }, { jobId: ids[1] }],
          scannedCount: 2,
          nextCursor: null,
        },
      ],
    });

    recoveryService.recoverJob.mockImplementationOnce(async (jobId) => {
      advanceTime(55_000);
      return { jobId, outcome: "RECOVERED" };
    });

    expect(await batch.run(request)).toMatchObject({
      outcome: "PARTIAL",
      stopReason: "TIME_BUDGET",
      queryComplete: false,
      processedCount: 1,
      recoveredCount: 1,
      nextCursor: null,
    });

    expect(recoveryService.recoverJob).toHaveBeenCalledTimes(1);
  });

  it("does not query when the initial time budget is insufficient", async () => {
    const { batch, repository } = setup();

    expect(await batch.run({ deadlineMs: nowMs + 5_000 })).toMatchObject({
      outcome: "PARTIAL",
      stopReason: "TIME_BUDGET",
      queryComplete: false,
    });

    expect(repository.queryStaleActivations).not.toHaveBeenCalled();
  });

  it("rejects a pagination cycle", async () => {
    const { batch, recoveryService, request } = setup({
      pages: [{ items: [], scannedCount: 0, nextCursor: cursor }],
    });

    await expect(batch.run({ ...request, cursor })).rejects.toMatchObject({
      code: "DATABASE_ERROR",
    });

    expect(recoveryService.recoverJob).not.toHaveBeenCalled();
  });

  it("propagates a query failure", async () => {
    const { batch, repository, recoveryService, request } = setup({ pages: [] });
    const error = Object.assign(new Error("Query unavailable"), {
      code: "DATABASE_ERROR",
    });

    repository.queryStaleActivations.mockRejectedValue(error);

    await expect(batch.run(request)).rejects.toBe(error);
    expect(recoveryService.recoverJob).not.toHaveBeenCalled();
  });

  it("counts an unknown service outcome as a failure", async () => {
    const { batch, recoveryService, request } = setup();

    recoveryService.recoverJob.mockResolvedValue({ outcome: "UNKNOWN" });

    expect(await batch.run(request)).toMatchObject({
      outcome: "COMPLETED_WITH_ERRORS",
      failedCount: 1,
      attemptedCount: 1,
      recoveredCount: 0,
    });
  });

  it("rejects a missing deadline before querying", async () => {
    const { batch, repository } = setup();

    await expect(batch.run()).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(repository.queryStaleActivations).not.toHaveBeenCalled();
  });

  it.each([{ maxJobs: 0 }, { maxEvaluatedItems: 0 }, { pageSize: 101 }, { maxPages: 0 }])(
    "rejects invalid batch limits: %j",
    (options) => {
      expect(() => setup(options)).toThrow("Invalid activation recovery batch configuration");
    },
  );
});
