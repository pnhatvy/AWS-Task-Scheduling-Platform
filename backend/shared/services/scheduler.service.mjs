import {
  CreateScheduleCommand,
  UpdateScheduleCommand,
  DeleteScheduleCommand,
  GetScheduleCommand,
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

  async setScheduleState(job, state) {
    validateScheduleVersion(job);

    const input = buildScheduleInput(job, this.config, state);

    try {
      const result = await this.client.send(
        new UpdateScheduleCommand({
          ...input,
          ClientToken: `${job.jobId}-${job.version}-${state.toLowerCase()}`,
        }),
      );

      return {
        scheduleArn: result.ScheduleArn,
      };
    } catch (error) {
      throw mapSchedulerError(error, "update");
    }
  }

  async getSchedule(job) {
    const result = await this.getScheduleDetails(job);

    return {
      scheduleArn: result.Arn,
      state: result.State,
    };
  }

  async getScheduleDetails(job) {
    validateScheduleIdentity(job, this.config);

    try {
      return await this.client.send(
        new GetScheduleCommand({
          Name: job.scheduleName,
          GroupName: this.config.scheduleGroup,
        }),
      );
    } catch (error) {
      throw mapSchedulerError(error, "read");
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
