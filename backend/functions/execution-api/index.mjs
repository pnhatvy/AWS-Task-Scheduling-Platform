import { ExecutionHistoryService } from "../../shared/services/execution-history.service.mjs";

import {
  successResponse,
  paginationResponse,
  errorResponse,
  jsonResponse,
} from "../../shared/utils/response.mjs";

import { getPathParameter, getQueryParameters, getRequestId } from "../../shared/utils/request.mjs";

export function createHandler(service) {
  return async function handleRequest(event, context) {
    const requestId = getRequestId(event, context);

    try {
      switch (event.routeKey) {
        case "GET /api/v1/jobs/{jobId}/executions": {
          const jobId = getPathParameter(event, "jobId");
          const query = getQueryParameters(event);

          const result = await service.listExecutions(jobId, query);

          return paginationResponse(result.items, result.nextCursor);
        }

        case "GET /api/v1/jobs/{jobId}/executions/{executionKey}": {
          const jobId = getPathParameter(event, "jobId");
          const executionKey = getPathParameter(event, "executionKey");

          const execution = await service.getExecution(jobId, executionKey);

          return successResponse(execution);
        }

        default:
          return jsonResponse(404, {
            success: false,
            error: {
              code: "ROUTE_NOT_FOUND",
              message: "API route not found",
              ...(requestId ? { requestId } : {}),
            },
          });
      }
    } catch (error) {
      if (!error.statusCode || error.statusCode >= 500) {
        console.error("Execution API request failed", {
          requestId,
          routeKey: event.routeKey,
          errorCode: error.code ?? "INTERNAL_ERROR",
        });
      }

      return errorResponse(error, requestId);
    }
  };
}

let requestHandler;

export async function handler(event, context) {
  requestHandler ??= createHandler(new ExecutionHistoryService());

  return requestHandler(event, context);
}
