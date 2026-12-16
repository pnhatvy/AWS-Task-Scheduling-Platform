import { describe, expect, it } from "vitest";
import { DynamoDBDocumentClient } from "@aws-sdk/lib-dynamodb";

import { createDynamoDBClient } from "../../shared/clients/dynamodb.mjs";

describe("DynamoDB Client", () => {
  it("creates a DynamoDB Document Client", () => {
    const client = createDynamoDBClient({
      region: "us-east-1",
    });

    expect(client).toBeInstanceOf(DynamoDBDocumentClient);

    client.destroy();
  });
});
