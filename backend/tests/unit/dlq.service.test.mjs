import { beforeEach, describe, expect, it, vi } from "vitest";

import { GetQueueUrlCommand, SendMessageCommand } from "@aws-sdk/client-sqs";

import { DlqService } from "../../shared/services/dlq.service.mjs";

import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

const config = {
  region: "us-east-1",
  dlqName: "task-scheduling-dlq",
};

const queueUrl = "https://sqs.us-east-1.amazonaws.com/123456789012/task-scheduling-dlq";

const scheduledAt = "2026-12-17T07:00:00.000Z";
const executionId = "a".repeat(64);

const failedExecution = {
  jobId: "550e8400-e29b-41d4-a716-446655440000",
  executionId,
  executionKey: `${scheduledAt}#${executionId}`,
  scheduledAt,
  finishedAt: "2026-12-17T07:00:04.000Z",
  status: "FAILED",
  httpStatusCode: 500,
  attemptCount: 3,
  errorCode: "RETRY_EXHAUSTED",
};

describe("DlqService", () => {
  let client;
  let service;

  beforeEach(() => {
    client = {
      send: vi.fn().mockImplementation(async (command) => {
        if (command instanceof GetQueueUrlCommand) {
          return {
            QueueUrl: queueUrl,
          };
        }

        if (command instanceof SendMessageCommand) {
          return {
            MessageId: "message-001",
          };
        }

        throw new Error("Unexpected command");
      }),
    };

    service = new DlqService({
      config,
      client,
    });
  });

  describe("Queue URL resolution", () => {
    it("resolves the configured queue name", async () => {
      await service.resolveQueueUrl();

      const command = client.send.mock.calls[0][0];

      expect(command).toBeInstanceOf(GetQueueUrlCommand);

      expect(command.input.QueueName).toBe(config.dlqName);
    });

    it("returns the queue URL", async () => {
      await expect(service.resolveQueueUrl()).resolves.toBe(queueUrl);
    });

    it("caches the queue URL", async () => {
      await service.resolveQueueUrl();
      await service.resolveQueueUrl();

      expect(client.send).toHaveBeenCalledOnce();
    });

    it("rejects a missing queue URL", async () => {
      client.send.mockResolvedValueOnce({});

      await expect(service.resolveQueueUrl()).rejects.toMatchObject({
        code: ERROR_CODE.SERVICE_UNAVAILABLE,
      });
    });
  });

  describe("Message construction", () => {
    it("builds a versioned worker message", () => {
      expect(service.buildMessage(failedExecution)).toEqual({
        schemaVersion: 1,
        source: "WORKER",
        jobId: failedExecution.jobId,
        executionKey: failedExecution.executionKey,
        executionId,
        status: "FAILED",
        scheduledAt,
        httpStatusCode: 500,
        attemptCount: 3,
        errorCode: "RETRY_EXHAUSTED",
        failedAt: failedExecution.finishedAt,
      });
    });

    it("does not include sensitive execution data", () => {
      const message = service.buildMessage({
        ...failedExecution,
        requestBody: "private-request",
        responseBody: "private-response",
        errorMessage: "private-error",
        stack: "private-stack",
      });

      expect(JSON.stringify(message)).not.toContain("private-");
    });

    it("supports failures without HTTP status", () => {
      const message = service.buildMessage({
        ...failedExecution,
        httpStatusCode: undefined,
        errorCode: "HTTP_TIMEOUT",
      });

      expect(message.httpStatusCode).toBeNull();
    });

    it("supports failures before the first attempt", () => {
      const message = service.buildMessage({
        ...failedExecution,
        attemptCount: 0,
        httpStatusCode: null,
      });

      expect(message.attemptCount).toBe(0);
    });

    it.each(["SUCCESS", "RUNNING", "RETRYING"])("rejects execution status %s", (status) => {
      expect(() =>
        service.buildMessage({
          ...failedExecution,
          status,
        }),
      ).toThrow(
        expect.objectContaining({
          code: ERROR_CODE.VALIDATION_ERROR,
        }),
      );
    });

    it.each(["jobId", "executionKey", "executionId", "scheduledAt", "finishedAt", "errorCode"])(
      "rejects missing field %s",
      (field) => {
        expect(() =>
          service.buildMessage({
            ...failedExecution,
            [field]: undefined,
          }),
        ).toThrow(
          expect.objectContaining({
            code: ERROR_CODE.VALIDATION_ERROR,
          }),
        );
      },
    );

    it.each([-1, 4, 1.5])("rejects invalid attempt count %s", (attemptCount) => {
      expect(() =>
        service.buildMessage({
          ...failedExecution,
          attemptCount,
        }),
      ).toThrow(
        expect.objectContaining({
          code: ERROR_CODE.VALIDATION_ERROR,
        }),
      );
    });

    it.each([99, 600, "500"])("rejects invalid HTTP status %s", (httpStatusCode) => {
      expect(() =>
        service.buildMessage({
          ...failedExecution,
          httpStatusCode,
        }),
      ).toThrow(
        expect.objectContaining({
          code: ERROR_CODE.VALIDATION_ERROR,
        }),
      );
    });
  });

  describe("Message delivery", () => {
    it("sends a message to the resolved queue", async () => {
      await service.sendFailedExecution(failedExecution);

      const command = client.send.mock.calls[1][0];

      expect(command).toBeInstanceOf(SendMessageCommand);

      expect(command.input.QueueUrl).toBe(queueUrl);
    });

    it("serializes the message body", async () => {
      await service.sendFailedExecution(failedExecution);

      const command = client.send.mock.calls[1][0];

      expect(JSON.parse(command.input.MessageBody)).toEqual(service.buildMessage(failedExecution));
    });

    it("sets message attributes", async () => {
      await service.sendFailedExecution(failedExecution);

      const command = client.send.mock.calls[1][0];

      expect(command.input.MessageAttributes).toEqual({
        Source: {
          DataType: "String",
          StringValue: "WORKER",
        },
        ErrorCode: {
          DataType: "String",
          StringValue: "RETRY_EXHAUSTED",
        },
      });
    });

    it("returns the SQS message identifier", async () => {
      await expect(service.sendFailedExecution(failedExecution)).resolves.toEqual({
        delivered: true,
        messageId: "message-001",
      });
    });

    it("does not contact AWS for invalid executions", async () => {
      await expect(
        service.sendFailedExecution({
          ...failedExecution,
          status: "SUCCESS",
        }),
      ).rejects.toMatchObject({
        code: ERROR_CODE.VALIDATION_ERROR,
      });

      expect(client.send).not.toHaveBeenCalled();
    });

    it("handles queue resolution failure", async () => {
      client.send.mockRejectedValueOnce(new Error("Queue unavailable"));

      await expect(service.sendFailedExecution(failedExecution)).rejects.toMatchObject({
        code: ERROR_CODE.SERVICE_UNAVAILABLE,
      });

      expect(client.send).toHaveBeenCalledOnce();
    });

    it("handles message delivery failure", async () => {
      client.send
        .mockResolvedValueOnce({
          QueueUrl: queueUrl,
        })
        .mockRejectedValueOnce(new Error("SQS unavailable"));

      await expect(service.sendFailedExecution(failedExecution)).rejects.toMatchObject({
        code: ERROR_CODE.SERVICE_UNAVAILABLE,
      });
    });

    it("rejects unconfirmed message delivery", async () => {
      client.send
        .mockResolvedValueOnce({
          QueueUrl: queueUrl,
        })
        .mockResolvedValueOnce({});

      await expect(service.sendFailedExecution(failedExecution)).rejects.toMatchObject({
        code: ERROR_CODE.SERVICE_UNAVAILABLE,
      });
    });
  });
});
