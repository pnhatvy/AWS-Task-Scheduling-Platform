import { PutCommand, GetCommand, ScanCommand } from "@aws-sdk/lib-dynamodb";

import { createDynamoDBClient } from "../clients/dynamodb.mjs";
import { loadConfig } from "../config/env.mjs";
import { JOB_STATUS } from "../constants/job-status.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { PAGINATION_LIMITS } from "../constants/limits.mjs";
import { AppError } from "../utils/app-error.mjs";
import { encodeCursor, decodeJobCursor } from "../utils/pagination.mjs";

export class JobRepository {
  constructor({ config = loadConfig(), client = createDynamoDBClient(config) } = {}) {
    this.client = client;
    this.tableName = config.jobsTable;
  }

  async execute(command, conflictCode) {
    try {
      return await this.client.send(command);
    } catch (error) {
      if (error.name === "ConditionalCheckFailedException" && conflictCode) {
        throw new AppError(conflictCode, "Job state or version has changed");
      }

      throw new AppError(ERROR_CODE.DATABASE_ERROR, "Database operation failed", { cause: error });
    }
  }

  async create(job) {
    await this.execute(
      new PutCommand({
        TableName: this.tableName,
        Item: job,
        ConditionExpression: "attribute_not_exists(jobId)",
      }),
      ERROR_CODE.VERSION_CONFLICT,
    );

    return job;
  }

  async findById(jobId) {
    const result = await this.execute(
      new GetCommand({
        TableName: this.tableName,
        Key: { jobId },
        ConsistentRead: true,
      }),
    );

    return result.Item ?? null;
  }

  async list({ limit = PAGINATION_LIMITS.DEFAULT_LIMIT, cursor } = {}) {
    const items = [];
    let lastKey = decodeJobCursor(cursor);

    do {
      const result = await this.execute(
        new ScanCommand({
          TableName: this.tableName,
          Limit: limit - items.length,
          ExclusiveStartKey: lastKey,
          FilterExpression: "#status <> :deleted",
          ExpressionAttributeNames: {
            "#status": "status",
          },
          ExpressionAttributeValues: {
            ":deleted": JOB_STATUS.DELETED,
          },
        }),
      );

      items.push(...(result.Items ?? []));
      lastKey = result.LastEvaluatedKey;
    } while (items.length < limit && lastKey);

    return {
      items,
      nextCursor: encodeCursor(lastKey),
    };
  }

  async update(job, expectedVersion, expectedStatus) {
    const updatedJob = {
      ...job,
      version: expectedVersion + 1,
      updatedAt: new Date().toISOString(),
    };

    await this.execute(
      new PutCommand({
        TableName: this.tableName,
        Item: updatedJob,
        ConditionExpression:
          "attribute_exists(jobId) AND " +
          "#version = :expectedVersion AND " +
          "#status = :expectedStatus AND " +
          "#status <> :deleted",
        ExpressionAttributeNames: {
          "#version": "version",
          "#status": "status",
        },
        ExpressionAttributeValues: {
          ":expectedVersion": expectedVersion,
          ":expectedStatus": expectedStatus,
          ":deleted": JOB_STATUS.DELETED,
        },
      }),
      ERROR_CODE.VERSION_CONFLICT,
    );

    return updatedJob;
  }

  async softDelete(job, expectedVersion) {
    const deletedAt = new Date().toISOString();

    return this.update(
      {
        ...job,
        status: JOB_STATUS.DELETED,
        deletedAt,
      },
      expectedVersion,
      JOB_STATUS.DELETING,
    );
  }

  async countActive() {
    let count = 0;
    let lastKey;

    do {
      const result = await this.execute(
        new ScanCommand({
          TableName: this.tableName,
          Select: "COUNT",
          ExclusiveStartKey: lastKey,
          ConsistentRead: true,
          FilterExpression: "#status IN (:active, :activating)",
          ExpressionAttributeNames: {
            "#status": "status",
          },
          ExpressionAttributeValues: {
            ":active": JOB_STATUS.ACTIVE,
            ":activating": JOB_STATUS.ACTIVATING,
          },
        }),
      );

      count += result.Count ?? 0;
      lastKey = result.LastEvaluatedKey;
    } while (lastKey);

    return count;
  }
}
