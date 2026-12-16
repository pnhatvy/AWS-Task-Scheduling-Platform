import { describe, expect, it } from "vitest";

import { validateEndpoint } from "../../shared/validators/endpoint.validator.mjs";

const BASE_URL = "https://example.invalid";

describe("Endpoint Validator", () => {
  it("accepts an owned GET endpoint", () => {
    expect(validateEndpoint(`${BASE_URL}/health`, "GET", BASE_URL)).toBe(`${BASE_URL}/health`);
  });

  it("accepts an allowed POST endpoint", () => {
    expect(validateEndpoint(`${BASE_URL}/demo/reports`, "POST", BASE_URL)).toBe(
      `${BASE_URL}/demo/reports`,
    );
  });

  it.each([
    "https://external.invalid/health",
    "http://example.invalid/health",
    "https://example.invalid/unknown",
    "https://example.invalid/health?x=1",
    "https://example.invalid/health#section",
    "https://user:pass@example.invalid/health",
  ])("rejects disallowed endpoint: %s", (endpoint) => {
    expect(() => validateEndpoint(endpoint, "GET", BASE_URL)).toThrow("Endpoint is not allowed");
  });

  it("rejects an unsupported method for a route", () => {
    expect(() => validateEndpoint(`${BASE_URL}/health`, "POST", BASE_URL)).toThrow(
      "Endpoint is not allowed",
    );
  });

  it("rejects malformed URLs", () => {
    expect(() => validateEndpoint("invalid-url", "GET", BASE_URL)).toThrow("Invalid endpoint URL");
  });

  it("rejects missing Demo API configuration", () => {
    expect(() => validateEndpoint(`${BASE_URL}/health`, "GET", "")).toThrow(
      "Demo API configuration is unavailable",
    );
  });
});
