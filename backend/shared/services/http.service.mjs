import { loadConfig } from "../config/env.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";

import { HTTP_METHOD, HTTP_RESULT_TYPE } from "../constants/job-status.mjs";

import { AppError } from "../utils/app-error.mjs";

import { validateJobExecutionConfiguration } from "../validators/job-execution.validator.mjs";

export class HttpService {
  constructor({
    config = loadConfig(),
    fetchImpl = globalThis.fetch,
    clock = () => performance.now(),
    createTimeoutSignal = (timeoutMs) => AbortSignal.timeout(timeoutMs),
  } = {}) {
    this.config = config;
    this.fetchImpl = fetchImpl;
    this.clock = clock;
    this.createTimeoutSignal = createTimeoutSignal;
  }

  async execute(job, executionId) {
    const validatedJob = validateJobExecutionConfiguration(job, this.config);

    if (typeof executionId !== "string" || !/^[a-f0-9]{64}$/.test(executionId)) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution identifier");
    }

    const headers = {
      Accept: "application/json",
    };

    const signal = this.createTimeoutSignal(validatedJob.timeoutMs);

    const options = {
      method: validatedJob.httpMethod,
      headers,
      signal,
      redirect: "error",
    };

    if (validatedJob.httpMethod === HTTP_METHOD.POST) {
      headers["Content-Type"] = "application/json";
      headers["Idempotency-Key"] = executionId;

      options.body = JSON.stringify(validatedJob.requestBody ?? {});
    }

    const startedAt = this.clock();

    let response;

    try {
      response = await this.fetchImpl(validatedJob.endpoint, options);
    } catch (error) {
      const timedOut = signal.aborted || error?.name === "TimeoutError";

      return {
        type: timedOut ? HTTP_RESULT_TYPE.TIMEOUT : HTTP_RESULT_TYPE.NETWORK_ERROR,

        httpStatusCode: null,

        durationMs: this.getDuration(startedAt),
      };
    }

    const result = {
      type: HTTP_RESULT_TYPE.RESPONSE,

      httpStatusCode: response.status,

      durationMs: this.getDuration(startedAt),
    };

    // The platform only needs the HTTP status.
    // Do not read or store the response body.
    try {
      if (response.body) {
        await response.body.cancel();
      }
    } catch {
      // Body cleanup must not replace a valid HTTP result.
    }

    return result;
  }

  getDuration(startedAt) {
    return Math.max(0, Math.round(this.clock() - startedAt));
  }
}
