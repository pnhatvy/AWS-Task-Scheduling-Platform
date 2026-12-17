import { GetQueueUrlCommand, SendMessageCommand } from "@aws-sdk/client-sqs";

import { createSQSClient } from "../clients/sqs.mjs";
import { loadConfig } from "../config/env.mjs";

import { ERROR_CODE, EXECUTION_ERROR_CODE } from "../constants/error-codes.mjs";

import { EXECUTION_STATUS } from "../constants/job-status.mjs";

import { AppError } from "../utils/app-error.mjs";

export class DlqService {
  constructor({ config = loadConfig(), client = createSQSClient(config) } = {}) {
    this.config = config;
    this.client = client;
    this.queueUrl = null;
  }

  async resolveQueueUrl() {
    if (this.queueUrl) {
      return this.queueUrl;
    }

    const result = await this.client.send(
      new GetQueueUrlCommand({
        QueueName: this.config.dlqName,
      }),
    );

    if (!result.QueueUrl) {
      throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Dead-letter queue URL is unavailable");
    }

    this.queueUrl = result.QueueUrl;

    return this.queueUrl;
  }

  buildMessage(execution) {
    if (!execution || execution.status !== EXECUTION_STATUS.FAILED) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Only failed executions can be sent to DLQ");
    }

    const requiredFields = [
      "jobId",
      "executionKey",
      "executionId",
      "scheduledAt",
      "finishedAt",
      "errorCode",
    ];

    for (const field of requiredFields) {
      if (typeof execution[field] !== "string" || !execution[field].trim()) {
        throw new AppError(ERROR_CODE.VALIDATION_ERROR, `Missing execution field: ${field}`);
      }
    }

    if (
      !Number.isInteger(execution.attemptCount) ||
      execution.attemptCount < 0 ||
      execution.attemptCount > 3
    ) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution attempt count");
    }

    const httpStatusCode = execution.httpStatusCode ?? null;

    if (
      httpStatusCode !== null &&
      (!Number.isInteger(httpStatusCode) || httpStatusCode < 100 || httpStatusCode > 599)
    ) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution HTTP status");
    }

    return {
      schemaVersion: 1,
      source: "WORKER",
      jobId: execution.jobId,
      executionKey: execution.executionKey,
      executionId: execution.executionId,
      status: EXECUTION_STATUS.FAILED,
      scheduledAt: execution.scheduledAt,
      httpStatusCode,
      attemptCount: execution.attemptCount,
      errorCode: execution.errorCode,
      failedAt: execution.finishedAt,
    };
  }

  async sendFailedExecution(execution) {
    const message = this.buildMessage(execution);

    try {
      const queueUrl = await this.resolveQueueUrl();

      const result = await this.client.send(
        new SendMessageCommand({
          QueueUrl: queueUrl,
          MessageBody: JSON.stringify(message),

          MessageAttributes: {
            Source: {
              DataType: "String",
              StringValue: "WORKER",
            },
            ErrorCode: {
              DataType: "String",
              StringValue: message.errorCode,
            },
          },
        }),
      );

      if (!result.MessageId) {
        throw new Error("Missing SQS message identifier");
      }

      return {
        delivered: true,
        messageId: result.MessageId,
      };
    } catch (error) {
      console.error("DLQ delivery could not be confirmed", {
        jobId: message.jobId,
        executionId: message.executionId,
        errorCode: EXECUTION_ERROR_CODE.DLQ_DELIVERY_FAILED,
      });

      throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Failed to confirm DLQ delivery", {
        cause: error,
      });
    }
  }
}
