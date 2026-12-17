import { describe, expect, it, vi } from "vitest";

import { createHandler } from "../../functions/job-api/index.mjs";
import { JobService } from "../../shared/services/job.service.mjs";
import { JobLoaderService } from "../../shared/services/job-loader.service.mjs";
import { AppError } from "../../shared/utils/app-error.mjs";
import { ERROR_CODE } from "../../shared/constants/error-codes.mjs";

const jobId = "550e8400-e29b-41d4-a716-446655440000";

const config = {
  demoApiUrl: "https://example.com",
};

const initialJob = {
  jobId,
  version: 2,
  status: "ACTIVE",
  scheduleState: "DISABLED",
  scheduleArn: "arn:example:schedule",
  endpoint: "https://example.com/health",
  httpMethod: "GET",
  timeoutMs: 5000,
  retryPolicy: {
    maxRetries: 0,
    baseDelayMs: 1000,
  },
};

function createRepository() {
  let current = { ...initialJob };

  return {
    findById: vi.fn(async () => ({ ...current })),

    update: vi.fn(async (next, expectedVersion, expectedStatus) => {
      if (current.version !== expectedVersion || current.status !== expectedStatus) {
        throw new AppError(ERROR_CODE.VERSION_CONFLICT, "Job changed");
      }

      current = {
        ...next,
        version: expectedVersion + 1,
      };

      return { ...current };
    }),

    snapshot: () => ({ ...current }),
  };
}

function createEvent() {
  return {
    routeKey: "POST /api/v1/jobs/{jobId}/activate",
    pathParameters: { jobId },
    body: JSON.stringify({ version: 2 }),
  };
}

describe("Job activation local integration", () => {
  it("allows Worker to load the job during activation", async () => {
    const repository = createRepository();

    const loader = new JobLoaderService({
      config,
      repository,
    });

    const scheduler = {
      setScheduleState: vi.fn(async (job, state) => {
        expect(job.status).toBe("ACTIVATING");
        expect(state).toBe("ENABLED");

        // Mô phỏng Worker nhận event trước khi Job Service chốt ACTIVE.
        const workerJob = await loader.loadJob(jobId);
        expect(workerJob.jobId).toBe(jobId);

        return {
          scheduleArn: "arn:example:schedule",
        };
      }),
    };

    const service = new JobService({
      config,
      repository,
      scheduler,
    });

    const handler = createHandler(service, { enableActivation: true });
    const response = await handler(createEvent());

    expect(response.statusCode).toBe(200);

    const body = JSON.parse(response.body);

    expect(body.data).toMatchObject({
      jobId,
      version: 4,
      status: "ACTIVE",
      scheduleState: "ENABLED",
    });

    expect(repository.snapshot()).toMatchObject({
      version: 4,
      status: "ACTIVE",
      scheduleState: "ENABLED",
    });
  });

  it("leaves the job ACTIVATING when the Scheduler result is uncertain", async () => {
    const repository = createRepository();

    const scheduler = {
      setScheduleState: vi
        .fn()
        .mockRejectedValue(
          new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Scheduler result unavailable"),
        ),
    };

    const service = new JobService({
      config,
      repository,
      scheduler,
    });

    const handler = createHandler(service, { enableActivation: true });
    const log = vi.spyOn(console, "error").mockImplementation(() => {});

    try {
      const response = await handler(createEvent());

      expect(response.statusCode).toBe(503);
      expect(repository.snapshot()).toMatchObject({
        version: 3,
        status: "ACTIVATING",
        scheduleState: "ENABLED",
      });

      expect(repository.update).toHaveBeenCalledTimes(1);
      expect(scheduler.setScheduleState).toHaveBeenCalledTimes(1);
    } finally {
      log.mockRestore();
    }
  });
  it("does not send a second enable request while activation is in progress", async () => {
    const repository = createRepository();

    let releaseScheduler;
    let notifySchedulerEntered;

    const schedulerHeld = new Promise((resolve) => {
      releaseScheduler = resolve;
    });

    const schedulerEntered = new Promise((resolve) => {
      notifySchedulerEntered = resolve;
    });

    const scheduler = {
      setScheduleState: vi.fn(async () => {
        notifySchedulerEntered();

        // Giữ yêu cầu đầu đang chờ Scheduler.
        await schedulerHeld;

        return {
          scheduleArn: "arn:example:schedule",
        };
      }),
    };

    const service = new JobService({
      config,
      repository,
      scheduler,
    });

    const handler = createHandler(service, { enableActivation: true });

    const firstRequest = handler(createEvent());

    // Đợi yêu cầu đầu đã ghi ACTIVATING và bắt đầu gọi Scheduler.
    await schedulerEntered;

    let secondResponse;

    try {
      secondResponse = await handler(createEvent());

      expect(secondResponse.statusCode).toBe(409);
      expect(scheduler.setScheduleState).toHaveBeenCalledTimes(1);
      expect(repository.snapshot().status).toBe("ACTIVATING");
    } finally {
      // Luôn giải phóng yêu cầu đầu, kể cả khi assertion thất bại.
      releaseScheduler();
    }

    const firstResponse = await firstRequest;

    expect(firstResponse.statusCode).toBe(200);
    expect(repository.snapshot()).toMatchObject({
      version: 4,
      status: "ACTIVE",
      scheduleState: "ENABLED",
    });
  });
});
