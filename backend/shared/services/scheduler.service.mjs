import {
  CreateScheduleCommand,
  UpdateScheduleCommand,
  DeleteScheduleCommand,
} from "@aws-sdk/client-scheduler";

import { createSchedulerClient } from "../clients/scheduler.mjs";
import { loadConfig } from "../config/env.mjs";
import { buildScheduleInput } from "../utils/schedule-builder.mjs";

import { mapSchedulerError, isScheduleNotFound } from "../utils/scheduler-error.mjs";

import {
  validateScheduleIdentity,
  validateScheduleVersion,
} from "../validators/schedule-identity.validator.mjs";

export class SchedulerService {
  constructor({ config = loadConfig(), client = createSchedulerClient(config) } = {}) {
    this.config = config;
    this.client = client;
  }

  async createSchedule(job) {
    const input = buildScheduleInput(job, this.config);

    try {
      const result = await this.client.send(
        new CreateScheduleCommand({
          ...input,
          ClientToken: job.jobId,
        }),
      );

      return {
        scheduleArn: result.ScheduleArn,
      };
    } catch (error) {
      throw mapSchedulerError(error, "create");
    }
  }

  async updateSchedule(job) {
    validateScheduleVersion(job);

    const input = buildScheduleInput(job, this.config);

    try {
      const result = await this.client.send(
        new UpdateScheduleCommand({
          ...input,
          ClientToken: `${job.jobId}-${job.version}`,
        }),
      );

      return {
        scheduleArn: result.ScheduleArn,
      };
    } catch (error) {
      throw mapSchedulerError(error, "update");
    }
  }

  async deleteSchedule(job) {
    validateScheduleIdentity(job, this.config);

    try {
      await this.client.send(
        new DeleteScheduleCommand({
          Name: job.scheduleName,
          GroupName: this.config.scheduleGroup,
          ClientToken: `delete-${job.jobId}`,
        }),
      );
    } catch (error) {
      if (isScheduleNotFound(error)) {
        return;
      }

      throw mapSchedulerError(error, "delete");
    }
  }
}
