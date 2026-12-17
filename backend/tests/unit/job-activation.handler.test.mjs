import { describe, expect, it, vi } from "vitest";

import { createHandler } from "../../functions/job-api/index.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";
import { AppError } from "../../shared/utils/app-error.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const routeKey = "POST /api/v1/jobs/{jobId}/activate";

function setup() {
  const service = {
    activateJob: vi.fn().mockResolvedValue({
      jobId,
      version: 4,
      status: "ACTIVE",
      scheduleState: "ENABLED",
    }),
  };

  return {
    service,
    handler: createHandler(service, { enableActivation: true }),
  };
}

function createEvent(body) {
  return {
    routeKey,
    pathParameters: { jobId },
    body: JSON.stringify(body),
  };
}

describe("Job activation handler", () => {
  it("passes the job ID and version to the service", async () => {
    const { service, handler } = setup();

    const response = await handler(createEvent({ version: 2 }));

    expect(response.statusCode).toBe(200);
    expect(service.activateJob).toHaveBeenCalledWith(jobId, 2);
    expect(JSON.parse(response.body).data.scheduleState).toBe("ENABLED");
  });

  it.each([{}, { version: 0 }, { version: "2" }, { version: 2, extra: true }])(
    "rejects invalid input",
    async (body) => {
      const { service, handler } = setup();

      const response = await handler(createEvent(body));

      expect(response.statusCode).toBe(400);
      expect(service.activateJob).not.toHaveBeenCalled();
    },
  );

  it("returns 400 when the job ID is missing", async () => {
    const { service, handler } = setup();

    const response = await handler({
      routeKey,
      body: JSON.stringify({ version: 2 }),
    });

    expect(response.statusCode).toBe(400);
    expect(service.activateJob).not.toHaveBeenCalled();
  });

  it("returns 409 for a version conflict", async () => {
    const { service, handler } = setup();

    service.activateJob.mockRejectedValue(
      new AppError(ERROR_CODE.VERSION_CONFLICT, "Job version does not match"),
    );

    const response = await handler(createEvent({ version: 1 }));

    expect(response.statusCode).toBe(409);
    expect(JSON.parse(response.body).error.code).toBe("VERSION_CONFLICT");
  });
  it("keeps activation disabled by default", async () => {
    const service = {
      activateJob: vi.fn(),
    };

    const handler = createHandler(service);
    const response = await handler(createEvent({ version: 2 }));

    expect(response.statusCode).toBe(404);
    expect(service.activateJob).not.toHaveBeenCalled();
  });
});
