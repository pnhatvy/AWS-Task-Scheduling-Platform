import { describe, expect, it } from "vitest";

import {
  parseJsonBody,
  getPathParameter,
  getQueryParameters,
  getRequestId,
} from "../../shared/utils/request.mjs";

describe("Request Utilities", () => {
  describe("JSON Body Parsing", () => {
    it("parses a valid JSON body", () => {
      expect(
        parseJsonBody({
          body: '{"name":"Daily Report"}',
        }),
      ).toEqual({
        name: "Daily Report",
      });
    });

    it("parses a Base64 encoded body", () => {
      const body = Buffer.from(JSON.stringify({ name: "Daily Report" })).toString("base64");

      expect(
        parseJsonBody({
          body,
          isBase64Encoded: true,
        }),
      ).toEqual({
        name: "Daily Report",
      });
    });

    it.each([undefined, null, "", "   ", 123])("rejects a missing or invalid body: %s", (body) => {
      expect(() => parseJsonBody({ body })).toThrow("Request body is required");
    });

    it.each(["{invalid}", "null", "[]", "123", '"hello"', "true"])(
      "rejects an invalid JSON object: %s",
      (body) => {
        expect(() => parseJsonBody({ body })).toThrow("Request body must be a valid JSON object");
      },
    );
  });

  describe("Path Parameters", () => {
    it("extracts a path parameter", () => {
      expect(
        getPathParameter(
          {
            pathParameters: {
              jobId: "test-job-id",
            },
          },
          "jobId",
        ),
      ).toBe("test-job-id");
    });

    it("rejects a missing path parameter", () => {
      expect(() => getPathParameter({}, "jobId")).toThrow("Missing path parameter: jobId");
    });

    it("rejects an empty path parameter", () => {
      expect(() =>
        getPathParameter(
          {
            pathParameters: { jobId: " " },
          },
          "jobId",
        ),
      ).toThrow("Missing path parameter: jobId");
    });
  });

  describe("Query Parameters", () => {
    it("returns query parameters", () => {
      expect(
        getQueryParameters({
          queryStringParameters: {
            limit: "20",
            cursor: "test-cursor",
          },
        }),
      ).toEqual({
        limit: "20",
        cursor: "test-cursor",
      });
    });

    it("returns an empty object without query parameters", () => {
      expect(getQueryParameters({})).toEqual({});
    });
  });

  describe("Request ID", () => {
    it("prefers the API Gateway request ID", () => {
      expect(
        getRequestId(
          {
            requestContext: {
              requestId: "api-request-001",
            },
          },
          {
            awsRequestId: "lambda-request-001",
          },
        ),
      ).toBe("api-request-001");
    });

    it("falls back to the Lambda request ID", () => {
      expect(getRequestId({}, { awsRequestId: "lambda-request-001" })).toBe("lambda-request-001");
    });

    it("returns undefined without a request ID", () => {
      expect(getRequestId({})).toBeUndefined();
    });
  });
});
