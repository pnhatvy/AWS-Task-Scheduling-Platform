import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";

const ALLOWED_ROUTES = Object.freeze({
  GET: Object.freeze([
    "/health",
    "/error",
    "/demo/health",
    "/demo/error",
    "/demo/unstable",
    "/demo/timeout",
    "/demo/reports",
  ]),
  POST: Object.freeze(["/demo/reports"]),
});

export function validateEndpoint(endpoint, httpMethod, demoApiUrl) {
  if (!demoApiUrl) {
    throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Demo API configuration is unavailable");
  }

  let baseUrl;

  try {
    baseUrl = new URL(demoApiUrl);

    if (
      baseUrl.protocol !== "https:" ||
      baseUrl.username ||
      baseUrl.password ||
      baseUrl.search ||
      baseUrl.hash ||
      baseUrl.pathname !== "/"
    ) {
      throw new Error("Invalid base URL");
    }
  } catch {
    throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Demo API configuration is invalid");
  }

  let target;

  try {
    target = new URL(endpoint);
  } catch {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid endpoint URL");
  }

  const allowedPaths = ALLOWED_ROUTES[httpMethod] ?? [];

  if (
    target.protocol !== "https:" ||
    target.origin !== baseUrl.origin ||
    target.username ||
    target.password ||
    target.search ||
    target.hash ||
    !allowedPaths.includes(target.pathname)
  ) {
    throw new AppError(ERROR_CODE.ENDPOINT_NOT_ALLOWED, "Endpoint is not allowed");
  }

  return target.href;
}
