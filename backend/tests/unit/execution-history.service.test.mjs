import { describe, expect, it, vi } from "vitest";

import { ExecutionHistoryService } from "../../shared/services/execution-history.service.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const executionKey = "2026-12-17T06:00:00.000Z#example";

const storedExecution = {
  jobId,
  executionKey,
  executionId: "example",
  status: "SUCCESS",
  attemptCount: 1,
  ownerToken: "internal-token",
  revision: 2,
  requestBody: { secret: "do-not-return" },
  responseBody: { secret: "do-not-return" },
};

function createService() {
  const repository = {
    listByJob: vi.fn().mockResolvedValue({
      items: [storedExecution],
      nextCursor: "next-cursor",
    }),
    findByKey: vi.fn().mockResolvedValue(storedExecution),
  };

  return {
    repository,
    service: new ExecutionHistoryService({ repository }),
  };
}

describe("ExecutionHistoryService", () => {
  it("lists public execution fields and passes pagination to repository", async () => {
    const { service, repository } = createService();

    const result = await service.listExecutions(jobId, { limit: "10" });

    expect(repository.listByJob).toHaveBeenCalledWith(jobId, {
      limit: 10,
      cursor: undefined,
    });

    expect(result.nextCursor).toBe("next-cursor");
    expect(result.items).toEqual([
      {
        jobId,
        executionKey,
        executionId: "example",
        status: "SUCCESS",
        attemptCount: 1,
      },
    ]);
  });

  it("returns public fields for an execution", async () => {
    const { service, repository } = createService();

    const result = await service.getExecution(jobId, executionKey);

    expect(repository.findByKey).toHaveBeenCalledWith(jobId, executionKey);
    expect(result).not.toHaveProperty("ownerToken");
    expect(result).not.toHaveProperty("revision");
    expect(result).not.toHaveProperty("requestBody");
    expect(result).not.toHaveProperty("responseBody");
    expect(result.status).toBe("SUCCESS");
  });

  it("returns EXECUTION_NOT_FOUND when there is no matching record", async () => {
    const { service, repository } = createService();
    repository.findByKey.mockResolvedValue(null);

    await expect(service.getExecution(jobId, executionKey)).rejects.toMatchObject({
      code: "EXECUTION_NOT_FOUND",
    });
  });

  it("rejects an invalid job ID before accessing the repository", async () => {
    const { service, repository } = createService();

    await expect(service.listExecutions("invalid-id")).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(repository.listByJob).not.toHaveBeenCalled();
  });

  it("rejects an invalid execution key", async () => {
    const { service, repository } = createService();

    await expect(service.getExecution(jobId, "")).rejects.toMatchObject({
      code: "VALIDATION_ERROR",
    });

    expect(repository.findByKey).not.toHaveBeenCalled();
  });

  it("propagates repository errors", async () => {
    const { service, repository } = createService();
    const error = new Error("Database error");
    repository.listByJob.mockRejectedValue(error);

    await expect(service.listExecutions(jobId)).rejects.toBe(error);
  });
});
