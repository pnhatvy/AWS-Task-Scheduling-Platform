import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "./app-error.mjs";

export function parseJsonBody(event) {
  if (typeof event.body !== "string" || !event.body.trim()) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Request body is required");
  }

  try {
    const rawBody = event.isBase64Encoded
      ? Buffer.from(event.body, "base64").toString("utf8")
      : event.body;

    const body = JSON.parse(rawBody);

    if (body === null || typeof body !== "object" || Array.isArray(body)) {
      throw new Error("Invalid JSON object");
    }

    return body;
  } catch {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Request body must be a valid JSON object");
  }
}

export function getPathParameter(event, name) {
  const value = event.pathParameters?.[name];

  if (typeof value !== "string" || !value.trim()) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, `Missing path parameter: ${name}`);
  }

  return value;
}

export function getQueryParameters(event) {
  return event.queryStringParameters ?? {};
}

export function getRequestId(event, context) {
  return event.requestContext?.requestId ?? context?.awsRequestId;
}
