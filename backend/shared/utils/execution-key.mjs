import { createHash } from "node:crypto";

import { validateExecutionEvent } from "../validators/execution.validator.mjs";

export function createExecutionIdentity(event) {
  const { jobId, scheduledAt } = validateExecutionEvent(event);

  const identity = `${jobId}#${scheduledAt}`;

  const executionId = createHash("sha256").update(identity, "utf8").digest("hex");

  const executionKey = `${scheduledAt}#${executionId}`;

  return {
    executionId,
    executionKey,
  };
}
