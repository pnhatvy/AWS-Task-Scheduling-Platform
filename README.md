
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
| Job Management API | Local implementation completed |
| Dynamic Schedule Management | Local implementation completed |
| Worker Upgrade | Local implementation completed |
| Execution History API | Local implementation completed |
| UI/UX Design | Pending |
| React Frontend | Pending |
| System Integration | Pending |
| Integration Testing | Pending |

The Job Management API, Dynamic Schedule Management and Worker Upgrade
have been implemented and tested locally.

Scheduler Service uses AWS SDK v3 to create, update and delete
EventBridge schedules. Schedules remain DISABLED until AWS integration
and schedule activation are completed.

Job finalization recovery is implemented. Automatic state
reconciliation and AWS integration testing remain pending.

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
| Unit Test Files | 40/40 passed |
| Unit Tests | 676/676 passed |
| ESLint | Passed |
| Prettier | Passed |
| Lambda Build | 4/4 successful |

### Implemented Job Management Routes

| Method | Endpoint |
|---|---|
| POST | /api/v1/jobs |
| GET | /api/v1/jobs |
| GET | /api/v1/jobs/{jobId} |
| PATCH | /api/v1/jobs/{jobId} |
| DELETE | /api/v1/jobs/{jobId} |

### Current Limitations

- Dynamic schedules remain DISABLED pending AWS system integration.
- Job Management API has not been deployed to AWS.
- Active job quota checking is not atomic.
- Cron validation is preliminary.
- Full state reconciliation is pending.
- Worker execution claims are implemented locally; exactly-once HTTP
  execution and automatic reconciliation are not guaranteed.
- Authentication and CORS are pending.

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

The upgraded Worker has not yet been deployed or verified on AWS.
Execution History API is implemented and tested locally.
AWS deployment, schedule activation, authentication and CORS remain pending. See docs/architecture/system-architecture.md for the Worker flow.
