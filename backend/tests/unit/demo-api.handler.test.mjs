import { beforeEach, describe, expect, it, vi } from "vitest";

import { createHandler } from "../../functions/demo-api/index.mjs";

const timestamp = "2026-12-17T06:00:00.000Z";
const idempotencyKey = "a".repeat(64);

function createEvent(method, path, options = {}) {
  return {
    version: "2.0",
    rawPath: path,
    requestContext: {
      http: {
        method,
        path,
      },
    },
    ...options,
  };
}

function createPostEvent(options = {}) {
  return createEvent("POST", "/demo/reports", {
    headers: {
      "content-type": "application/json",
      "idempotency-key": idempotencyKey,
    },
    body: JSON.stringify({
      reportType: "daily-summary",
    }),
    ...options,
  });
}

describe("Demo API Handler", () => {
  let handler;
  let wait;

  beforeEach(() => {
    wait = vi.fn().mockResolvedValue(undefined);

    handler = createHandler({
      clock: () => timestamp,
      wait,
    });
  });

  describe("Health endpoints", () => {
    it.each(["/health", "/demo/health"])("returns HTTP 200 for %s", async (path) => {
      const result = await handler(createEvent("GET", path));

      expect(result.statusCode).toBe(200);

      expect(JSON.parse(result.body)).toMatchObject({
        status: "OK",
        service: "task-scheduling-demo-api",
        timestamp,
      });
    });
  });

  describe("Error endpoints", () => {
    it.each(["/error", "/demo/error"])("returns HTTP 500 for %s", async (path) => {
      const result = await handler(createEvent("GET", path));

      expect(result.statusCode).toBe(500);

      expect(JSON.parse(result.body)).toMatchObject({
        status: "ERROR",
      });
    });

    it("returns HTTP 503 for temporary failure", async () => {
      const result = await handler(createEvent("GET", "/demo/unstable"));

      expect(result.statusCode).toBe(503);

      expect(JSON.parse(result.body)).toMatchObject({
        status: "UNAVAILABLE",
      });
    });

    it("provides a deterministic temporary failure", async () => {
      const event = createEvent("GET", "/demo/unstable");

      const first = await handler(event);
      const second = await handler(event);

      expect(first.statusCode).toBe(503);
      expect(second.statusCode).toBe(503);
    });
  });

  describe("Timeout endpoint", () => {
    it("waits for twelve seconds", async () => {
      await handler(createEvent("GET", "/demo/timeout"));

      expect(wait).toHaveBeenCalledExactlyOnceWith(12000);
    });

    it("returns a delayed successful response", async () => {
      const result = await handler(createEvent("GET", "/demo/timeout"));

      expect(result.statusCode).toBe(200);

      expect(JSON.parse(result.body)).toMatchObject({
        status: "OK",
        delayMs: 12000,
      });
    });
  });

  describe("GET reports", () => {
    it("returns demo reports", async () => {
      const result = await handler(createEvent("GET", "/demo/reports"));

      expect(result.statusCode).toBe(200);

      const body = JSON.parse(result.body);

      expect(body.reports).toHaveLength(2);

      expect(body.reports[0]).toMatchObject({
        reportId: "demo-report-001",
        status: "COMPLETED",
      });
    });
  });

  describe("POST reports", () => {
    it("accepts a valid JSON request", async () => {
      const result = await handler(createPostEvent());

      expect(result.statusCode).toBe(200);

      expect(JSON.parse(result.body)).toMatchObject({
        status: "OK",
        simulated: true,
        idempotencyKey,
      });
    });

    it("accepts case-insensitive header names", async () => {
      const result = await handler(
        createPostEvent({
          headers: {
            "Content-Type": "application/json",
            "Idempotency-Key": idempotencyKey,
          },
        }),
      );

      expect(result.statusCode).toBe(200);
    });

    it("accepts JSON content type with charset", async () => {
      const result = await handler(
        createPostEvent({
          headers: {
            "content-type": "application/json; charset=utf-8",
            "idempotency-key": idempotencyKey,
          },
        }),
      );

      expect(result.statusCode).toBe(200);
    });

    it("rejects a missing idempotency key", async () => {
      const result = await handler(
        createPostEvent({
          headers: {
            "content-type": "application/json",
          },
        }),
      );

      expect(result.statusCode).toBe(400);
    });

    it("rejects an invalid idempotency key", async () => {
      const result = await handler(
        createPostEvent({
          headers: {
            "content-type": "application/json",
            "idempotency-key": "invalid",
          },
        }),
      );

      expect(result.statusCode).toBe(400);
    });

    it("rejects unsupported content types", async () => {
      const result = await handler(
        createPostEvent({
          headers: {
            "content-type": "text/plain",
            "idempotency-key": idempotencyKey,
          },
        }),
      );

      expect(result.statusCode).toBe(415);
    });

    it("rejects a missing request body", async () => {
      const result = await handler(
        createPostEvent({
          body: undefined,
        }),
      );

      expect(result.statusCode).toBe(400);
    });

    it("rejects malformed JSON", async () => {
      const result = await handler(
        createPostEvent({
          body: "{invalid-json",
        }),
      );

      expect(result.statusCode).toBe(400);
    });

    it.each(["null", "[]", '"hello"', "123", "true"])(
      "rejects non-object JSON %s",
      async (body) => {
        const result = await handler(createPostEvent({ body }));

        expect(result.statusCode).toBe(400);
      },
    );

    it("accepts an empty JSON object", async () => {
      const result = await handler(
        createPostEvent({
          body: "{}",
        }),
      );

      expect(result.statusCode).toBe(200);
    });

    it("rejects oversized request bodies", async () => {
      const result = await handler(
        createPostEvent({
          body: JSON.stringify({
            value: "a".repeat(16384),
          }),
        }),
      );

      expect(result.statusCode).toBe(413);
    });

    it("decodes base64-encoded request bodies", async () => {
      const result = await handler(
        createPostEvent({
          isBase64Encoded: true,
          body: Buffer.from(
            JSON.stringify({
              reportType: "daily-summary",
            }),
          ).toString("base64"),
        }),
      );

      expect(result.statusCode).toBe(200);
    });

    it("does not echo submitted request data", async () => {
      const result = await handler(
        createPostEvent({
          body: JSON.stringify({
            value: "private-request-data",
          }),
        }),
      );

      expect(result.body).not.toContain("private-request-data");
    });
  });

  describe("Routing and response format", () => {
    it("returns HTTP 404 for unknown paths", async () => {
      const result = await handler(createEvent("GET", "/unknown"));

      expect(result.statusCode).toBe(404);
    });

    it("rejects unsupported methods", async () => {
      const result = await handler(createEvent("DELETE", "/demo/reports"));

      expect(result.statusCode).toBe(404);
    });

    it("supports legacy API Gateway events", async () => {
      const result = await handler({
        httpMethod: "GET",
        path: "/health",
      });

      expect(result.statusCode).toBe(200);
    });

    it("returns JSON response headers", async () => {
      const result = await handler(createEvent("GET", "/health"));

      expect(result.headers).toMatchObject({
        "Content-Type": "application/json; charset=utf-8",
        "Cache-Control": "no-store",
      });
    });

    it("handles an empty event", async () => {
      const result = await handler();

      expect(result.statusCode).toBe(404);
    });
  });
});
