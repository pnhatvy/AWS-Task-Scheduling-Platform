import { beforeEach, describe, expect, it, vi } from "vitest";

import { createHandler } from "../../functions/job-api/index.mjs";
import { AppError } from "../../shared/utils/app-error.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const job = {
  jobId,
  name: "Daily Report",
  status: "ACTIVE",
  version: 2,
};

const input = {
  name: "Daily Report",
  endpoint: "https://example.invalid/health",
  httpMethod: "GET",
  scheduleExpression: "rate(5 minutes)",
};

function createEvent(routeKey, overrides = {}) {
  return {
    version: "2.0",
    routeKey,
    requestContext: {
      requestId: "test-request-001",
    },
    ...overrides,
  };
}

describe("Job API Handler", () => {
  let service;
  let handler;

  beforeEach(() => {
    service = {
      createJob: vi.fn().mockResolvedValue(job),
      getJob: vi.fn().mockResolvedValue(job),
      listJobs: vi.fn().mockResolvedValue({
        items: [job],
        nextCursor: null,
      }),
      updateJob: vi.fn().mockResolvedValue({
        ...job,
        name: "Weekly Report",
        version: 4,
      }),
      deleteJob: vi.fn().mockResolvedValue(undefined),
    };

    handler = createHandler(service);
  });

  describe("POST /api/v1/jobs", () => {
    it("creates a job and returns HTTP 201", async () => {
      const response = await handler(
        createEvent("POST /api/v1/jobs", {
          body: JSON.stringify(input),
        }),
      );

      expect(response.statusCode).toBe(201);
      expect(JSON.parse(response.body)).toEqual({
        success: true,
        data: job,
      });

      expect(service.createJob).toHaveBeenCalledWith(input);
    });

    it("rejects a missing request body", async () => {
      const response = await handler(createEvent("POST /api/v1/jobs"));

      expect(response.statusCode).toBe(400);
      expect(service.createJob).not.toHaveBeenCalled();
    });

    it("rejects malformed JSON", async () => {
      const response = await handler(
        createEvent("POST /api/v1/jobs", {
          body: "{invalid}",
        }),
      );

      expect(response.statusCode).toBe(400);
      expect(service.createJob).not.toHaveBeenCalled();
    });

    it("accepts a Base64 encoded request", async () => {
      const response = await handler(
        createEvent("POST /api/v1/jobs", {
          body: Buffer.from(JSON.stringify(input)).toString("base64"),
          isBase64Encoded: true,
        }),
      );

      expect(response.statusCode).toBe(201);
      expect(service.createJob).toHaveBeenCalledWith(input);
    });
  });

  describe("GET /api/v1/jobs", () => {
    it("returns a paginated list", async () => {
      const response = await handler(createEvent("GET /api/v1/jobs"));

      expect(response.statusCode).toBe(200);
      expect(JSON.parse(response.body)).toEqual({
        success: true,
        data: {
          items: [job],
          nextCursor: null,
        },
      });
    });

    it("passes pagination parameters to the service", async () => {
      await handler(
        createEvent("GET /api/v1/jobs", {
          queryStringParameters: {
            limit: "10",
            cursor: "test-cursor",
          },
        }),
      );

      expect(service.listJobs).toHaveBeenCalledWith({
        limit: "10",
        cursor: "test-cursor",
      });
    });
  });

  describe("GET /api/v1/jobs/{jobId}", () => {
    it("returns a job by ID", async () => {
      const response = await handler(
        createEvent("GET /api/v1/jobs/{jobId}", {
          pathParameters: { jobId },
        }),
      );

      expect(response.statusCode).toBe(200);
      expect(JSON.parse(response.body).data).toEqual(job);
      expect(service.getJob).toHaveBeenCalledWith(jobId);
    });

    it("returns HTTP 400 for a missing job ID", async () => {
      const response = await handler(createEvent("GET /api/v1/jobs/{jobId}"));

      expect(response.statusCode).toBe(400);
      expect(service.getJob).not.toHaveBeenCalled();
    });

    it("returns HTTP 404 for a missing job", async () => {
      service.getJob.mockRejectedValue(new AppError(ERROR_CODE.JOB_NOT_FOUND, "Job not found"));

      const response = await handler(
        createEvent("GET /api/v1/jobs/{jobId}", {
          pathParameters: { jobId },
        }),
      );

      expect(response.statusCode).toBe(404);
      expect(JSON.parse(response.body).error.code).toBe("JOB_NOT_FOUND");
    });
  });

  describe("PATCH /api/v1/jobs/{jobId}", () => {
    it("updates a job", async () => {
      const changes = {
        name: "Weekly Report",
        version: 2,
      };

      const response = await handler(
        createEvent("PATCH /api/v1/jobs/{jobId}", {
          pathParameters: { jobId },
          body: JSON.stringify(changes),
        }),
      );

      expect(response.statusCode).toBe(200);
      expect(JSON.parse(response.body).data.version).toBe(4);

      expect(service.updateJob).toHaveBeenCalledWith(jobId, changes);
    });

    it("returns HTTP 409 for a version conflict", async () => {
      service.updateJob.mockRejectedValue(
        new AppError(ERROR_CODE.VERSION_CONFLICT, "Job version does not match"),
      );

      const response = await handler(
        createEvent("PATCH /api/v1/jobs/{jobId}", {
          pathParameters: { jobId },
          body: JSON.stringify({
            name: "Weekly Report",
            version: 1,
          }),
        }),
      );

      expect(response.statusCode).toBe(409);
      expect(JSON.parse(response.body).error.code).toBe("VERSION_CONFLICT");
    });
  });

  describe("DELETE /api/v1/jobs/{jobId}", () => {
    it("returns HTTP 204 without a response body", async () => {
      const response = await handler(
        createEvent("DELETE /api/v1/jobs/{jobId}", {
          pathParameters: { jobId },
        }),
      );

      expect(response.statusCode).toBe(204);
      expect(response.body).toBeUndefined();
      expect(service.deleteJob).toHaveBeenCalledWith(jobId);
    });

    it("rejects deletion without a job ID", async () => {
      const response = await handler(createEvent("DELETE /api/v1/jobs/{jobId}"));

      expect(response.statusCode).toBe(400);
      expect(service.deleteJob).not.toHaveBeenCalled();
    });
  });

  describe("Error Handling", () => {
    it("returns HTTP 404 for an unknown route", async () => {
      const response = await handler(createEvent("GET /unknown"));

      expect(response.statusCode).toBe(404);
      expect(JSON.parse(response.body).error.code).toBe("ROUTE_NOT_FOUND");
      expect(JSON.parse(response.body).error.requestId).toBe("test-request-001");
    });

    it("returns HTTP 429 when the job limit is reached", async () => {
      service.createJob.mockRejectedValue(
        new AppError(ERROR_CODE.JOB_LIMIT_EXCEEDED, "Maximum active job limit reached"),
      );

      const response = await handler(
        createEvent("POST /api/v1/jobs", {
          body: JSON.stringify(input),
        }),
      );

      expect(response.statusCode).toBe(429);
    });

    it("hides internal error details", async () => {
      const logger = vi.spyOn(console, "error").mockImplementation(() => {});

      try {
        service.listJobs.mockRejectedValue(new Error("Internal database details"));

        const response = await handler(createEvent("GET /api/v1/jobs"));

        expect(response.statusCode).toBe(500);
        expect(response.body).not.toContain("Internal database details");

        expect(JSON.parse(response.body).error.code).toBe("INTERNAL_ERROR");
      } finally {
        logger.mockRestore();
      }
    });

    it("includes the request ID in error responses", async () => {
      const response = await handler(createEvent("POST /api/v1/jobs"));

      expect(JSON.parse(response.body).error.requestId).toBe("test-request-001");
    });

    it("returns HTTP 403 for a forbidden endpoint", async () => {
      service.createJob.mockRejectedValue(
        new AppError(ERROR_CODE.ENDPOINT_NOT_ALLOWED, "Endpoint is not allowed"),
      );

      const response = await handler(
        createEvent("POST /api/v1/jobs", {
          body: JSON.stringify(input),
        }),
      );

      expect(response.statusCode).toBe(403);
    });
  });
});
