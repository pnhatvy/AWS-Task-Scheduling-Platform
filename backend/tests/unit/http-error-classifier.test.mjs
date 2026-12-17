import { describe, expect, it } from "vitest";

import { classifyHttpResult } from "../../shared/utils/http-error-classifier.mjs";

import { ERROR_CODE, EXECUTION_ERROR_CODE } from "../../shared/constants/error-codes.mjs";

import { HTTP_RESULT_TYPE } from "../../shared/constants/job-status.mjs";

function response(status) {
  return {
    type: HTTP_RESULT_TYPE.RESPONSE,
    httpStatusCode: status,
  };
}

describe("classifyHttpResult", () => {
  it.each([200, 201, 204, 299])("recognizes successful HTTP status %s", (status) => {
    expect(classifyHttpResult(response(status))).toEqual({
      success: true,
      retryable: false,
    });
  });

  it.each([429, 500, 502, 503, 504])("recognizes retryable HTTP status %s", (status) => {
    expect(classifyHttpResult(response(status))).toMatchObject({
      success: false,
      retryable: true,
    });
  });

  it.each([400, 401, 403, 404, 408, 422])("rejects retry for HTTP client error %s", (status) => {
    expect(classifyHttpResult(response(status))).toMatchObject({
      success: false,
      retryable: false,
      errorCode: EXECUTION_ERROR_CODE.HTTP_CLIENT_ERROR,
    });
  });

  it.each([501, 505])("rejects retry for HTTP server error %s", (status) => {
    expect(classifyHttpResult(response(status))).toMatchObject({
      success: false,
      retryable: false,
      errorCode: EXECUTION_ERROR_CODE.HTTP_SERVER_ERROR,
    });
  });

  it.each([100, 301, 302, 399])("recognizes unexpected HTTP status %s", (status) => {
    expect(classifyHttpResult(response(status))).toMatchObject({
      success: false,
      retryable: false,
      errorCode: EXECUTION_ERROR_CODE.HTTP_UNEXPECTED_STATUS,
    });
  });

  it("classifies timeout errors", () => {
    expect(
      classifyHttpResult({
        type: HTTP_RESULT_TYPE.TIMEOUT,
        httpStatusCode: null,
      }),
    ).toMatchObject({
      success: false,
      retryable: true,
      errorCode: EXECUTION_ERROR_CODE.HTTP_TIMEOUT,
    });
  });

  it("classifies network errors", () => {
    expect(
      classifyHttpResult({
        type: HTTP_RESULT_TYPE.NETWORK_ERROR,
        httpStatusCode: null,
      }),
    ).toMatchObject({
      success: false,
      retryable: true,
      errorCode: EXECUTION_ERROR_CODE.NETWORK_ERROR,
    });
  });

  it("preserves the HTTP client error category for 429", () => {
    expect(classifyHttpResult(response(429))).toMatchObject({
      retryable: true,
      errorCode: EXECUTION_ERROR_CODE.HTTP_CLIENT_ERROR,
    });
  });

  it("preserves the HTTP server error category for 503", () => {
    expect(classifyHttpResult(response(503))).toMatchObject({
      retryable: true,
      errorCode: EXECUTION_ERROR_CODE.HTTP_SERVER_ERROR,
    });
  });

  it.each([99, 600, null, "200", 200.5])("rejects invalid HTTP status %s", (status) => {
    expect(() => classifyHttpResult(response(status))).toThrow(
      expect.objectContaining({
        code: ERROR_CODE.VALIDATION_ERROR,
      }),
    );
  });

  it.each([null, {}, { type: "UNKNOWN" }])("rejects invalid HTTP result %j", (result) => {
    expect(() => classifyHttpResult(result)).toThrow(
      expect.objectContaining({
        code: ERROR_CODE.VALIDATION_ERROR,
      }),
    );
  });
});
