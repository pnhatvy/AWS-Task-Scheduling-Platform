import { ERROR_CODE, EXECUTION_ERROR_CODE } from "../constants/error-codes.mjs";

import { HTTP_RESULT_TYPE } from "../constants/job-status.mjs";
import { RETRY_LIMITS } from "../constants/limits.mjs";
import { AppError } from "./app-error.mjs";

export function classifyHttpResult(result) {
  if (result?.type === HTTP_RESULT_TYPE.TIMEOUT) {
    return {
      success: false,
      retryable: true,
      errorCode: EXECUTION_ERROR_CODE.HTTP_TIMEOUT,
      errorMessage: "HTTP request timed out",
    };
  }

  if (result?.type === HTTP_RESULT_TYPE.NETWORK_ERROR) {
    return {
      success: false,
      retryable: true,
      errorCode: EXECUTION_ERROR_CODE.NETWORK_ERROR,
      errorMessage: "HTTP transport failed",
    };
  }

  if (result?.type !== HTTP_RESULT_TYPE.RESPONSE) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid HTTP result type");
  }

  const status = result.httpStatusCode;

  if (!Number.isInteger(status) || status < 100 || status > 599) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid HTTP status code");
  }

  if (status >= 200 && status <= 299) {
    return {
      success: true,
      retryable: false,
    };
  }

  const retryable = RETRY_LIMITS.RETRYABLE_HTTP_STATUS_CODES.includes(status);

  if (status >= 400 && status <= 499) {
    return {
      success: false,
      retryable,
      errorCode: EXECUTION_ERROR_CODE.HTTP_CLIENT_ERROR,
      errorMessage: `HTTP client error: ${status}`,
    };
  }

  if (status >= 500) {
    return {
      success: false,
      retryable,
      errorCode: EXECUTION_ERROR_CODE.HTTP_SERVER_ERROR,
      errorMessage: `HTTP server error: ${status}`,
    };
  }

  return {
    success: false,
    retryable: false,
    errorCode: EXECUTION_ERROR_CODE.HTTP_UNEXPECTED_STATUS,
    errorMessage: `Unexpected HTTP status: ${status}`,
  };
}
