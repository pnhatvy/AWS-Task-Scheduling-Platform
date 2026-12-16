import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";

export class SchedulerService {
  async createSchedule() {
    throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Scheduler integration is not available");
  }

  async updateSchedule() {
    throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Scheduler integration is not available");
  }

  async deleteSchedule() {
    throw new AppError(ERROR_CODE.SERVICE_UNAVAILABLE, "Scheduler integration is not available");
  }
}
