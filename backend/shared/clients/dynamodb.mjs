import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import { DynamoDBDocumentClient } from "@aws-sdk/lib-dynamodb";

import { loadConfig } from "../config/env.mjs";

export function createDynamoDBClient(config = loadConfig()) {
  const client = new DynamoDBClient({
    region: config.region,
  });

  return DynamoDBDocumentClient.from(client, {
    marshallOptions: {
      removeUndefinedValues: true,
    },
  });
}
