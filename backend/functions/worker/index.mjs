import { randomUUID } from "node:crypto";

import { DynamoDBClient } from "@aws-sdk/client-dynamodb";

import { DynamoDBDocumentClient, PutCommand } from "@aws-sdk/lib-dynamodb";

import {
  SQSClient,
  GetQueueUrlCommand,
  SendMessageCommand,
} from "@aws-sdk/client-sqs";

const dynamodb = DynamoDBDocumentClient.from(new DynamoDBClient({}));

const sqs = new SQSClient({});

const EXECUTIONS_TABLE = process.env.EXECUTIONS_TABLE;
const DEMO_API_URL = process.env.DEMO_API_URL;
const DLQ_NAME = process.env.DLQ_NAME;

const MAX_ATTEMPTS = 3;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export const handler = async (event) => {
  const jobId = event.jobId;
  const path = event.path ?? "/health";

  if (!jobId) {
    throw new Error("jobId is required");
  }

  if (!["/health", "/error"].includes(path)) {
    throw new Error("Endpoint is not allowed");
  }

  const executionId = randomUUID();
  const startedAt = new Date().toISOString();
  const startTime = Date.now();

  const executionKey = `${startedAt}#${executionId}`;

  const endpoint = new URL(path, DEMO_API_URL).href;

  let status = "FAILED";
  let statusCode = null;
  let responseBody = null;
  let errorMessage = null;
  let attempts = 0;

  console.log("Starting execution", {
    jobId,
    executionId,
    endpoint,
  });

  for (let attempt = 1; attempt <= MAX_ATTEMPTS; attempt++) {
    attempts = attempt;
    statusCode = null;
    responseBody = null;

    try {
      const response = await fetch(endpoint, {
        method: "GET",
        redirect: "error",
        signal: AbortSignal.timeout(5000),
      });

      statusCode = response.status;
      responseBody = await response.text();

      console.log("HTTP response", {
        attempt,
        statusCode,
      });

      if (response.ok) {
        status = "SUCCESS";
        errorMessage = null;
        break;
      }

      errorMessage = `HTTP ${statusCode}`;

      const retryable = statusCode === 429 || statusCode >= 500;

      if (!retryable) {
        break;
      }
    } catch (error) {
      errorMessage = error.message;

      console.error("Request failed", {
        attempt,
        errorMessage,
      });
    }

    if (attempt < MAX_ATTEMPTS) {
      await sleep(1000 * 2 ** (attempt - 1));
    }
  }

  const finishedAt = new Date().toISOString();

  const execution = {
    jobId,
    executionKey,
    executionId,
    endpoint,
    method: "GET",
    status,
    statusCode,
    responseBody,
    errorMessage,
    attempts,
    retryCount: attempts - 1,
    startedAt,
    finishedAt,
    durationMs: Date.now() - startTime,
  };

  await dynamodb.send(
    new PutCommand({
      TableName: EXECUTIONS_TABLE,
      Item: execution,
    }),
  );

  console.log("Execution saved", execution);

  if (status === "FAILED") {
    const queue = await sqs.send(
      new GetQueueUrlCommand({
        QueueName: DLQ_NAME,
      }),
    );

    await sqs.send(
      new SendMessageCommand({
        QueueUrl: queue.QueueUrl,
        MessageBody: JSON.stringify(execution),
      }),
    );

    console.log("Failed execution sent to DLQ");
  }

  return execution;
};
