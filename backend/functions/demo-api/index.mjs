import { setTimeout as sleep } from "node:timers/promises";

const MAX_BODY_BYTES = 16 * 1024;
const TIMEOUT_DELAY_MS = 12000;

function jsonResponse(statusCode, payload) {
  return {
    statusCode,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
    body: JSON.stringify(payload),
  };
}

export function createHandler({ clock = () => new Date().toISOString(), wait = sleep } = {}) {
  return async function handler(event = {}) {
    const method = event.requestContext?.http?.method ?? event.httpMethod ?? "GET";

    const path = event.rawPath ?? event.path ?? "/";

    const route = `${method} ${path}`;

    switch (route) {
      case "GET /health":
      case "GET /demo/health":
        return jsonResponse(200, {
          status: "OK",
          service: "task-scheduling-demo-api",
          timestamp: clock(),
        });

      case "GET /error":
      case "GET /demo/error":
        return jsonResponse(500, {
          status: "ERROR",
          message: "Simulated internal server error",
          timestamp: clock(),
        });

      case "GET /demo/unstable":
        return jsonResponse(503, {
          status: "UNAVAILABLE",
          message: "Simulated temporary service failure",
          timestamp: clock(),
        });

      case "GET /demo/timeout":
        await wait(TIMEOUT_DELAY_MS);

        return jsonResponse(200, {
          status: "OK",
          message: "Delayed response",
          delayMs: TIMEOUT_DELAY_MS,
          timestamp: clock(),
        });

      case "GET /demo/reports":
        return jsonResponse(200, {
          status: "OK",
          reports: [
            {
              reportId: "demo-report-001",
              reportType: "daily-summary",
              status: "COMPLETED",
            },
            {
              reportId: "demo-report-002",
              reportType: "weekly-summary",
              status: "COMPLETED",
            },
          ],
          timestamp: clock(),
        });

      case "POST /demo/reports": {
        const headers = Object.fromEntries(
          Object.entries(event.headers ?? {}).map(([key, value]) => [key.toLowerCase(), value]),
        );

        const idempotencyKey = headers["idempotency-key"];

        if (typeof idempotencyKey !== "string" || !/^[a-f0-9]{64}$/.test(idempotencyKey)) {
          return jsonResponse(400, {
            status: "ERROR",
            message: "Invalid idempotency key",
          });
        }

        const contentType = String(headers["content-type"] ?? "")
          .split(";")[0]
          .trim()
          .toLowerCase();

        if (contentType !== "application/json") {
          return jsonResponse(415, {
            status: "ERROR",
            message: "Unsupported content type",
          });
        }

        if (typeof event.body !== "string") {
          return jsonResponse(400, {
            status: "ERROR",
            message: "Request body is required",
          });
        }

        const rawBody = event.isBase64Encoded
          ? Buffer.from(event.body, "base64").toString("utf8")
          : event.body;

        if (Buffer.byteLength(rawBody, "utf8") > MAX_BODY_BYTES) {
          return jsonResponse(413, {
            status: "ERROR",
            message: "Request body is too large",
          });
        }

        let body;

        try {
          body = JSON.parse(rawBody);
        } catch {
          return jsonResponse(400, {
            status: "ERROR",
            message: "Invalid JSON body",
          });
        }

        if (body === null || typeof body !== "object" || Array.isArray(body)) {
          return jsonResponse(400, {
            status: "ERROR",
            message: "JSON object is required",
          });
        }

        return jsonResponse(200, {
          status: "OK",
          message: "Demo report request received",
          simulated: true,
          idempotencyKey,
          timestamp: clock(),
        });
      }

      default:
        return jsonResponse(404, {
          status: "ERROR",
          message: "Route not found",
        });
    }
  };
}

export const handler = createHandler();
