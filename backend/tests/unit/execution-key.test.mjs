import { describe, expect, it } from "vitest";

import { createExecutionIdentity } from "../../shared/utils/execution-key.mjs";

const validEvent = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  scheduledAt: "2026-12-17T05:30:00Z",
  schedulerExecutionId: "scheduler-execution-001",
};

describe("createExecutionIdentity", () => {
  it("generates a SHA-256 execution ID", () => {
    const result = createExecutionIdentity(validEvent);

    expect(result.executionId).toMatch(/^[a-f0-9]{64}$/);
  });

  it("generates the expected execution key structure", () => {
    const result = createExecutionIdentity(validEvent);

    expect(result.executionKey).toBe(`2026-12-17T05:30:00.000Z#${result.executionId}`);
  });

  it("generates the same identity for the same event", () => {
    expect(createExecutionIdentity(validEvent)).toEqual(createExecutionIdentity(validEvent));
  });

  it("ignores different scheduler delivery IDs", () => {
    const first = createExecutionIdentity(validEvent);

    const second = createExecutionIdentity({
      ...validEvent,
      schedulerExecutionId: "scheduler-execution-002",
    });

    expect(first).toEqual(second);
  });

  it("normalizes equivalent scheduled timestamps", () => {
    const first = createExecutionIdentity(validEvent);

    const second = createExecutionIdentity({
      ...validEvent,
      scheduledAt: "2026-12-17T05:30:00.000Z",
    });

    expect(first).toEqual(second);
  });

  it("normalizes equivalent job IDs", () => {
    const first = createExecutionIdentity(validEvent);

    const second = createExecutionIdentity({
      ...validEvent,
      jobId: validEvent.jobId.toUpperCase(),
    });

    expect(first).toEqual(second);
  });

  it("generates different identities for different jobs", () => {
    const first = createExecutionIdentity(validEvent);

    const second = createExecutionIdentity({
      ...validEvent,
      jobId: "550e8400-e29b-41d4-a716-446655440001",
    });

    expect(first.executionId).not.toBe(second.executionId);
  });

  it("generates different identities for different scheduled times", () => {
    const first = createExecutionIdentity(validEvent);

    const second = createExecutionIdentity({
      ...validEvent,
      scheduledAt: "2026-12-17T05:31:00Z",
    });

    expect(first.executionKey).not.toBe(second.executionKey);
  });

  it("preserves chronological execution key ordering", () => {
    const first = createExecutionIdentity(validEvent);

    const second = createExecutionIdentity({
      ...validEvent,
      scheduledAt: "2026-12-17T05:31:00Z",
    });

    expect(first.executionKey < second.executionKey).toBe(true);
  });

  it("rejects invalid execution events", () => {
    expect(() => createExecutionIdentity({})).toThrow();
  });
});
