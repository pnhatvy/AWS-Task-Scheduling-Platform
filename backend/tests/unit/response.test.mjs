import { describe, expect, it } from "vitest";

import { AppError, normalizeError } from "../../shared/utils/app-error.mjs";

import {
  jsonResponse,
  successResponse,
  createdResponse,
  noContentResponse,
  paginationResponse,
  errorResponse,
} from "../../shared/utils/response.mjs";

import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

describe("AppError", () => {
  it("creates an application error", () => {
    const error = new AppError(ERROR_CODE.JOB_NOT_FOUND, "Job not found");

    expect(error).toBeInstanceOf(Error);
    expect(error.name).toBe("AppError");
    expect(error.code).toBe("JOB_NOT_FOUND");
    expect(error.statusCode).toBe(404);
  });

  it("preserves a known application error", () => {
    const error = new AppError(ERROR_CODE.VERSION_CONFLICT, "Version conflict");

    expect(normalizeError(error)).toBe(error);
  });

  it("normalizes an unexpected error", () => {
    const error = normalizeError(new Error("Internal database information"));

    expect(error.code).toBe("INTERNAL_ERROR");
    expect(error.statusCode).toBe(500);
  });

  it("normalizes an unknown application error code", () => {
    const error = normalizeError(new AppError("UNKNOWN_CODE", "Unknown error"));

    expect(error.code).toBe("INTERNAL_ERROR");
  });
});

describe("HTTP Response Utilities", () => {
  it("creates a JSON response", () => {
    const response = jsonResponse(200, {
      message: "OK",
    });

    expect(response.statusCode).toBe(200);
    expect(response.headers["Content-Type"]).toBe("application/json; charset=utf-8");
    expect(JSON.parse(response.body)).toEqual({
      message: "OK",
    });
  });

  it("creates a success response", () => {
    const response = successResponse({
      name: "Daily Report",
    });

    expect(response.statusCode).toBe(200);
    expect(JSON.parse(response.body)).toEqual({
      success: true,
      data: { name: "Daily Report" },
    });
  });

  it("creates an HTTP 201 response", () => {
    const response = createdResponse({
      jobId: "test-job",
    });

    expect(response.statusCode).toBe(201);
  });

  it("creates an HTTP 204 response without a body", () => {
    const response = noContentResponse();

    expect(response.statusCode).toBe(204);
    expect(response.body).toBeUndefined();
  });

  it("creates a pagination response", () => {
    const response = paginationResponse([{ jobId: "test-job" }], "next-page-cursor");

    expect(JSON.parse(response.body)).toEqual({
      success: true,
      data: {
        items: [{ jobId: "test-job" }],
        nextCursor: "next-page-cursor",
      },
    });
  });

  it("defaults nextCursor to null", () => {
    const response = paginationResponse([]);

    expect(JSON.parse(response.body).data.nextCursor).toBeNull();
  });

  it("creates a known error response", () => {
    const error = new AppError(ERROR_CODE.JOB_NOT_FOUND, "Job not found");

    const response = errorResponse(error, "request-001");

    expect(response.statusCode).toBe(404);
    expect(JSON.parse(response.body)).toEqual({
      success: false,
      error: {
        code: "JOB_NOT_FOUND",
        message: "Job not found",
        requestId: "request-001",
      },
    });
  });

  it("omits requestId when unavailable", () => {
    const response = errorResponse(new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid request"));

    expect(JSON.parse(response.body).error.requestId).toBeUndefined();
  });

  it("does not expose unexpected error details", () => {
    const response = errorResponse(new Error("Sensitive internal information"));

    expect(response.statusCode).toBe(500);
    expect(response.body).not.toContain("Sensitive internal information");
    expect(response.body).not.toContain("stack");
  });

  it("does not expose internal service error details", () => {
    const response = errorResponse(
      new AppError(ERROR_CODE.DATABASE_ERROR, "Internal database failure details"),
    );

    expect(response.statusCode).toBe(500);
    expect(response.body).not.toContain("Internal database failure details");
  });
});
