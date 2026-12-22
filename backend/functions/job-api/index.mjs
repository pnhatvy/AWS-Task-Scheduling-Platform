import { JobService } from "../../shared/services/job.service.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";
import { AppError } from "../../shared/utils/app-error.mjs";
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

export function createHandler(service, { enableActivation = false } = {}) {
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

        case "POST /api/v1/jobs/{jobId}/activate": {
          if (!enableActivation) {
            return jsonResponse(404, {
              success: false,
              error: {
                code: "ROUTE_NOT_FOUND",
                message: "API route not found",
                ...(requestId ? { requestId } : {}),
              },
            });
          }
          const jobId = getPathParameter(event, "jobId");
          const input = parseJsonBody(event);

          if (
            Object.keys(input).length !== 1 ||
            !Number.isSafeInteger(input.version) ||
            input.version < 1
          ) {
            throw new AppError(ERROR_CODE.VALIDATION_ERROR, "A valid version is required");
          }

          const job = await service.activateJob(jobId, input.version);

          return successResponse(job);
        }
        case "GET /api/v1/jobs/{jobId}/activation": {
          if (!enableActivation) {
            return jsonResponse(404, {
              success: false,
              error: {
                code: "ROUTE_NOT_FOUND",
                message: "API route not found",
                ...(requestId ? { requestId } : {}),
              },
            });
          }

          const jobId = getPathParameter(event, "jobId");
          const result = await service.inspectActivation(jobId);

          return successResponse(result);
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

export function createRuntimeHandler(service, env = process.env) {
  return createHandler(service, {
    enableActivation: env.ENABLE_JOB_ACTIVATION === "true",
  });
}

let requestHandler;

export async function handler(event, context) {
  requestHandler ??= createRuntimeHandler(new JobService());

  return requestHandler(event, context);
}
