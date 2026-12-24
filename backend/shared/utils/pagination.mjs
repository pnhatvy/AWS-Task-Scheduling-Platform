import { z } from "zod";

import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "./app-error.mjs";

const jobCursorSchema = z.strictObject({
  jobId: z.uuid(),
});

export function encodeCursor(key) {
  if (!key) {
    return null;
  }

  return Buffer.from(JSON.stringify(key), "utf8").toString("base64url");
}

export function decodeJobCursor(cursor) {
  if (cursor === undefined || cursor === null) {
    return undefined;
  }

  try {
    if (typeof cursor !== "string" || cursor.length > 1024 || !/^[A-Za-z0-9_-]+$/.test(cursor)) {
      throw new Error("Invalid cursor");
    }

    const decoded = Buffer.from(cursor, "base64url").toString("utf8");

    const key = JSON.parse(decoded);

    return jobCursorSchema.parse(key);
  } catch {
    throw new AppError(ERROR_CODE.INVALID_CURSOR, "Invalid pagination cursor");
  }
}

const executionCursorSchema = z.strictObject({
  jobId: z.uuid(),
  executionKey: z.string().min(1),
});

export function decodeExecutionCursor(cursor, jobId) {
  if (cursor === undefined || cursor === null) {
    return undefined;
  }

  try {
    if (typeof cursor !== "string" || cursor.length > 16384 || !/^[A-Za-z0-9_-]+$/.test(cursor)) {
      throw new Error("Invalid cursor");
    }

    const decoded = Buffer.from(cursor, "base64url").toString("utf8");
    const key = executionCursorSchema.parse(JSON.parse(decoded));

    if (key.jobId !== jobId || Buffer.byteLength(key.executionKey, "utf8") > 1024) {
      throw new Error("Invalid cursor");
    }

    return key;
  } catch {
    throw new AppError(ERROR_CODE.INVALID_CURSOR, "Invalid pagination cursor");
  }
}

const activationRecoveryCursorSchema = z.strictObject({
  jobId: z.uuid(),
  status: z.literal("ACTIVATING"),
  updatedAt: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/)
    .refine((value) => {
      const timestamp = Date.parse(value);

      return Number.isFinite(timestamp) && new Date(timestamp).toISOString() === value;
    }),
});

export function decodeActivationRecoveryCursor(cursor, staleBefore) {
  if (cursor === undefined || cursor === null) {
    return undefined;
  }

  try {
    if (typeof cursor !== "string" || cursor.length > 1024 || !/^[A-Za-z0-9_-]+$/.test(cursor)) {
      throw new Error("Invalid cursor");
    }

    const decoded = Buffer.from(cursor, "base64url").toString("utf8");
    const key = activationRecoveryCursorSchema.parse(JSON.parse(decoded));

    if (key.updatedAt > staleBefore) {
      throw new Error("Cursor exceeds recovery cutoff");
    }

    return key;
  } catch {
    throw new AppError(ERROR_CODE.INVALID_CURSOR, "Invalid activation recovery cursor");
  }
}
