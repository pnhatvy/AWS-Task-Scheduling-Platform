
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

### Week 1 - Completed

- Project initialization and research.
- System architecture and technical design.
- AWS foundation deployment.
- Lambda Worker proof of concept.
- Manual and scheduled execution testing.
- AWS resource cleanup.

### Week 2 - In Progress

| Component | Status |
|---|---|
| Project Audit | Completed |
| Backend Standardization | Completed |
| AWS Foundation Redeployment | Completed |
| Job Management API | Implemented; basic operations tested on AWS |
| Dynamic Schedule Management | Implemented; activation tested using temporary AWS resources |
| Worker Upgrade | Implemented; success, retry, DLQ and duplicate-event scenarios tested on AWS |
| Execution History API | Implemented; execution history tested on AWS |
| UI/UX Design | Design specification and frontend preview available |
| React Frontend | Main screens implemented; partially tested with a local mock API |
| System Integration | In progress; frontend is not yet connected to AWS APIs |
| Integration Testing | Component flows tested; complete end-to-end testing remains pending |

The Job API, Worker, Scheduler and Execution History components have been
tested on AWS Learner Lab. A temporary HTTP API using IAM authorization was
used to test job activation.

The main Lambda handler still disables the activation route by default.
Frontend integration with AWS, user authentication, CORS and automatic
recovery of interrupted activation remain pending.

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

### Latest Local Test Results

| Metric | Result |
|---|---|
| Backend test files | 51/51 passed |
| Backend tests | 724/724 passed |
| Backend ESLint and Prettier | Passed |
| Backend Lambda build | 4/4 successful |
| Frontend lint and build | Passed |

### Implemented Job Management Routes

| Method | Endpoint |
|---|---|
| POST | /api/v1/jobs |
| GET | /api/v1/jobs |
| GET | /api/v1/jobs/{jobId} |
| PATCH | /api/v1/jobs/{jobId} |
| DELETE | /api/v1/jobs/{jobId} |

### Current Limitations

- The main Job API handler keeps the activation route disabled by default.
- Automatic recovery for jobs stuck in `ACTIVATING` is not implemented.
- Frontend has been tested with a local mock API, not with AWS APIs.
- Authentication and CORS for frontend integration remain pending.
- Active job quota checking is not atomic.
- Cron validation is preliminary.
- Exactly-once HTTP execution is not guaranteed.
- Complete end-to-end testing and infrastructure updates remain pending.

### Worker Upgrade - Week 2
<!-- task6-docs -->

The Worker validates Scheduler events, loads eligible Jobs, claims an execution
in DynamoDB, performs HTTP requests, and records execution results. A failed
execution can be sent to the application DLQ.

- GET retries selected transient failures; POST is attempted at most once.
- Duplicate execution claims are suppressed, but exactly-once HTTP execution
  is not guaranteed.
- Demo API provides deterministic local test endpoints.
- Worker Integration/handler tests: 33 passed.
- Lambda handler import smoke tests: 3/3 passed.
- npm audit and npm audit --omit=dev: 0 reported vulnerabilities.

The upgraded Worker and Execution History Lambda have been tested on AWS.
Further frontend integration, authentication, CORS and complete end-to-end
testing remain pending. See docs/architecture/system-architecture.md for the
Worker flow.
