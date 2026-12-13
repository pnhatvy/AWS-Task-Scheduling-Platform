import { describe, expect, it } from "vitest";

describe("Backend environment", () => {
  it("supports native fetch", () => {
    expect(typeof globalThis.fetch).toBe("function");
  });

  it("supports AbortSignal timeout", () => {
    expect(typeof AbortSignal.timeout).toBe("function");
  });

  it("supports JSON serialization", () => {
    const data = { success: true };

    expect(JSON.parse(JSON.stringify(data))).toEqual(data);
  });
});
