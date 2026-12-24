import { isDeepStrictEqual } from "node:util";

import { JOB_STATUS, SCHEDULE_STATE } from "../constants/job-status.mjs";
import { ERROR_CODE } from "../constants/error-codes.mjs";
import { AppError } from "../utils/app-error.mjs";
import { buildScheduleInput } from "../utils/schedule-builder.mjs";

function rejectRecovery() {
  throw new AppError(
    ERROR_CODE.INVALID_JOB_STATE,
    "Schedule does not match activation recovery configuration",
  );
}

export function assertActivationRecoverySchedule(job, actual, config) {
  if (job?.status !== JOB_STATUS.ACTIVATING || job.scheduleState !== SCHEDULE_STATE.ENABLED) {
    rejectRecovery();
  }

  const expected = buildScheduleInput(job, config, SCHEDULE_STATE.ENABLED);
  const accountId = config.workerArn.split(":")[4];
  const expectedArn =
    `arn:aws:scheduler:${config.region}:${accountId}:schedule/` +
    `${expected.GroupName}/${expected.Name}`;

  if (
    !actual ||
    job.scheduleArn !== expectedArn ||
    actual.Arn !== expectedArn ||
    actual.Name !== expected.Name ||
    actual.GroupName !== expected.GroupName ||
    ![SCHEDULE_STATE.ENABLED, SCHEDULE_STATE.DISABLED].includes(actual.State) ||
    actual.ScheduleExpression !== expected.ScheduleExpression ||
    actual.ScheduleExpressionTimezone !== expected.ScheduleExpressionTimezone ||
    actual.ActionAfterCompletion !== expected.ActionAfterCompletion ||
    !isDeepStrictEqual(actual.FlexibleTimeWindow, expected.FlexibleTimeWindow)
  ) {
    rejectRecovery();
  }

  // The application does not currently manage these optional settings.
  // Do not overwrite an externally modified schedule during recovery.
  if (actual.StartDate || actual.EndDate || actual.KmsKeyArn) {
    rejectRecovery();
  }

  let actualInput;

  try {
    actualInput = JSON.parse(actual.Target?.Input);
  } catch {
    rejectRecovery();
  }

  const actualTarget = {
    ...actual.Target,
    Input: actualInput,
  };

  const expectedTarget = {
    ...expected.Target,
    Input: JSON.parse(expected.Target.Input),
  };

  if (!isDeepStrictEqual(actualTarget, expectedTarget)) {
    rejectRecovery();
  }

  return {
    scheduleArn: actual.Arn,
    state: actual.State,
  };
}
