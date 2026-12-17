import { describe, expect, it } from "vitest";

import {
  validateExecutionKey,
  validateExecutionListQuery,
} from "../../shared/validators/execution-api.validator.mjs";

describe("Execution API validation", () => {
  it("uses the default pagination limit", () => {
    const result = validateExecutionListQuery();

    expect(result.limit).toBe(20);
    expect(result.cursor).toBeUndefined();
  });

  it("accepts a valid limit and cursor", () => {
    expect(validateExecutionListQuery({ limit: "10", cursor: "abc_123" })).toEqual({
      limit: 10,
      cursor: "abc_123",
    });
  });

  it.each(["0", "-1", "1.5", "101", "abc"])("rejects invalid limit %s", (limit) => {
    expect(() => validateExecutionListQuery({ limit })).toThrow();
  });

  it("rejects unknown query parameters", () => {
    expect(() => validateExecutionListQuery({ unexpected: "value" })).toThrow();
  });

  it("rejects an empty cursor", () => {
    expect(() => validateExecutionListQuery({ cursor: "" })).toThrow();
  });

  it("accepts an execution key containing a hash separator", () => {
    const key = "2026-12-17T06:00:00.000Z#example";

    expect(validateExecutionKey(key)).toBe(key);
  });

  it.each(["", "   ", null, undefined])("rejects an invalid key", (key) => {
    expect(() => validateExecutionKey(key)).toThrow();
  });

  it("rejects a key over 1024 UTF-8 bytes", () => {
    expect(() => validateExecutionKey("a".repeat(1025))).toThrow();
  });
});
