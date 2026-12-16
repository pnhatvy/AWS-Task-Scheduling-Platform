import { JobService } from "../../shared/services/job.service.mjs";

import {
  successResponse,
  createdResponse,
  noContentResponse,
  paginationResponse,
  errorResponse,
  jsonResponse,
} from "../../shared/utils/response.mjs";

import {
  parseJsonBody,
  getPathParameter,
  getQueryParameters,
  getRequestId,
} from "../../shared/utils/request.mjs";

export function createHandler(service) {
  return async function handleRequest(event, context) {
    const requestId = getRequestId(event, context);

    try {
      switch (event.routeKey) {
        case "POST /api/v1/jobs": {
          const input = parseJsonBody(event);
          const job = await service.createJob(input);

          return createdResponse(job);
        }

        case "GET /api/v1/jobs": {
          const query = getQueryParameters(event);
          const result = await service.listJobs(query);

          return paginationResponse(result.items, result.nextCursor);
        }

        case "GET /api/v1/jobs/{jobId}": {
          const jobId = getPathParameter(event, "jobId");
          const job = await service.getJob(jobId);

          return successResponse(job);
        }

        case "PATCH /api/v1/jobs/{jobId}": {
          const jobId = getPathParameter(event, "jobId");
          const input = parseJsonBody(event);

          const job = await service.updateJob(jobId, input);

          return successResponse(job);
        }

        case "DELETE /api/v1/jobs/{jobId}": {
          const jobId = getPathParameter(event, "jobId");

          await service.deleteJob(jobId);

          return noContentResponse();
        }

        default: {
          return jsonResponse(404, {
            success: false,
            error: {
              code: "ROUTE_NOT_FOUND",
              message: "API route not found",
              ...(requestId ? { requestId } : {}),
            },
          });
        }
      }
    } catch (error) {
      if (!error.statusCode || error.statusCode >= 500) {
        console.error("Job API request failed", {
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
  requestHandler ??= createHandler(new JobService());

  return requestHandler(event, context);
}
