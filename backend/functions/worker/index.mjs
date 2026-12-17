import { ExecutionService } from "../../shared/services/execution.service.mjs";

export function createHandler({
  executionService = new ExecutionService(),
  logger = console,
} = {}) {
  return async function handler(event, context) {
    try {
      return await executionService.execute(event, context);
    } catch (error) {
      logger.error("Worker invocation failed", {
        requestId: context?.awsRequestId,
        errorCode: error?.code ?? "INTERNAL_ERROR",
      });

      throw error;
    }
  };
}

let defaultHandler;

export async function handler(event, context) {
  defaultHandler ??= createHandler();

  return defaultHandler(event, context);
}
