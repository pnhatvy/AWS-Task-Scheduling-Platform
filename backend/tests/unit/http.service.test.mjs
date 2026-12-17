import { beforeEach, describe, expect, it, vi } from "vitest";

import { HttpService } from "../../shared/services/http.service.mjs";

import { HTTP_RESULT_TYPE } from "../../shared/constants/job-status.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

const config = {
  demoApiUrl: "https://example.invalid",
};

const executionId = "a".repeat(64);

const validJob = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  version: 2,
  endpoint: "https://example.invalid/health",
  httpMethod: "GET",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 2,
    baseDelayMs: 1000,
  },
};

const postJob = {
  ...validJob,
  endpoint: "https://example.invalid/demo/reports",
  httpMethod: "POST",
  requestBody: {
    reportType: "daily-sales",
  },
};

describe("HttpService", () => {
  let fetchImpl;
  let service;
  let createTimeoutSignal;
  let controller;

  beforeEach(() => {
    fetchImpl = vi.fn();

    controller = new AbortController();

    createTimeoutSignal = vi.fn(() => controller.signal);

    service = new HttpService({
      config,
      fetchImpl,
      clock: () => 1000,
      createTimeoutSignal,
    });

    fetchImpl.mockResolvedValue(new Response(null, { status: 200 }));
  });

  describe("HTTP request construction", () => {
    it("executes a GET request", async () => {
      await service.execute(validJob, executionId);

      expect(fetchImpl).toHaveBeenCalledWith(
        validJob.endpoint,
        expect.objectContaining({
          method: "GET",
        }),
      );
    });

    it("does not include a GET request body", async () => {
      await service.execute(validJob, executionId);

      const options = fetchImpl.mock.calls[0][1];

      expect(options).not.toHaveProperty("body");
    });

    it("sets the Accept header", async () => {
      await service.execute(validJob, executionId);

      expect(fetchImpl.mock.calls[0][1].headers.Accept).toBe("application/json");
    });

    it("executes a POST request", async () => {
      await service.execute(postJob, executionId);

      expect(fetchImpl).toHaveBeenCalledWith(
        postJob.endpoint,
        expect.objectContaining({
          method: "POST",
        }),
      );
    });

    it("serializes the POST request body", async () => {
      await service.execute(postJob, executionId);

      expect(fetchImpl.mock.calls[0][1].body).toBe(JSON.stringify(postJob.requestBody));
    });

    it("sets the JSON content type", async () => {
      await service.execute(postJob, executionId);

      expect(fetchImpl.mock.calls[0][1].headers["Content-Type"]).toBe("application/json");
    });

    it("sets the POST idempotency key", async () => {
      await service.execute(postJob, executionId);

      expect(fetchImpl.mock.calls[0][1].headers["Idempotency-Key"]).toBe(executionId);
    });

    it("preserves the idempotency key across attempts", async () => {
      await service.execute(postJob, executionId);
      await service.execute(postJob, executionId);

      const first = fetchImpl.mock.calls[0][1].headers;

      const second = fetchImpl.mock.calls[1][1].headers;

      expect(first["Idempotency-Key"]).toBe(second["Idempotency-Key"]);
    });

    it("uses an empty JSON object for missing POST body", async () => {
      await service.execute(
        {
          ...postJob,
          requestBody: undefined,
        },
        executionId,
      );

      expect(fetchImpl.mock.calls[0][1].body).toBe("{}");
    });

    it("rejects redirects", async () => {
      await service.execute(validJob, executionId);

      expect(fetchImpl.mock.calls[0][1].redirect).toBe("error");
    });

    it("uses the configured timeout", async () => {
      await service.execute(
        {
          ...validJob,
          timeoutMs: 10000,
        },
        executionId,
      );

      expect(createTimeoutSignal).toHaveBeenCalledWith(10000);
    });

    it("passes the timeout signal to fetch", async () => {
      await service.execute(validJob, executionId);

      expect(fetchImpl.mock.calls[0][1].signal).toBe(controller.signal);
    });
  });

  describe("HTTP response handling", () => {
    it.each([200, 201, 204, 400, 404, 429, 500, 503])("returns HTTP status %s", async (status) => {
      fetchImpl.mockResolvedValue(new Response(null, { status }));

      const result = await service.execute(validJob, executionId);

      expect(result).toMatchObject({
        type: HTTP_RESULT_TYPE.RESPONSE,
        httpStatusCode: status,
      });
    });

    it("calculates HTTP duration", async () => {
      const clock = vi.fn().mockReturnValueOnce(1000).mockReturnValueOnce(1250);

      service = new HttpService({
        config,
        fetchImpl,
        clock,
        createTimeoutSignal,
      });

      const result = await service.execute(validJob, executionId);

      expect(result.durationMs).toBe(250);
    });

    it("does not read or return the response body", async () => {
      const response = {
        status: 200,
        text: vi.fn(),
        json: vi.fn(),
        body: {
          cancel: vi.fn().mockResolvedValue(undefined),
        },
      };

      fetchImpl.mockResolvedValue(response);

      const result = await service.execute(validJob, executionId);

      expect(response.text).not.toHaveBeenCalled();
      expect(response.json).not.toHaveBeenCalled();

      expect(response.body.cancel).toHaveBeenCalledOnce();

      expect(result).not.toHaveProperty("responseBody");
    });

    it("preserves the HTTP result when body cleanup fails", async () => {
      fetchImpl.mockResolvedValue({
        status: 200,
        body: {
          cancel: vi.fn().mockRejectedValue(new Error("Cleanup failed")),
        },
      });

      const result = await service.execute(validJob, executionId);

      expect(result.type).toBe(HTTP_RESULT_TYPE.RESPONSE);

      expect(result.httpStatusCode).toBe(200);
    });
  });

  describe("transport errors", () => {
    it("returns a timeout result", async () => {
      fetchImpl.mockRejectedValue(new DOMException("Request timed out", "TimeoutError"));

      const result = await service.execute(validJob, executionId);

      expect(result).toMatchObject({
        type: HTTP_RESULT_TYPE.TIMEOUT,
        httpStatusCode: null,
      });
    });

    it("recognizes an aborted timeout signal", async () => {
      controller.abort();

      fetchImpl.mockRejectedValue(new Error("Request aborted"));

      const result = await service.execute(validJob, executionId);

      expect(result.type).toBe(HTTP_RESULT_TYPE.TIMEOUT);
    });

    it("returns a network error result", async () => {
      fetchImpl.mockRejectedValue(new TypeError("Fetch failed"));

      const result = await service.execute(validJob, executionId);

      expect(result).toMatchObject({
        type: HTTP_RESULT_TYPE.NETWORK_ERROR,
        httpStatusCode: null,
      });
    });

    it("does not expose raw transport errors", async () => {
      fetchImpl.mockRejectedValue(new Error("Sensitive internal information"));

      const result = await service.execute(validJob, executionId);

      expect(JSON.stringify(result)).not.toContain("Sensitive internal information");
    });

    it("does not retry failed requests internally", async () => {
      fetchImpl.mockRejectedValue(new TypeError("Fetch failed"));

      await service.execute(validJob, executionId);

      expect(fetchImpl).toHaveBeenCalledOnce();
    });
  });

  describe("request validation", () => {
    it("rejects unauthorized endpoints", async () => {
      await expect(
        service.execute(
          {
            ...validJob,
            endpoint: "https://external.invalid/health",
          },
          executionId,
        ),
      ).rejects.toMatchObject({
        code: ERROR_CODE.ENDPOINT_NOT_ALLOWED,
      });

      expect(fetchImpl).not.toHaveBeenCalled();
    });

    it("rejects invalid HTTP methods", async () => {
      await expect(
        service.execute(
          {
            ...validJob,
            httpMethod: "DELETE",
          },
          executionId,
        ),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });

      expect(fetchImpl).not.toHaveBeenCalled();
    });

    it("rejects invalid execution identifiers", async () => {
      await expect(service.execute(validJob, "invalid-id")).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });

      expect(fetchImpl).not.toHaveBeenCalled();
    });

    it("rejects invalid timeout configuration", async () => {
      await expect(
        service.execute(
          {
            ...validJob,
            timeoutMs: 99999,
          },
          executionId,
        ),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });

      expect(fetchImpl).not.toHaveBeenCalled();
    });
  });
});
