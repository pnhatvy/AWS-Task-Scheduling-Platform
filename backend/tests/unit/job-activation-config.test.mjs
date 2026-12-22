import { describe, expect, it, vi } from "vitest";

import { createRuntimeHandler } from "../../functions/job-api/index.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";
const activateRoute = "POST /api/v1/jobs/{jobId}/activate";
const inspectRoute = "GET /api/v1/jobs/{jobId}/activation";

function createEvent(routeKey, body) {
  return {
    routeKey,
    pathParameters: { jobId },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  };
}

function setup(env) {
  const service = {
    activateJob: vi.fn().mockResolvedValue({
      jobId,
      version: 4,
      status: "ACTIVE",
      scheduleState: "ENABLED",
    }),
    inspectActivation: vi.fn().mockResolvedValue({
      jobId,
      version: 3,
      jobStatus: "ACTIVATING",
      desiredScheduleState: "ENABLED",
      actualScheduleState: "DISABLED",
      arnMatches: true,
    }),
    getJob: vi.fn().mockResolvedValue({
      jobId,
      version: 2,
      status: "ACTIVE",
      scheduleState: "DISABLED",
    }),
  };

  return {
    service,
    handler: createRuntimeHandler(service, env),
  };
}

describe("Job API activation runtime configuration", () => {
  it.each([
    {
      label: "unset",
      env: {},
    },
    {
      label: "false",
      env: { ENABLE_JOB_ACTIVATION: "false" },
    },
    {
      label: "uppercase TRUE",
      env: { ENABLE_JOB_ACTIVATION: "TRUE" },
    },
    {
      label: "numeric string",
      env: { ENABLE_JOB_ACTIVATION: "1" },
    },
  ])("keeps both routes disabled when the flag is $label", async ({ env }) => {
    const { service, handler } = setup(env);

    const activateResponse = await handler(createEvent(activateRoute, { version: 2 }));
    const inspectResponse = await handler(createEvent(inspectRoute));

    expect(activateResponse.statusCode).toBe(404);
    expect(inspectResponse.statusCode).toBe(404);
    expect(service.activateJob).not.toHaveBeenCalled();
    expect(service.inspectActivation).not.toHaveBeenCalled();
  });

  it("enables activation when the flag is exactly true", async () => {
    const { service, handler } = setup({
      ENABLE_JOB_ACTIVATION: "true",
    });

    const response = await handler(createEvent(activateRoute, { version: 2 }));

    expect(response.statusCode).toBe(200);
    expect(service.activateJob).toHaveBeenCalledExactlyOnceWith(jobId, 2);
    expect(JSON.parse(response.body).data).toMatchObject({
      jobId,
      scheduleState: "ENABLED",
    });
  });

  it("enables inspection when the flag is exactly true", async () => {
    const { service, handler } = setup({
      ENABLE_JOB_ACTIVATION: "true",
    });

    const response = await handler(createEvent(inspectRoute));

    expect(response.statusCode).toBe(200);
    expect(service.inspectActivation).toHaveBeenCalledExactlyOnceWith(jobId);
    expect(JSON.parse(response.body).data).toMatchObject({
      jobStatus: "ACTIVATING",
      actualScheduleState: "DISABLED",
    });
  });

  it("keeps the existing job detail route available when activation is disabled", async () => {
    const { service, handler } = setup({});

    const response = await handler(createEvent("GET /api/v1/jobs/{jobId}"));

    expect(response.statusCode).toBe(200);
    expect(service.getJob).toHaveBeenCalledExactlyOnceWith(jobId);
    expect(JSON.parse(response.body).data.scheduleState).toBe("DISABLED");
  });
});
