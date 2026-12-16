import { describe, expect, it } from "vitest";

import { encodeCursor, decodeJobCursor } from "../../shared/utils/pagination.mjs";

const key = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
};

describe("Pagination Utilities", () => {
  it("encodes a pagination key", () => {
    expect(typeof encodeCursor(key)).toBe("string");
  });

  it("decodes an encoded cursor", () => {
    expect(decodeJobCursor(encodeCursor(key))).toEqual(key);
  });

  it("returns null when no key exists", () => {
    expect(encodeCursor(undefined)).toBeNull();
  });

  it("accepts an absent cursor", () => {
    expect(decodeJobCursor()).toBeUndefined();
  });

  it.each(["", "invalid-cursor", "!!!", "a".repeat(1025)])(
    "rejects an invalid cursor",
    (cursor) => {
      expect(() => decodeJobCursor(cursor)).toThrow("Invalid pagination cursor");
    },
  );

  it("rejects an invalid job ID", () => {
    const cursor = encodeCursor({
      jobId: "invalid-id",
    });

    expect(() => decodeJobCursor(cursor)).toThrow("Invalid pagination cursor");
  });

  it("rejects unexpected cursor attributes", () => {
    const cursor = encodeCursor({
      ...key,
      extra: "invalid",
    });

    expect(() => decodeJobCursor(cursor)).toThrow("Invalid pagination cursor");
  });
});
