import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";
import { decodeActivationRecoveryCursor } from "../utils/pagination.mjs";

function isPositiveInteger(value, maximum) {
  return Number.isSafeInteger(value) && value > 0 && value <= maximum;
}

export class ActivationRecoveryBatchService {
  constructor({
    repository,
    recoveryService,
    maxJobs = 10,
    maxEvaluatedItems = 100,
    pageSize = 10,
    maxPages = 20,
    clock = Date.now,
    logger = console,
  } = {}) {
    if (
      typeof repository?.queryStaleActivations !== "function" ||
      typeof recoveryService?.recoverJob !== "function" ||
      !isPositiveInteger(recoveryService.staleAfterMs, Number.MAX_SAFE_INTEGER) ||
      !isPositiveInteger(recoveryService.minimumRemainingMs, Number.MAX_SAFE_INTEGER) ||
      !isPositiveInteger(maxJobs, 100) ||
      !isPositiveInteger(maxEvaluatedItems, 10_000) ||
      !isPositiveInteger(pageSize, 100) ||
      !isPositiveInteger(maxPages, 1_000)
    ) {
      throw new AppError(
        ERROR_CODE.VALIDATION_ERROR,
        "Invalid activation recovery batch configuration",
      );
    }

    this.repository = repository;
    this.recoveryService = recoveryService;
    this.maxJobs = maxJobs;
    this.maxEvaluatedItems = maxEvaluatedItems;
    this.pageSize = pageSize;
    this.maxPages = maxPages;
    this.clock = clock;
    this.logger = logger;
  }

  readNow() {
    const nowMs = this.clock();

    if (!Number.isSafeInteger(nowMs) || nowMs < 0) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid recovery clock");
    }

    return nowMs;
  }

  hasTime(deadlineMs) {
    return this.readNow() + this.recoveryService.minimumRemainingMs < deadlineMs;
  }

  async run({ deadlineMs, cursor = null } = {}) {
    if (!Number.isSafeInteger(deadlineMs)) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "A valid recovery deadline is required");
    }

    const startedAtMs = this.readNow();
    const staleBefore = new Date(startedAtMs - this.recoveryService.staleAfterMs).toISOString();

    decodeActivationRecoveryCursor(cursor, staleBefore);

    const summary = {
      outcome: "PARTIAL",
      stopReason: null,
      queryComplete: false,
      pageCount: 0,
      evaluatedCount: 0,
      processedCount: 0,
      attemptedCount: 0,
      recoveredCount: 0,
      skippedCount: 0,
      conflictCount: 0,
      failedCount: 0,
      nextCursor: cursor,
    };

    const visitedCursors = new Set();

    if (cursor !== null) {
      visitedCursors.add(cursor);
    }

    const stop = (reason) => {
      summary.stopReason = reason;
      return summary;
    };

    while (true) {
      if (!this.hasTime(deadlineMs)) {
        return stop("TIME_BUDGET");
      }

      if (summary.attemptedCount >= this.maxJobs) {
        return stop("JOB_LIMIT");
      }

      if (summary.evaluatedCount >= this.maxEvaluatedItems) {
        return stop("EVALUATION_LIMIT");
      }

      if (summary.pageCount >= this.maxPages) {
        return stop("PAGE_LIMIT");
      }

      const pageStartCursor = summary.nextCursor;
      const limit = Math.min(
        this.pageSize,
        this.maxEvaluatedItems - summary.evaluatedCount,
        this.maxJobs - summary.attemptedCount,
      );

      const page = await this.repository.queryStaleActivations({
        staleBefore,
        limit,
        cursor: pageStartCursor,
      });

      if (
        !Array.isArray(page?.items) ||
        !Number.isSafeInteger(page.scannedCount) ||
        page.scannedCount < page.items.length ||
        page.scannedCount > limit ||
        (page.nextCursor !== null && typeof page.nextCursor !== "string")
      ) {
        throw new AppError(ERROR_CODE.DATABASE_ERROR, "Invalid activation recovery query response");
      }

      if (page.nextCursor !== null) {
        decodeActivationRecoveryCursor(page.nextCursor, staleBefore);

        if (visitedCursors.has(page.nextCursor)) {
          throw new AppError(
            ERROR_CODE.DATABASE_ERROR,
            "Activation recovery pagination did not advance",
          );
        }

        visitedCursors.add(page.nextCursor);
      }

      summary.pageCount += 1;
      summary.evaluatedCount += page.scannedCount;

      for (const item of page.items) {
        if (!this.hasTime(deadlineMs)) {
          // Resume from the start of this page rather than skip unprocessed items.
          summary.nextCursor = pageStartCursor;
          return stop("TIME_BUDGET");
        }

        if (summary.attemptedCount >= this.maxJobs) {
          summary.nextCursor = pageStartCursor;
          return stop("JOB_LIMIT");
        }

        summary.processedCount += 1;

        try {
          const result = await this.recoveryService.recoverJob(item.jobId, {
            deadlineMs,
          });

          if (result?.outcome === "SKIPPED") {
            summary.skippedCount += 1;
          } else if (result?.outcome === "RECOVERED") {
            summary.attemptedCount += 1;
            summary.recoveredCount += 1;
          } else {
            throw new AppError(ERROR_CODE.INTERNAL_ERROR, "Unknown activation recovery result");
          }

          this.logger.info("Activation recovery result", {
            jobId: item.jobId,
            outcome: result.outcome,
          });
        } catch (error) {
          // Count failures conservatively: a mutation may already have happened.
          summary.attemptedCount += 1;

          const errorCode =
            typeof error?.code === "string" ? error.code : ERROR_CODE.INTERNAL_ERROR;

          if (errorCode === ERROR_CODE.VERSION_CONFLICT) {
            summary.conflictCount += 1;

            this.logger.info("Activation recovery conflict", {
              jobId: item.jobId,
              errorCode,
            });
          } else {
            summary.failedCount += 1;

            this.logger.error("Activation recovery failed", {
              jobId: item.jobId,
              errorCode,
            });
          }
        }
      }

      summary.nextCursor = page.nextCursor;

      if (summary.nextCursor === null) {
        summary.queryComplete = true;
        summary.stopReason = "QUERY_EXHAUSTED";
        summary.outcome = summary.failedCount > 0 ? "COMPLETED_WITH_ERRORS" : "COMPLETED";

        return summary;
      }
    }
  }
}
