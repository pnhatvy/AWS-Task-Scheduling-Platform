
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
| Backend | Node.js, TypeScript |
| Compute | AWS Lambda |
| Scheduling | Amazon EventBridge Scheduler |
| Database | Amazon DynamoDB |
| API | Amazon API Gateway |
| Message Queue | Amazon SQS |
| Monitoring | Amazon CloudWatch |
| Infrastructure as Code | AWS SAM |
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

Week 1 — Project initialization and system design.
