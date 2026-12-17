import { ExecutionRepository } from "../repositories/execution.repository.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";
import { validateJobId } from "../validators/job.validator.mjs";
import {
  validateExecutionKey,
  validateExecutionListQuery,
} from "../validators/execution-api.validator.mjs";

const PUBLIC_FIELDS = Object.freeze([
  "jobId",
  "executionKey",
  "executionId",
  "jobVersion",
  "schedulerExecutionId",
  "endpoint",
  "httpMethod",
  "scheduledAt",
  "startedAt",
  "finishedAt",
  "status",
  "httpStatusCode",
  "attemptCount",
  "retryCount",
  "durationMs",
  "scheduleDelayMs",
  "errorCode",
  "errorMessage",
]);

function toPublicExecution(execution) {
  const result = {};

  for (const field of PUBLIC_FIELDS) {
    if (execution[field] !== undefined) {
      result[field] = execution[field];
    }
  }

  return result;
}

export class ExecutionHistoryService {
  constructor({ repository = new ExecutionRepository() } = {}) {
    this.repository = repository;
  }

  async listExecutions(jobId, query = {}) {
    const validJobId = validateJobId(jobId);
    const pagination = validateExecutionListQuery(query);

    const result = await this.repository.listByJob(validJobId, pagination);

    return {
      items: result.items.map(toPublicExecution),
      nextCursor: result.nextCursor,
    };
  }

  async getExecution(jobId, executionKey) {
    const validJobId = validateJobId(jobId);
    const validExecutionKey = validateExecutionKey(executionKey);

    const execution = await this.repository.findByKey(validJobId, validExecutionKey);

    if (!execution) {
      throw new AppError(ERROR_CODE.EXECUTION_NOT_FOUND, "Execution not found");
    }

    return toPublicExecution(execution);
  }
}
