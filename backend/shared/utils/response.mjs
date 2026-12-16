import { normalizeError } from "./app-error.mjs";

const JSON_HEADERS = Object.freeze({
  "Content-Type": "application/json; charset=utf-8",
  "Cache-Control": "no-store",
});

export function jsonResponse(statusCode, payload) {
  return {
    statusCode,
    headers: { ...JSON_HEADERS },
    body: JSON.stringify(payload),
  };
}

export function successResponse(data, statusCode = 200) {
  return jsonResponse(statusCode, {
    success: true,
    data,
  });
}

export function createdResponse(data) {
  return successResponse(data, 201);
}

export function noContentResponse() {
  return {
    statusCode: 204,
    headers: {
      "Cache-Control": "no-store",
    },
  };
}

export function paginationResponse(items, nextCursor = null) {
  return successResponse({
    items,
    nextCursor,
  });
}

export function errorResponse(error, requestId) {
  const normalized = normalizeError(error);

  const payload = {
    success: false,
    error: {
      code: normalized.code,
      message:
        normalized.statusCode >= 500 ? "The request could not be completed" : normalized.message,
    },
  };

  if (requestId) {
    payload.error.requestId = requestId;
  }

  return jsonResponse(normalized.statusCode, payload);
}
