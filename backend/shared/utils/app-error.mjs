import { ERROR_CODE, ERROR_HTTP_STATUS } from "../constants/error-codes.mjs";

export class AppError extends Error {
  constructor(code, message, options = {}) {
    super(message, options);

    this.name = "AppError";
    this.code = code;
    this.statusCode = ERROR_HTTP_STATUS[code] ?? 500;
  }
}

export function normalizeError(error) {
  if (error instanceof AppError && Object.hasOwn(ERROR_HTTP_STATUS, error.code)) {
    return error;
  }

  return new AppError(ERROR_CODE.INTERNAL_ERROR, "An unexpected error occurred");
}
