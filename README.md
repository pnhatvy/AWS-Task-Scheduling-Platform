
# AWS Task Scheduling Platform

A serverless Cron-as-a-Service platform built on AWS EventBridge Scheduler.

## 1. Project Overview

The project provides a centralized platform for scheduling HTTP requests, monitoring execution history, and retrying failed tasks using AWS serverless services.

## 2. Course Information

- University: HCMUTE
- Course: Cloud Computing
- Supervisor: Huỳnh Xuân Phụng
- Academic year: 2026–2027
- Group: Serverless

## 3. Core Features

- Create, edit and delete scheduled jobs.
- Configure Cron and Rate expressions.
- Dynamically manage EventBridge schedules.
- Execute scheduled HTTP requests.
- Track execution history.
- Retry failed tasks.
- Handle failures using SQS Dead Letter Queue.
- Monitor system activity using CloudWatch.

## 4. Technology Stack

| Component | Technology |
|---|---|
| Frontend | React, TypeScript, Vite |
| Backend | Node.js 22, JavaScript ESM, AWS SDK v3, Zod |
| Compute | AWS Lambda |
| Scheduling | Amazon EventBridge Scheduler |
| Database | Amazon DynamoDB |
| API | Amazon API Gateway |
| Message Queue | Amazon SQS |
| Monitoring | Amazon CloudWatch |
| Infrastructure as Code | PowerShell deployment scripts; AWS SAM planned |
| Version Control | Git, GitHub |

## 5. Project Structure

- `frontend/`: Web application.
- `backend/`: Backend services and Lambda functions.
- `infrastructure/`: AWS infrastructure configuration.
- `docs/`: Technical documentation and system design.
- `evidence/`: Weekly implementation evidence.
- `worklogs/`: Weekly work logs.
- `reports/`: Weekly progress reports.
- `tests/`: Automated and integration tests.
- `scripts/`: Deployment and cleanup scripts.

## 6. Development Roadmap

| Week | Objectives |
|---|---|
| Week 1 | Research, system design and AWS foundation |
| Week 2 | Core backend implementation |
| Week 3 | Integration, security and monitoring |
| Week 4 | Testing, cost optimization and final report |

## 7. AWS Constraints

- Deploy resources using AWS Learner Lab.
- Use us-east-1 or us-west-2.
- Use the existing LabRole.
- Only call team-owned HTTP endpoints.
- Tag resources with Project and Owner.
- Clean up resources after each working session.
- Monitor AWS resource usage and costs.

## 8. Current Status

### Environment Checkpoint - 2026-12-24

The listed Week 3 AWS project resources in us-east-1 were deleted
after testing. Post-cleanup verification recorded 9 passes and 0 failures.
The Learner Lab budget display showed Used $0 of $50 at the checkpoint;
this is not a reconciled final cost.

The implementation and test results below describe recorded milestones.
AWS resources must be recreated before further integration testing.
Update frontend configuration and verification-script parameters with
the newly created API and Cognito identifiers.

Cleanup evidence:
[Post-cleanup verification](evidence/week-3/84-Post-Cleanup-Verification.png).

### Week 1 - Completed

- Project initialization and research.
- System architecture and technical design.
- AWS foundation deployment.
- Lambda Worker proof of concept.
- Manual and scheduled execution testing.
- AWS resource cleanup for the Week 1 session.

### Week 2 - Recorded Milestone

The core backend, dynamic scheduling, Worker retry/DLQ handling and
Execution History API were implemented and tested in AWS Learner Lab.
Activation was tested through a temporary HTTP API using IAM authorization.

At the end of Week 2, the frontend had been partially tested with a local
mock API. Frontend integration, authentication, CORS and monitoring
continued in Week 3.

See [Week 2 Report](reports/week2-report.md) for the results recorded
at that milestone.

### Week 3 - Completed Milestone

| Area | Verified result |
|---|---|
| Authentication | Cognito sign-in and sign-out tested from the local frontend |
| Management API | HTTP API configured with JWT authorization and the openid scope |
| Authorization checks | Requests without a token or with an invalid token returned HTTP 401 |
| CORS | Allowed localhost origin tested; an untrusted origin received no Access-Control-Allow-Origin header |
| Job creation and listing | Tested from the frontend against AWS APIs |
| Job editing | Form loads current data; changes persist after reload |
| Version protection | A stale PATCH version returned HTTP 409 without changing stored data |
| Job activation | Tested from the frontend; actual Scheduler state verified as ENABLED |
| Scheduled execution | Successful execution verified across frontend, DynamoDB and Worker logs |
| Retry and DLQ delivery | HTTP 500 produced three attempts and RETRY_EXHAUSTED; Worker logs recorded dlqDelivery: DELIVERED |
| Job deletion | Confirmation, cancellation and deletion tested from the frontend; Scheduler and DynamoDB verified |
| Execution history | History remained accessible after deletion of the successful test Job |
| Log retention | Five project Lambda log groups configured for 30 days |
| Monitoring | Worker Errors and DLQ visible-message alarms configured; the DLQ alarm entered ALARM on an observed value of 2 |

The frontend integration was tested locally against AWS APIs at
http://localhost:5174. A hosted frontend deployment has not been verified.

Activation and inspection are disabled unless the Job API Lambda environment
sets ENABLE_JOB_ACTIVATION to exactly true. This setting was enabled and
verified during Week 3 testing.

The new failed execution was matched between the frontend, DynamoDB and
Worker logs. Direct retrieval of its matching SQS message remains unverified;
the queue inspection returned messages from earlier tests.

Test schedules explicitly deleted during these flows were verified absent.
Ending a Learner Lab session does not establish that all AWS resources have
been deleted.

### Commit References

| Commit | Contents |
|---|---|
| 2996866 | Cognito authentication, authenticated AWS API client and activation integration |
| 6c68ffc | Standardized weekly evidence paths and updated document references |
| 1d62b89 | Week 3 integration, security and monitoring evidence through image 70 |
| 46ccffd | Frontend Edit/Delete implementation and evidence images 71-76 |
| 1f58163 | Báo cáo tiến độ và worklog tuần 3 |
| 0d5d136 | Script verification AWS chỉ đọc và minh chứng 77 |

Week 3 evidence is stored in [evidence/week-3](evidence/week-3/).
Week 3 milestone documents are available:
[Week 3 Report](reports/week3-report.md) and
[Week 3 Worklog](worklogs/week3-worklog.md).

The recorded integration, security, monitoring and cleanup milestone
is complete. Remaining limitations are documented for Week 4 review.
The legacy deployment/cleanup scripts require updates before reuse.

Learner Lab was ended after cleanup verification on 2026-12-24:
[Session ended](evidence/week-3/85-Learner-Lab-Ended.png).

## 9. Backend Development

### Requirements

- Node.js 22.13+ or Node.js 24.
- npm.
- AWS CLI v2 for AWS deployment.

### Install Dependencies

    cd backend
    npm ci

### Quality Checks

    npm run format:check
    npm run lint
    npm test

### Build Lambda Functions

    npm run build

### Last Recorded Local Checks

These results were recorded during the Week 3 implementation.
They are not a new test run performed while updating this document.

| Metric | Result |
|---|---|
| Backend test files | 52/52 passed |
| Backend tests | 731/731 passed |
| Backend ESLint and Prettier | Passed |
| Backend Lambda build | 4/4 successful |
| Frontend lint, TypeScript check and build | Passed |
| Git diff whitespace checks | Passed |

Backend test evidence:
[evidence/week-3/37-Activation-Backend-Tests.png](evidence/week-3/37-Activation-Backend-Tests.png).

Frontend Edit/Delete was subsequently checked with lint and build,
then tested against AWS APIs. Its integration evidence is recorded
in images 71-76.

### Implemented Job Management Routes

| Method | Endpoint |
|---|---|
| POST | /api/v1/jobs |
| GET | /api/v1/jobs |
| GET | /api/v1/jobs/{jobId} |
| PATCH | /api/v1/jobs/{jobId} |
| DELETE | /api/v1/jobs/{jobId} |
| POST | /api/v1/jobs/{jobId}/activate |
| GET | /api/v1/jobs/{jobId}/activation |

Activation and inspection require ENABLE_JOB_ACTIVATION=true in the
Job API Lambda environment. Inspection is read-only and applies to
Jobs in ACTIVATING state.

### Implemented Execution History Routes

| Method | Endpoint |
|---|---|
| GET | /api/v1/jobs/{jobId}/executions |
| GET | /api/v1/jobs/{jobId}/executions/{executionKey} |

### Current Limitations

- Automatic recovery for Jobs stuck in ACTIVATING is not implemented.
- Active Job quota checking is not atomic.
- Cron validation is preliminary; Scheduler performs additional validation.
- Exactly-once HTTP execution is not guaranteed.
- A hosted frontend deployment has not been verified.
- Full regression coverage and updates to deployment/cleanup automation remain pending.
- Direct retrieval of the new Week 3 failed execution's matching SQS message
  remains unverified; Worker logs recorded confirmed DLQ delivery.
- CloudWatch alarms have no notification actions configured.
- The Worker Errors alarm was configured, but its transition on a new
  Lambda execution error has not been tested.

### Worker Upgrade - Week 2

<!-- task6-docs -->

The Worker validates Scheduler events, loads eligible Jobs, claims an
execution in DynamoDB, performs HTTP requests, and records execution results.
A failed execution can be sent to the application DLQ.

- GET retries selected transient failures; POST is attempted at most once.
- Duplicate execution claims are suppressed, but exactly-once HTTP execution
  is not guaranteed.
- Demo API provides deterministic test endpoints.

The following results were recorded at the Week 2 milestone:

- Worker integration/handler tests: 33 passed.
- Lambda handler import smoke tests: 3/3 passed.
- npm audit and npm audit --omit=dev: 0 reported vulnerabilities at that time.

Week 3 subsequently verified frontend integration, Cognito authentication,
CORS, scheduled success, HTTP retry, confirmed DLQ delivery and frontend
Edit/Delete against AWS.

See [System Architecture](docs/architecture/system-architecture.md)
for the documented Worker flow. Older documents may describe their
original milestone and should be read together with the Week 3 status above.

## 10. AWS Configuration Verification - Week 3

The read-only verification script checks the expected Week 3 configuration:

- Four Lambda functions and the Job API activation flag.
- DynamoDB table key schemas, DLQ identity and Scheduler group.
- Management HTTP API, CORS, stage, JWT authorizer and nine routes.
- Route targets and Lambda integrations.
- Five Lambda log groups with 30-day retention.
- Worker Errors and DLQ visible-message alarm configurations.

Run from the repository root with an active Learner Lab session and
valid AWS CLI credentials:

```powershell
& .\infrastructure\scripts\verify-week3.ps1
$LASTEXITCODE
```

Recorded result on 2026-12-24: 19 checks passed, 0 failed, exit code 0.
The AWS account identity is checked separately before resource verification.

Alarm states are informational: ALARM does not fail a configuration check
when the alarm configuration matches the expected values.

This script does not establish end-to-end execution success, message
delivery for a specific execution, resource tags, cost or completed cleanup.

Evidence:
[Week 3 configuration verification](evidence/week-3/77-Week3-Configuration-Verification.png).

The legacy foundation scripts target an earlier configuration.
Their deployment and verification logic still uses 7-day log retention,
and their resource coverage does not include all Week 3 resources.
They should be reviewed and updated before reuse against this environment.
