import { describe, expect, it, vi } from "vitest";

import { createHandler } from "../../functions/execution-api/index.mjs";
import { AppError } from "../../shared/utils/app-error.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const executionKey = "2026-12-17T06:00:00.000Z#example";

function setup() {
  const service = {
    listExecutions: vi.fn().mockResolvedValue({
      items: [{ jobId, executionKey }],
      nextCursor: null,
    }),
    getExecution: vi.fn().mockResolvedValue({
      jobId,
      executionKey,
      status: "SUCCESS",
    }),
  };

  return { service, handler: createHandler(service) };
}

describe("Execution History API handler", () => {
  it("returns a paginated execution list", async () => {
    const { handler, service } = setup();

    const response = await handler({
      routeKey: "GET /api/v1/jobs/{jobId}/executions",
      pathParameters: { jobId },
      queryStringParameters: { limit: "10" },
    });

    expect(response.statusCode).toBe(200);
    expect(service.listExecutions).toHaveBeenCalledWith(jobId, { limit: "10" });
    expect(JSON.parse(response.body).data).toEqual({
      items: [{ jobId, executionKey }],
      nextCursor: null,
    });
  });

  it("returns execution details", async () => {
    const { handler, service } = setup();

    const response = await handler({
      routeKey: "GET /api/v1/jobs/{jobId}/executions/{executionKey}",
      pathParameters: { jobId, executionKey },
    });

    expect(response.statusCode).toBe(200);
    expect(service.getExecution).toHaveBeenCalledWith(jobId, executionKey);
    expect(JSON.parse(response.body).data.status).toBe("SUCCESS");
  });

  it("returns 400 when jobId is missing", async () => {
    const { handler, service } = setup();

    const response = await handler({
      routeKey: "GET /api/v1/jobs/{jobId}/executions",
    });

    expect(response.statusCode).toBe(400);
    expect(service.listExecutions).not.toHaveBeenCalled();
  });

  it("returns 400 when executionKey is missing", async () => {
    const { handler, service } = setup();

    const response = await handler({
      routeKey: "GET /api/v1/jobs/{jobId}/executions/{executionKey}",
      pathParameters: { jobId },
    });

    expect(response.statusCode).toBe(400);
    expect(service.getExecution).not.toHaveBeenCalled();
  });

  it("returns 404 for a missing execution", async () => {
    const { handler, service } = setup();

    service.getExecution.mockRejectedValue(
      new AppError(ERROR_CODE.EXECUTION_NOT_FOUND, "Execution not found"),
    );

    const response = await handler({
      routeKey: "GET /api/v1/jobs/{jobId}/executions/{executionKey}",
      pathParameters: { jobId, executionKey },
      requestContext: { requestId: "request-001" },
    });

    expect(response.statusCode).toBe(404);
    expect(JSON.parse(response.body).error).toMatchObject({
      code: "EXECUTION_NOT_FOUND",
      requestId: "request-001",
    });
  });

  it("returns 404 for an unknown route", async () => {
    const { handler } = setup();

    const response = await handler({
      routeKey: "GET /unknown",
      requestContext: { requestId: "request-002" },
    });

    expect(response.statusCode).toBe(404);
    expect(JSON.parse(response.body).error).toMatchObject({
      code: "ROUTE_NOT_FOUND",
      requestId: "request-002",
    });
  });

  it("does not expose unexpected internal error details", async () => {
    const { handler, service } = setup();

    service.listExecutions.mockRejectedValue(new Error("Sensitive database details"));

    const log = vi.spyOn(console, "error").mockImplementation(() => {});

    try {
      const response = await handler({
        routeKey: "GET /api/v1/jobs/{jobId}/executions",
        pathParameters: { jobId },
      });

      expect(response.statusCode).toBe(500);
      expect(response.body).not.toContain("Sensitive database details");
    } finally {
      log.mockRestore();
    }
  });
});
