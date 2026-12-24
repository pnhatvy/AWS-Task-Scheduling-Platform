# Job Activation Recovery

## 1. Implementation and verification status

- Job activation was deployed and tested on AWS during Week 3.
- The Week 3 AWS environment was subsequently cleaned up.
- Automatic activation recovery has now been implemented locally.
- Recorded local validation: 59 test files and 881 tests passed;
  backend lint, formatting checks and all five Lambda builds passed.
- The recovery Lambda, GSI and periodic recovery schedule have not yet
  been deployed or tested on AWS.

Local test results do not establish end-to-end recovery on AWS.

## 2. Activation states

| Job status | Stored scheduleState | Meaning |
|---|---|---|
| ACTIVE | DISABLED | Eligible for activation |
| ACTIVATING | ENABLED | Activation is in progress or requires reconciliation |
| ACTIVE | ENABLED | Activation has been finalized |

While a Job is ACTIVATING, the stored ENABLED value represents the intended
state. It does not prove that EventBridge Scheduler has applied the change.

Activation can become uncertain when a DynamoDB or Scheduler operation succeeds
but its response is lost.

## 3. Components

| Component | Responsibility |
|---|---|
| JobRepository | Discover candidates, claim recovery and conditionally finalize the Job |
| SchedulerService.getScheduleDetails | Read the deployed schedule configuration |
| assertActivationRecoverySchedule | Compare the schedule with the configuration managed by the application |
| ActivationRecoveryService | Recover one eligible Job |
| ActivationRecoveryBatchService | Process candidates with pagination, item and time limits |
| activation-recovery Lambda | Validate the invocation, apply configuration and report results |

The existing inspection method remains read-only.

## 4. Candidate discovery

The intended GSI configuration is:

- Name: JobStatusUpdatedAtIndex, configurable through ACTIVATION_RECOVERY_INDEX.
- Partition key: status, String.
- Sort key: updatedAt, String.
- Projection: KEYS_ONLY.

Recovery queries ACTIVATING Jobs whose updatedAt is older than the configured
cutoff, in ascending updatedAt order.

GSI reads are eventually consistent. The recovery service reads the base-table
record again and checks eligibility before claiming recovery.

The batch uses Query, not the retained scanStaleActivations method.
The GSI must exist and be ready before automatic recovery is enabled.

## 5. Recovery ownership

A conditional DynamoDB update claims recovery only when:

- The Job still exists.
- Its status is ACTIVATING and intended scheduleState is ENABLED.
- Its version matches the observed version.
- Its updatedAt is older than the cutoff.
- No recovery token exists, or the previous lease has expired.

Claiming recovery increments version, updates updatedAt and stores:

- activationRecoveryToken
- activationRecoveryLeaseUntil

Finalization requires the claimed version, matching token and an unexpired
lease. It changes the Job to ACTIVE/ENABLED, increments version again and
removes the lease attributes.

Ownership is checked again before Scheduler mutation and finalization.

## 6. Schedule reconciliation

The validator checks the expected schedule ARN, name, group, expression,
timezone, flexible window, completion action and target configuration.

Target comparison includes Worker ARN, LabRole ARN, target input, Scheduler
retry policy and DLQ ARN. Equivalent JSON key ordering is accepted.

| Observed condition | Behaviour |
|---|---|
| Matching schedule already ENABLED | Finalize the Job conditionally |
| Matching schedule still DISABLED | Enable, read again, validate and then finalize |
| Missing or mismatched schedule | Fail without recreating or deleting the schedule |
| Unexpected start/end date or custom encryption key | Require investigation instead of overwriting |
| Job version or ownership changed | Stop with a conflict |
| AWS result cannot be confirmed | Preserve the uncertain state for later investigation/recovery |

If the final DynamoDB response is lost, the service reads the Job again.
Only the exact expected finalized version and state are accepted as success.

## 7. Runtime configuration

| Variable | Default |
|---|---|
| ENABLE_ACTIVATION_RECOVERY | false |
| ACTIVATION_RECOVERY_INDEX | JobStatusUpdatedAtIndex |
| ACTIVATION_RECOVERY_STALE_AFTER_MS | 300000 |
| ACTIVATION_RECOVERY_LEASE_MS | 120000 |
| ACTIVATION_RECOVERY_MIN_REMAINING_MS | 10000 |
| ACTIVATION_RECOVERY_RUN_BUDGET_MS | 50000 |
| ACTIVATION_RECOVERY_MAX_JOBS | 10 |
| ACTIVATION_RECOVERY_MAX_EVALUATED_ITEMS | 100 |
| ACTIVATION_RECOVERY_PAGE_SIZE | 10 |
| ACTIVATION_RECOVERY_MAX_PAGES | 20 |

The recovery Lambda must have a timeout of at most 60 seconds.
The default lease is 120 seconds.

The handler derives its processing deadline from the smaller of its configured
budget and the remaining Lambda time.

ENABLE_JOB_ACTIVATION controls the Job API activation/inspection routes.
ENABLE_ACTIVATION_RECOVERY independently controls the background recovery Lambda.

The backend does not automatically load .env.example.

## 8. Invocation

The planned periodic schedule will send:

```json
{
  "source": "task-scheduling.activation-recovery",
  "version": 1
}
```

An optional cursor supports explicit continuation.

Event validation is not authentication. AWS permissions must restrict invocation;
the recovery Lambda is not intended to be exposed as a public HTTP route.

## 9. Batch results

The batch reports counts, pagination state and a stop reason.

- COMPLETED: the candidate query was exhausted without recorded Job failures.
- COMPLETED_WITH_ERRORS: the query was exhausted but some Jobs failed.
- PARTIAL: processing stopped because of a Job, evaluated-item, page or time limit.
- DISABLED: the runtime enable flag is not true.

Skipped Jobs do not consume the mutation-attempt limit.
Failures and conflicts are counted conservatively because a mutation might
already have occurred.

If time expires inside a page, the returned cursor points to the page start
so unprocessed candidates are not skipped during explicit continuation.

A null cursor alone does not prove completion; queryComplete must also be checked.
Continuation cursors are returned/logged, not durably checkpointed by this code.

The handler logs the batch summary. Recorded Job failures cause the Lambda
invocation to fail; ordinary PARTIAL results remain distinguishable from completion.

## 10. Limits and AWS verification still required

- DynamoDB and Scheduler are not updated in one distributed transaction.
- This implementation does not promise exactly-once execution.
- GSI propagation and Scheduler observation can be delayed.
- Failed claims update Job timestamps; eligibility for a later attempt also
  depends on the stale threshold, not only lease expiry.
- Time checks guard the start of operations; they do not cancel an AWS request
  already in flight. The Lambda timeout must be verified during deployment.
- Missing schedules, invalid metadata and persistent configuration mismatches
  require operator investigation.
- Bounded processing does not guarantee immediate recovery of every candidate.

AWS verification must cover:

1. GSI definition and readiness.
2. Lambda configuration, permissions and periodic invocation.
3. Recovery of a stale Job with an already enabled schedule.
4. Recovery of a stale Job with a disabled schedule.
5. Duplicate/concurrent invocations and expired ownership.
6. Repeated execution after successful recovery.
7. Rejection of mismatched configuration.
8. Logs, final DynamoDB state and actual Scheduler state.

These checks remain pending until performed in the rebuilt AWS environment.
