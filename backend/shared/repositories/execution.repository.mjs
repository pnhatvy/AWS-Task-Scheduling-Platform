import { GetCommand, PutCommand, QueryCommand, UpdateCommand } from "@aws-sdk/lib-dynamodb";
import { encodeCursor, decodeExecutionCursor } from "../utils/pagination.mjs";
import { createDynamoDBClient } from "../clients/dynamodb.mjs";
import { loadConfig } from "../config/env.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { EXECUTION_STATUS } from "../constants/job-status.mjs";
import { AppError } from "../utils/app-error.mjs";

const PROGRESS_FIELDS = Object.freeze([
  "status",
  "attemptCount",
  "httpStatusCode",
  "errorCode",
  "errorMessage",
]);

const FINAL_FIELDS = Object.freeze([
  ...PROGRESS_FIELDS,
  "finishedAt",
  "durationMs",
  "retryCount",
  "responseBody",
]);

export class ExecutionRepository {
  constructor({ config = loadConfig(), client = createDynamoDBClient(config) } = {}) {
    this.client = client;
    this.tableName = config.executionsTable;
  }

  async execute(command, conflictCode) {
    try {
      return await this.client.send(command);
    } catch (error) {
      if (error.name === "ConditionalCheckFailedException" && conflictCode) {
        throw new AppError(conflictCode, "Execution state or revision has changed", {
          cause: error,
        });
      }

      throw new AppError(ERROR_CODE.DATABASE_ERROR, "Execution database operation failed", {
        cause: error,
      });
    }
  }

  async claim(execution) {
    const item = {
      ...execution,
      status: EXECUTION_STATUS.RUNNING,
      attemptCount: 0,
      revision: 1,
      updatedAt: new Date().toISOString(),
    };

    try {
      await this.client.send(
        new PutCommand({
          TableName: this.tableName,
          Item: item,
          ConditionExpression:
            "attribute_not_exists(jobId) AND " + "attribute_not_exists(executionKey)",
        }),
      );

      return {
        claimed: true,
        execution: item,
      };
    } catch (error) {
      if (error.name === "ConditionalCheckFailedException") {
        return {
          claimed: false,
          execution: null,
        };
      }

      throw new AppError(ERROR_CODE.DATABASE_ERROR, "Failed to claim execution", { cause: error });
    }
  }

  async findByKey(jobId, executionKey) {
    const result = await this.execute(
      new GetCommand({
        TableName: this.tableName,
        Key: {
          jobId,
          executionKey,
        },
        ConsistentRead: true,
      }),
    );

    return result.Item ?? null;
  }

  async listByJob(jobId, { limit, cursor } = {}) {
    const lastKey = decodeExecutionCursor(cursor, jobId);

    const result = await this.execute(
      new QueryCommand({
        TableName: this.tableName,
        KeyConditionExpression: "jobId = :jobId",
        ExpressionAttributeValues: {
          ":jobId": jobId,
        },
        Limit: limit,
        ExclusiveStartKey: lastKey,
        ScanIndexForward: false,
      }),
    );

    return {
      items: result.Items ?? [],
      nextCursor: encodeCursor(result.LastEvaluatedKey),
    };
  }

  async updateProgress(execution, changes) {
    if (![EXECUTION_STATUS.RUNNING, EXECUTION_STATUS.RETRYING].includes(changes.status)) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution progress status");
    }

    return this.updateOwnedExecution(execution, changes, PROGRESS_FIELDS);
  }

  async finalize(execution, changes) {
    if (![EXECUTION_STATUS.SUCCESS, EXECUTION_STATUS.FAILED].includes(changes.status)) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid final execution status");
    }

    if (
      typeof changes.finishedAt !== "string" ||
      !Number.isFinite(Date.parse(changes.finishedAt)) ||
      !Number.isFinite(changes.durationMs) ||
      changes.durationMs < 0
    ) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution finalization data");
    }

    return this.updateOwnedExecution(execution, changes, FINAL_FIELDS);
  }

  async updateOwnedExecution(execution, changes, allowedFields) {
    if (
      !execution.ownerToken ||
      !Number.isSafeInteger(execution.revision) ||
      execution.revision < 1
    ) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid execution ownership");
    }

    const names = {
      "#status": "status",
      "#owner": "ownerToken",
      "#revision": "revision",
      "#updatedAt": "updatedAt",
    };

    const values = {
      ":owner": execution.ownerToken,
      ":expectedRevision": execution.revision,
      ":nextRevision": execution.revision + 1,
      ":running": EXECUTION_STATUS.RUNNING,
      ":retrying": EXECUTION_STATUS.RETRYING,
      ":updatedAt": new Date().toISOString(),
    };

    const assignments = ["#revision = :nextRevision", "#updatedAt = :updatedAt"];

    for (const [field, value] of Object.entries(changes)) {
      if (!allowedFields.includes(field)) {
        throw new AppError(
          ERROR_CODE.VALIDATION_ERROR,
          `Execution field cannot be updated: ${field}`,
        );
      }

      if (value === undefined) {
        continue;
      }

      const nameKey = `#field_${field}`;
      const valueKey = `:field_${field}`;

      names[nameKey] = field;
      values[valueKey] = value;

      assignments.push(`${nameKey} = ${valueKey}`);
    }

    const result = await this.execute(
      new UpdateCommand({
        TableName: this.tableName,

        Key: {
          jobId: execution.jobId,
          executionKey: execution.executionKey,
        },

        UpdateExpression: `SET ${assignments.join(", ")}`,

        ConditionExpression:
          "attribute_exists(jobId) AND " +
          "#owner = :owner AND " +
          "#revision = :expectedRevision AND " +
          "(#status = :running OR #status = :retrying)",

        ExpressionAttributeNames: names,

        ExpressionAttributeValues: values,

        ReturnValues: "ALL_NEW",
      }),

      ERROR_CODE.VERSION_CONFLICT,
    );

    return result.Attributes;
  }
}
