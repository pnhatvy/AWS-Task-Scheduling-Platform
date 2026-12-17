import { describe, expect, it, vi } from "vitest";

import { createHandler } from "../../functions/execution-api/index.mjs";
import { ExecutionHistoryService } from "../../shared/services/execution-history.service.mjs";
import { ExecutionRepository } from "../../shared/repositories/execution.repository.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const executionKey = "2026-12-17T06:00:00.000Z#example";

function setup(response) {
  const client = {
    send: vi.fn().mockResolvedValue(response),
  };

  const repository = new ExecutionRepository({
    config: { executionsTable: "TestExecutions" },
    client,
  });

  const service = new ExecutionHistoryService({ repository });

  return {
    client,
    handler: createHandler(service),
  };
}

describe("Execution History local integration", () => {
  it("lists executions without exposing internal fields", async () => {
    const { handler, client } = setup({
      Items: [
        {
          jobId,
          executionKey,
          executionId: "example",
          status: "SUCCESS",
          ownerToken: "internal-token",
          revision: 2,
        },
      ],
      LastEvaluatedKey: { jobId, executionKey },
    });

    const response = await handler({
      routeKey: "GET /api/v1/jobs/{jobId}/executions",
      pathParameters: { jobId },
      queryStringParameters: { limit: "10" },
    });

    const body = JSON.parse(response.body);

    expect(response.statusCode).toBe(200);
    expect(body.data.items).toHaveLength(1);
    expect(body.data.items[0]).not.toHaveProperty("ownerToken");
    expect(body.data.items[0]).not.toHaveProperty("revision");
    expect(body.data.nextCursor).toBeTruthy();

    expect(client.send.mock.calls[0][0].input).toMatchObject({
      TableName: "TestExecutions",
      ExpressionAttributeValues: { ":jobId": jobId },
      Limit: 10,
      ScanIndexForward: false,
    });
  });

  it("gets one execution without exposing internal fields", async () => {
    const { handler, client } = setup({
      Item: {
        jobId,
        executionKey,
        status: "SUCCESS",
        ownerToken: "internal-token",
        revision: 2,
      },
    });

    const response = await handler({
      routeKey: "GET /api/v1/jobs/{jobId}/executions/{executionKey}",
      pathParameters: { jobId, executionKey },
    });

    const body = JSON.parse(response.body);

    expect(response.statusCode).toBe(200);
    expect(body.data.status).toBe("SUCCESS");
    expect(body.data).not.toHaveProperty("ownerToken");
    expect(body.data).not.toHaveProperty("revision");

    expect(client.send.mock.calls[0][0].input.Key).toEqual({
      jobId,
      executionKey,
    });
  });

  it("returns 404 when an execution is not found", async () => {
    const { handler } = setup({});

    const response = await handler({
      routeKey: "GET /api/v1/jobs/{jobId}/executions/{executionKey}",
      pathParameters: { jobId, executionKey },
    });

    expect(response.statusCode).toBe(404);
    expect(JSON.parse(response.body).error.code).toBe("EXECUTION_NOT_FOUND");
  });

  it("uses the returned cursor to request the next page", async () => {
    const firstItem = {
      jobId,
      executionKey,
      status: "SUCCESS",
    };

    const secondKey = "2026-12-16T06:00:00.000Z#second";

    const { handler, client } = setup({
      Items: [firstItem],
      LastEvaluatedKey: { jobId, executionKey },
    });

    const event = {
      routeKey: "GET /api/v1/jobs/{jobId}/executions",
      pathParameters: { jobId },
      queryStringParameters: { limit: "1" },
    };

    const firstResponse = await handler(event);
    const firstPage = JSON.parse(firstResponse.body).data;

    expect(firstResponse.statusCode).toBe(200);
    expect(firstPage.items).toHaveLength(1);
    expect(firstPage.nextCursor).toBeTruthy();

    client.send.mockResolvedValueOnce({
      Items: [{ jobId, executionKey: secondKey, status: "FAILED" }],
    });

    const secondResponse = await handler({
      ...event,
      queryStringParameters: {
        limit: "1",
        cursor: firstPage.nextCursor,
      },
    });

    const secondPage = JSON.parse(secondResponse.body).data;

    expect(secondResponse.statusCode).toBe(200);
    expect(secondPage.items[0].executionKey).toBe(secondKey);
    expect(secondPage.nextCursor).toBeNull();

    expect(client.send.mock.calls[1][0].input.ExclusiveStartKey).toEqual({
      jobId,
      executionKey,
    });
  });
});
