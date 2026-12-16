export const JOB_STATUS = Object.freeze({
  CREATING: "CREATING",
  ACTIVE: "ACTIVE",
  UPDATING: "UPDATING",
  PAUSED: "PAUSED",
  DELETING: "DELETING",
  DELETED: "DELETED",
  ERROR: "ERROR",
});

export const EXECUTION_STATUS = Object.freeze({
  RUNNING: "RUNNING",
  RETRYING: "RETRYING",
  SUCCESS: "SUCCESS",
  FAILED: "FAILED",
});

export const HTTP_METHOD = Object.freeze({
  GET: "GET",
  POST: "POST",
});

export const SCHEDULE_STATE = Object.freeze({
  UNKNOWN: "UNKNOWN",
  DISABLED: "DISABLED",
  ENABLED: "ENABLED",
  DELETED: "DELETED",
});
