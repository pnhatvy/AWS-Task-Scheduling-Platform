# Job Activation Recovery

## 1. Scope

This document describes the current local implementation of Job activation.

The activation route is experimental and has not yet been deployed or
verified end-to-end on AWS.

The activation route is disabled by default in the handler. Tests explicitly enable it to exercise the local implementation. This switch is not an authentication or authorization mechanism.

## 2. Activation states

| Job status | Stored scheduleState | Meaning |
|---|---|---|
| ACTIVE | DISABLED | Eligible for an activation request |
| ACTIVATING | ENABLED | Activation is in progress or requires investigation |
| ACTIVE | ENABLED | Activation was finalized by the application |

While a Job is ACTIVATING, the stored ENABLED value represents the intended
state. It is not proof that EventBridge Scheduler has applied the change.

## 3. Uncertain outcomes

A request to DynamoDB or EventBridge Scheduler can succeed even if its response
is lost. When the result cannot be confirmed, the application may leave the Job
in ACTIVATING.

The current implementation does not automatically reconcile stuck Jobs.

## 4. Inspection

The local Job Service includes a read-only inspection method that compares:

- Job ID, version and status in DynamoDB.
- Stored intended schedule state.
- Schedule state returned by EventBridge Scheduler.
- Schedule ARN when both stored and returned values are available.

This method does not update the Job or schedule.

A single Scheduler read is a point-in-time observation. It does not prove that
an earlier in-flight request cannot complete later.

## 5. Operational precautions

- Do not blindly retry activation, delete a schedule or rewrite Job state after
  an uncertain result.
- Check application logs, Job version and Scheduler state.
- Restrict access to any future inspection or recovery endpoint.
- Investigate pending or concurrent operations before deciding how to recover.
- Record any manual intervention and verify both services afterward.
- Keep the activation route unavailable externally until authentication,
  authorization and recovery procedures have been reviewed and tested.

Automatic reconciliation and a documented, tested recovery action remain
future work.

## 6. Current update limitation

Job updates are currently allowed only when the stored scheduleState is
DISABLED. Jobs with ENABLED, UNKNOWN or missing scheduleState are rejected.

The stored state is application metadata, not a live Scheduler read. Older
records without scheduleState require investigation before they can be updated.