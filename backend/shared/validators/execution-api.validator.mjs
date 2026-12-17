import { z } from "zod";

import { PAGINATION_LIMITS } from "../constants/limits.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";

const querySchema = z.strictObject({
  limit: z
    .string()
    .regex(/^[1-9]\d*$/)
    .transform(Number)
    .pipe(z.number().int().min(PAGINATION_LIMITS.MIN_LIMIT).max(PAGINATION_LIMITS.MAX_LIMIT))
    .optional(),

  cursor: z.string().min(1).max(16384).optional(),
});

export function validateExecutionListQuery(input = {}) {
  const result = querySchema.safeParse(input);

  if (!result.success) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution list query");
  }

  return {
    limit: result.data.limit ?? PAGINATION_LIMITS.DEFAULT_LIMIT,
    cursor: result.data.cursor,
  };
}

export function validateExecutionKey(value) {
  // Chấp nhận cả khóa mới lẫn khóa lịch sử, không tự decode URL lần nữa.
  if (
    typeof value !== "string" ||
    value.trim().length === 0 ||
    Buffer.byteLength(value, "utf8") > 1024
  ) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution key");
  }

  return value;
}
