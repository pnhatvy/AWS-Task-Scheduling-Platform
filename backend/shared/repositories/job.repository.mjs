import {
  PutCommand,
  GetCommand,
  ScanCommand,
  UpdateCommand,
  QueryCommand,
} from "@aws-sdk/lib-dynamodb";

import { createDynamoDBClient } from "../clients/dynamodb.mjs";
import { loadConfig } from "../config/env.mjs";
import { JOB_STATUS } from "../constants/job-status.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { PAGINATION_LIMITS, RESOURCE_DEFAULTS } from "../constants/limits.mjs";
import { AppError } from "../utils/app-error.mjs";
import {
  encodeCursor,
  decodeJobCursor,
  decodeActivationRecoveryCursor,
} from "../utils/pagination.mjs";

function isIsoTimestamp(value) {
  if (typeof value !== "string" || value.length !== 24) {
    return false;
  }

  const timestamp = Date.parse(value);

  return Number.isFinite(timestamp) && new Date(timestamp).toISOString() === value;
}

function validateRecoveryRequest({ jobId, expectedVersion, token, now }) {
  if (
    typeof jobId !== "string" ||
    !jobId.trim() ||
    !Number.isSafeInteger(expectedVersion) ||
    expectedVersion < 1 ||
    expectedVersion >= Number.MAX_SAFE_INTEGER ||
    typeof token !== "string" ||
    !token.trim() ||
    !isIsoTimestamp(now)
  ) {
    throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid activation recovery request");
  }
}
export class JobRepository {
  constructor({ config = loadConfig(), client = createDynamoDBClient(config) } = {}) {
    this.client = client;
    this.tableName = config.jobsTable;
    this.activationRecoveryIndex =
      config.activationRecoveryIndex ?? RESOURCE_DEFAULTS.ACTIVATION_RECOVERY_INDEX;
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

  async queryStaleActivations({ staleBefore, limit = PAGINATION_LIMITS.DEFAULT_LIMIT, cursor }) {
    if (
      !isIsoTimestamp(staleBefore) ||
      !Number.isSafeInteger(limit) ||
      limit < PAGINATION_LIMITS.MIN_LIMIT ||
      limit > PAGINATION_LIMITS.MAX_LIMIT
    ) {
      throw new AppError(
        ERROR_CODE.VALIDATION_ERROR,
        "Invalid activation recovery query parameters",
      );
    }

    if (
      typeof this.activationRecoveryIndex !== "string" ||
      !/^[A-Za-z0-9_.-]{3,255}$/.test(this.activationRecoveryIndex)
    ) {
      throw new AppError(
        ERROR_CODE.SERVICE_UNAVAILABLE,
        "Invalid activation recovery index configuration",
      );
    }

    const lastKey = decodeActivationRecoveryCursor(cursor, staleBefore);

    const result = await this.execute(
      new QueryCommand({
        TableName: this.tableName,
        IndexName: this.activationRecoveryIndex,
        KeyConditionExpression: "#status = :activating AND #updatedAt <= :staleBefore",
        ExpressionAttributeNames: {
          "#jobId": "jobId",
          "#status": "status",
          "#updatedAt": "updatedAt",
        },
        ExpressionAttributeValues: {
          ":activating": JOB_STATUS.ACTIVATING,
          ":staleBefore": staleBefore,
        },
        ProjectionExpression: "#jobId",
        ScanIndexForward: true,
        ConsistentRead: false,
        Limit: limit,
        ExclusiveStartKey: lastKey,
      }),
    );

    if (
      !Number.isSafeInteger(result.ScannedCount) ||
      result.ScannedCount < 0 ||
      result.ScannedCount > limit
    ) {
      throw new AppError(
        ERROR_CODE.DATABASE_ERROR,
        "Activation recovery query count could not be confirmed",
      );
    }

    return {
      items: result.Items ?? [],
      scannedCount: result.ScannedCount,
      nextCursor: encodeCursor(result.LastEvaluatedKey),
    };
  }

  async scanStaleActivations({
    now,
    staleBefore,
    limit = PAGINATION_LIMITS.DEFAULT_LIMIT,
    cursor,
  }) {
    if (
      !isIsoTimestamp(now) ||
      !isIsoTimestamp(staleBefore) ||
      staleBefore > now ||
      !Number.isSafeInteger(limit) ||
      limit < PAGINATION_LIMITS.MIN_LIMIT ||
      limit > PAGINATION_LIMITS.MAX_LIMIT
    ) {
      throw new AppError(
        ERROR_CODE.VALIDATION_ERROR,
        "Invalid activation recovery scan parameters",
      );
    }

    const lastKey = decodeJobCursor(cursor);

    const result = await this.execute(
      new ScanCommand({
        TableName: this.tableName,
        Limit: limit,
        ExclusiveStartKey: lastKey,
        ConsistentRead: true,
        ProjectionExpression: "#jobId",
        FilterExpression:
          "#status = :activating AND " +
          "#scheduleState = :enabled AND " +
          "#updatedAt <= :staleBefore AND " +
          "(attribute_not_exists(#recoveryToken) OR #recoveryLeaseUntil <= :now)",
        ExpressionAttributeNames: {
          "#jobId": "jobId",
          "#status": "status",
          "#scheduleState": "scheduleState",
          "#updatedAt": "updatedAt",
          "#recoveryToken": "activationRecoveryToken",
          "#recoveryLeaseUntil": "activationRecoveryLeaseUntil",
        },
        ExpressionAttributeValues: {
          ":activating": JOB_STATUS.ACTIVATING,
          ":enabled": "ENABLED",
          ":staleBefore": staleBefore,
          ":now": now,
        },
      }),
    );

    if (
      !Number.isSafeInteger(result.ScannedCount) ||
      result.ScannedCount < 0 ||
      result.ScannedCount > limit
    ) {
      throw new AppError(
        ERROR_CODE.DATABASE_ERROR,
        "Activation recovery scan count could not be confirmed",
      );
    }

    return {
      items: result.Items ?? [],
      scannedCount: result.ScannedCount,
      nextCursor: encodeCursor(result.LastEvaluatedKey),
    };
  }

  async claimActivationRecovery({ jobId, expectedVersion, token, now, staleBefore, leaseUntil }) {
    validateRecoveryRequest({ jobId, expectedVersion, token, now });

    if (
      !isIsoTimestamp(staleBefore) ||
      !isIsoTimestamp(leaseUntil) ||
      staleBefore > now ||
      leaseUntil <= now
    ) {
      throw new AppError(ERROR_CODE.VALIDATION_ERROR, "Invalid activation recovery window");
    }

    const result = await this.execute(
      new UpdateCommand({
        TableName: this.tableName,
        Key: { jobId },
        UpdateExpression:
          "SET #version = :nextVersion, #updatedAt = :now, " +
          "#recoveryToken = :token, #recoveryLeaseUntil = :leaseUntil",
        ConditionExpression:
          "attribute_exists(jobId) AND " +
          "#version = :expectedVersion AND " +
          "#status = :activating AND " +
          "#scheduleState = :enabled AND " +
          "#updatedAt <= :staleBefore AND " +
          "(attribute_not_exists(#recoveryToken) OR #recoveryLeaseUntil <= :now)",
        ExpressionAttributeNames: {
          "#version": "version",
          "#updatedAt": "updatedAt",
          "#status": "status",
          "#scheduleState": "scheduleState",
          "#recoveryToken": "activationRecoveryToken",
          "#recoveryLeaseUntil": "activationRecoveryLeaseUntil",
        },
        ExpressionAttributeValues: {
          ":expectedVersion": expectedVersion,
          ":nextVersion": expectedVersion + 1,
          ":activating": JOB_STATUS.ACTIVATING,
          ":enabled": "ENABLED",
          ":staleBefore": staleBefore,
          ":now": now,
          ":token": token,
          ":leaseUntil": leaseUntil,
        },
        ReturnValues: "ALL_NEW",
      }),
      ERROR_CODE.VERSION_CONFLICT,
    );

    if (!result.Attributes) {
      throw new AppError(ERROR_CODE.DATABASE_ERROR, "Recovery claim could not be confirmed");
    }

    return result.Attributes;
  }

  async completeActivationRecovery({ jobId, expectedVersion, token, now }) {
    validateRecoveryRequest({ jobId, expectedVersion, token, now });

    const result = await this.execute(
      new UpdateCommand({
        TableName: this.tableName,
        Key: { jobId },
        UpdateExpression:
          "SET #status = :active, #scheduleState = :enabled, " +
          "#version = :nextVersion, #updatedAt = :now " +
          "REMOVE #recoveryToken, #recoveryLeaseUntil",
        ConditionExpression:
          "attribute_exists(jobId) AND " +
          "#version = :expectedVersion AND " +
          "#status = :activating AND " +
          "#scheduleState = :enabled AND " +
          "#recoveryToken = :token AND " +
          "#recoveryLeaseUntil > :now",
        ExpressionAttributeNames: {
          "#version": "version",
          "#updatedAt": "updatedAt",
          "#status": "status",
          "#scheduleState": "scheduleState",
          "#recoveryToken": "activationRecoveryToken",
          "#recoveryLeaseUntil": "activationRecoveryLeaseUntil",
        },
        ExpressionAttributeValues: {
          ":expectedVersion": expectedVersion,
          ":nextVersion": expectedVersion + 1,
          ":activating": JOB_STATUS.ACTIVATING,
          ":active": JOB_STATUS.ACTIVE,
          ":enabled": "ENABLED",
          ":now": now,
          ":token": token,
        },
        ReturnValues: "ALL_NEW",
      }),
      ERROR_CODE.VERSION_CONFLICT,
    );

    if (!result.Attributes) {
      throw new AppError(
        ERROR_CODE.DATABASE_ERROR,
        "Activation recovery completion could not be confirmed",
      );
    }

    return result.Attributes;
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
