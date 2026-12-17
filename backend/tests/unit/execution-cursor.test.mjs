import { describe, expect, it } from "vitest";
import { validateExecutionListQuery } from "../../shared/validators/execution-api.validator.mjs";

import { decodeExecutionCursor, encodeCursor } from "../../shared/utils/pagination.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const otherJobId = "550e8400-e29b-41d4-a716-446655440001";
const executionKey = "2026-12-17T06:00:00.000Z#example";

describe("Execution pagination cursor", () => {
  it("returns undefined when cursor is not provided", () => {
    expect(decodeExecutionCursor(undefined, jobId)).toBeUndefined();
  });

  it("decodes a cursor for the requested job", () => {
    const cursor = encodeCursor({ jobId, executionKey });

    expect(decodeExecutionCursor(cursor, jobId)).toEqual({
      jobId,
      executionKey,
    });
  });

  it("rejects a cursor belonging to another job", () => {
    const cursor = encodeCursor({ jobId: otherJobId, executionKey });

    expect(() => decodeExecutionCursor(cursor, jobId)).toThrow();
  });

  it.each(["not-json", "!!!", "", "a".repeat(16385)])("rejects an invalid cursor", (cursor) => {
    expect(() => decodeExecutionCursor(cursor, jobId)).toThrow();
  });

  it("rejects a cursor with unexpected fields", () => {
    const cursor = encodeCursor({ jobId, executionKey, extra: true });

    expect(() => decodeExecutionCursor(cursor, jobId)).toThrow();
  });

  it("rejects an oversized execution key", () => {
    const cursor = encodeCursor({ jobId, executionKey: "a".repeat(1025) });

    expect(() => decodeExecutionCursor(cursor, jobId)).toThrow();
  });

  it("accepts a long valid cursor through query validation and decoding", () => {
    const key = "a".repeat(1024);
    const cursor = encodeCursor({ jobId, executionKey: key });

    const query = validateExecutionListQuery({ cursor });

    expect(decodeExecutionCursor(query.cursor, jobId)).toEqual({
      jobId,
      executionKey: key,
    });
  });
});
