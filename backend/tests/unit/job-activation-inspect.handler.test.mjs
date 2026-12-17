import { describe, expect, it, vi } from "vitest";

import { createHandler } from "../../functions/job-api/index.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const routeKey = "GET /api/v1/jobs/{jobId}/activation";

describe("Activation inspection handler", () => {
  it("keeps inspection unavailable by default", async () => {
    const service = {
      inspectActivation: vi.fn(),
    };

    const handler = createHandler(service);

    const response = await handler({
      routeKey,
      pathParameters: { jobId },
    });

    expect(response.statusCode).toBe(404);
    expect(service.inspectActivation).not.toHaveBeenCalled();
  });

  it("returns inspection data when explicitly enabled for testing", async () => {
    const service = {
      inspectActivation: vi.fn().mockResolvedValue({
        jobId,
        version: 3,
        jobStatus: "ACTIVATING",
        desiredScheduleState: "ENABLED",
        actualScheduleState: "DISABLED",
        arnMatches: true,
      }),
    };

    const handler = createHandler(service, { enableActivation: true });

    const response = await handler({
      routeKey,
      pathParameters: { jobId },
    });

    expect(response.statusCode).toBe(200);
    expect(service.inspectActivation).toHaveBeenCalledWith(jobId);
    expect(JSON.parse(response.body).data).toMatchObject({
      jobStatus: "ACTIVATING",
      actualScheduleState: "DISABLED",
    });
  });

  it("rejects a missing job ID when enabled for testing", async () => {
    const service = {
      inspectActivation: vi.fn(),
    };

    const handler = createHandler(service, { enableActivation: true });

    const response = await handler({ routeKey });

    expect(response.statusCode).toBe(400);
    expect(service.inspectActivation).not.toHaveBeenCalled();
  });
});
