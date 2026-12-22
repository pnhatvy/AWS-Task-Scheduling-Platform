
# AWS Resources Configuration

## 1. Môi trường triển khai

- Project: AWS Task Scheduling Platform
- Environment: Development
- AWS Environment: AWS Academy Learner Lab
- Region: us-east-1 (N. Virginia)
- IAM Execution Role: LabRole
- Deployment method: AWS Management Console

## 2. Danh sách tài nguyên AWS

| Service | Resource name | Mục đích |
|---|---|---|
| DynamoDB | TaskSchedulingJobs | Lưu thông tin công việc |
| DynamoDB | TaskSchedulingExecutions | Lưu lịch sử thực thi |
| SQS | task-scheduling-dlq | Lưu thông tin thực thi thất bại |
| Lambda | task-scheduling-demo-api | Cung cấp API kiểm thử |
| Lambda | task-scheduling-worker | Thực thi công việc theo lịch |
| API Gateway | task-scheduling-http-api | Cung cấp HTTP endpoints |
| EventBridge Scheduler | task-scheduling-group | Quản lý nhóm lịch |
| EventBridge Scheduler | task-scheduling-test | Kiểm thử thực thi tự động |
| IAM | LabRole | Cấp quyền thực thi |
| CloudWatch | /aws/lambda/task-scheduling-worker | Giám sát và lưu nhật ký |

## 3. Amazon DynamoDB

### TaskSchedulingJobs

- Partition key: jobId (String).
- Chức năng: lưu thông tin cấu hình của các công việc.

### TaskSchedulingExecutions

- Partition key: jobId (String).
- Sort key: executionKey (String).
- Chức năng: lưu lịch sử thực thi, trạng thái, HTTP status code, số lần retry và thời gian xử lý.

## 4. Amazon SQS

- Queue name: task-scheduling-dlq.
- Queue type: Standard.
- Chức năng: tiếp nhận thông tin công việc thất bại sau khi hết số lần retry.

Kết quả kiểm thử xác nhận queue đã nhận được message của test-job-002 sau 3 lần gọi HTTP thất bại.

## 5. AWS Lambda

### Demo API

- Function name: task-scheduling-demo-api.
- Source code: backend/functions/demo-api/index.mjs
- Chức năng: cung cấp các phản hồi HTTP phục vụ kiểm thử.

| Endpoint | Method | Expected status |
|---|---|---|
| /health | GET | 200 |
| /error | GET | 500 |

### Worker

- Function name: task-scheduling-worker.
- Runtime: Node.js 22.x.
- Memory: 128 MB.
- Timeout: 30 seconds.
- Ephemeral storage: 512 MB.
- Execution role: LabRole.
- Source code: backend/functions/worker/index.mjs

### Environment variables

| Key | Value |
|---|---|
| DEMO_API_URL | Invoke URL của API Gateway |
| DLQ_NAME | task-scheduling-dlq |
| EXECUTIONS_TABLE | TaskSchedulingExecutions |
| JOBS_TABLE | TaskSchedulingJobs |

DEMO_API_URL phải được cập nhật theo Invoke URL thực tế khi tái triển khai API Gateway.

## 6. Amazon API Gateway

- API name: task-scheduling-http-api.
- API type: HTTP API.
- IP address type: IPv4.
- Integration: task-scheduling-demo-api.
- Payload format version: 2.0.
- Stage: $default.
- Auto-deploy: Enabled.

### Routes

| Method | Route | Integration |
|---|---|---|
| GET | /health | task-scheduling-demo-api |
| GET | /error | task-scheduling-demo-api |

## 7. Amazon EventBridge Scheduler

- Schedule group: task-scheduling-group.
- Schedule name: task-scheduling-test.
- Schedule type: One-time schedule.
- Scheduled time: 2026-12-11 13:17:00.
- Time zone: Asia/Saigon (UTC+07:00).
- Flexible time window: Off.
- Target: task-scheduling-worker.
- Execution role: LabRole.
- Action after completion: NONE.

### Target payload

```json
{
  "jobId": "test-job-001"
}
```

Schedule này được sử dụng để kiểm thử khả năng tự động kích hoạt Lambda Worker.

## 8. Amazon CloudWatch

- Log group: /aws/lambda/task-scheduling-worker.
- Log class: Standard.

Các thông tin được ghi nhận:

- Thời điểm bắt đầu thực thi.
- Job ID và Execution ID.
- HTTP status code.
- Số lần gọi HTTP.
- Kết quả lưu lịch sử vào DynamoDB.
- Kết quả gửi thông tin thất bại vào SQS.
- Thời gian xử lý và bộ nhớ sử dụng.

### Log Retention

| Log group | Retention |
|---|---|
| /aws/lambda/task-scheduling-worker | 7 days |
| /aws/lambda/task-scheduling-demo-api | 7 days |


## Cost Optimization and Resource Cleanup

### Cost Summary

- AWS Region: us-east-1.
- Learner Lab budget: $50.
- Displayed usage at the time of verification: $0.
- CloudWatch log retention before cleanup: 7 days.
- Billing information may be updated with a delay.

### Resource Cleanup

Cleanup date: December 11, 2026.

| Resource | Status |
|---|---|
| EventBridge Test Schedule | Deleted |
| EventBridge Schedule Group | Deleted |
| API Gateway HTTP API | Deleted |
| Lambda Worker | Deleted |
| Lambda Demo API | Deleted |
| SQS Dead Letter Queue | Deleted |
| DynamoDB Jobs Table | Deleted |
| DynamoDB Executions Table | Deleted |
| CloudWatch Worker Log Group | Deleted |
| CloudWatch Demo API Log Group | Deleted |
| LabRole | Preserved |
| AWS Academy System Resources | Preserved |

Source code, deployment documentation, test fixtures,
execution history and screenshots have been preserved
for future deployment.

The project resources were removed after completing
Week 1 testing to minimize unnecessary AWS costs.

### Redeployment Notes

- Follow infrastructure/deployment-guide.md.
- Update DEMO_API_URL after recreating API Gateway.
- Reconfigure CloudWatch log retention.
- Reuse the existing LabRole.
- Do not create additional IAM roles or users.


## 9. Resource Tagging

Quy ước tagging của dự án:

| Key | Value |
|---|---|
| Project | AWS-Task-Scheduling-Platform |
| Owner | 24110392 |
| Environment | Development |
| Week | 1 |

Việc gắn tag cho API Gateway thông qua AWS CLI gặp lỗi AccessDeniedException do quyền của phiên CLI không cho phép thực hiện thao tác apigateway:PATCH.

Không thay đổi IAM policy hoặc tạo IAM Role mới để vượt qua giới hạn của AWS Academy Learner Lab.

## 10. Kết quả kiểm thử

| Test case | Expected result | Actual result | Result |
|---|---|---|---|
| Demo API Health | HTTP 200 | HTTP 200 | PASSED |
| Demo API Error | HTTP 500 | HTTP 500 | PASSED |
| Worker Success | SUCCESS | SUCCESS | PASSED |
| Worker Failure | FAILED | FAILED | PASSED |
| HTTP Retry | 2 retries | 2 retries | PASSED |
| DynamoDB Logging | Lưu lịch sử | Đã lưu | PASSED |
| SQS DLQ | Nhận message lỗi | Đã nhận | PASSED |
| CloudWatch Logging | Có nhật ký | Đã ghi nhận | PASSED |
| Scheduled Execution | Tự động thực thi | Đã thực thi | PASSED |

### Kết quả thực thi

| Job ID | Trigger | Status | HTTP | Attempts | Retry |
|---|---|---|---|---|---|
| test-job-001 | Manual | SUCCESS | 200 | 1 | 0 |
| test-job-002 | Manual | FAILED | 500 | 3 | 2 |
| test-job-001 | Scheduler | SUCCESS | 200 | 1 | 0 |

### Kết quả thực thi tự động

- Scheduled time: 13:17:00 (UTC+7).
- Actual execution time: 13:17:23 (UTC+7).
- Execution delay: khoảng 23 giây.
- HTTP status code: 200.
- Lambda duration: 2091.85 ms.
- Memory allocation: 128 MB.
- Maximum memory used: 104 MB.
- Execution history: Successfully saved.

## 11. Giới hạn hiện tại

- Tài nguyên được triển khai thủ công trên AWS Console.
- Chưa hoàn thiện Infrastructure as Code.
- Chưa triển khai API quản lý công việc hoàn chỉnh.
- Chưa tích hợp giao diện người dùng.
- Chưa kiểm thử riêng trường hợp Scheduler không thể chuyển sự kiện đến Lambda.
- Chưa thực hiện kiểm thử tải và khả năng mở rộng.

## 12. Kết luận

Các thành phần AWS Foundation đã được triển khai và kiểm thử các chức năng cơ bản. Hệ thống có khả năng thực thi công việc theo lịch, gọi HTTP API, xử lý retry, lưu lịch sử thực thi, chuyển thông tin thất bại vào SQS và ghi nhật ký CloudWatch.

Kết quả là cơ sở để tiếp tục phát triển các chức năng quản lý công việc trong tuần 2.


---

# Week 2 — AWS Foundation Redeployment

## 13. Môi trường tái triển khai

- Deployment date: December 16, 2026.
- AWS Environment: AWS Academy Learner Lab.
- Region: us-east-1 (N. Virginia).
- IAM Execution Role: LabRole.
- Deployment method: AWS CLI v2.
- Automation language: PowerShell.
- Local Node.js version: 24.20.0.
- Lambda runtime: Node.js 22.x.
- Package manager: npm.
- Lambda bundler: esbuild.

Tài nguyên AWS được tái triển khai thông qua AWS CLI
trên môi trường phát triển Windows.

AWS Management Console được sử dụng để xác minh
cấu hình, kiểm tra kết quả và thu thập minh chứng.

## 14. Cấu hình tài nguyên tuần 2

| Service | Resource | Configuration |
|---|---|---|
| DynamoDB | TaskSchedulingJobs | On-demand |
| DynamoDB | TaskSchedulingExecutions | On-demand |
| SQS | task-scheduling-dlq | Standard |
| Lambda | task-scheduling-demo-api | Node.js 22.x, 128 MB, 15s |
| Lambda | task-scheduling-worker | Node.js 22.x, 128 MB, 60s |
| API Gateway | task-scheduling-http-api | HTTP API |
| EventBridge | task-scheduling-group | Schedule Group |
| EventBridge | task-scheduling-test-week2 | One-time Schedule |
| CloudWatch | /aws/lambda/task-scheduling-demo-api | Retention 7 days |
| CloudWatch | /aws/lambda/task-scheduling-worker | Retention 7 days |
| IAM | LabRole | Existing execution role |

### 14.1. DynamoDB

Cấu trúc khóa được giữ nguyên so với tuần 1.

| Table | Partition key | Sort key | Billing mode |
|---|---|---|---|
| TaskSchedulingJobs | jobId (String) | None | PAY_PER_REQUEST |
| TaskSchedulingExecutions | jobId (String) | executionKey (String) | PAY_PER_REQUEST |

### 14.2. SQS Dead Letter Queue

| Configuration | Value |
|---|---|
| Queue type | Standard |
| Visibility timeout | 30 seconds |
| Message retention | 4 days |
| Delivery delay | 0 seconds |
| Receive message wait time | 0 seconds |
| Encryption | SSE-SQS |

Queue tiếp nhận thông tin thực thi HTTP thất bại
và được cấu hình làm DLQ cho EventBridge Scheduler.

Hai trường hợp thất bại có ý nghĩa khác nhau:

- Application failure: Worker đã thực thi nhưng HTTP thất bại.
- Scheduler delivery failure: Scheduler không thể chuyển sự kiện
  đến Lambda target sau khi hết số lần retry.

### 14.3. Lambda Packaging

Source code được đóng gói bằng esbuild thay vì
sao chép trực tiếp vào Lambda Code Editor.

| Component | Source | Deployment package |
|---|---|---|
| Demo API | backend/functions/demo-api/index.mjs | backend/dist/demo-api.zip |
| Worker | backend/functions/worker/index.mjs | backend/dist/worker.zip |

Build script:

backend/scripts/build.mjs

Build target: Node.js 22.

Output format: ESM.

Các thư mục dist, node_modules và deployment ZIP
không được đưa lên GitHub.

### 14.4. Lambda Worker

Worker timeout được tăng từ 30 giây lên 60 giây
để chuẩn bị cho việc mở rộng logic thực thi.

Các biến môi trường:

| Key | Value |
|---|---|
| DEMO_API_URL | API Gateway Invoke URL |
| JOBS_TABLE | TaskSchedulingJobs |
| EXECUTIONS_TABLE | TaskSchedulingExecutions |
| DLQ_NAME | task-scheduling-dlq |

Trong giai đoạn Foundation, Worker vẫn nhận dữ liệu
trực tiếp từ Lambda event.

Chức năng đọc cấu hình Job từ DynamoDB sẽ được
triển khai trong nhiệm vụ Worker Upgrade.

### 14.5. EventBridge Scheduler

| Configuration | Value |
|---|---|
| Schedule name | task-scheduling-test-week2 |
| Schedule group | task-scheduling-group |
| Schedule type | One-time |
| Time zone | Asia/Ho_Chi_Minh |
| Flexible time window | OFF |
| Target | task-scheduling-worker |
| Execution role | LabRole |
| Maximum event age | 300 seconds |
| Maximum retry attempts | 2 |
| Dead-letter queue | task-scheduling-dlq |
| Action after completion | NONE |

Target payload:

```json
{
  "jobId": "test-scheduler-week2",
  "path": "/health"
}
```

Schedule chỉ phục vụ kiểm thử Foundation,
chưa phải lịch được tạo động từ Job Management API.

## 15. Resource Tagging

| Key | Value |
|---|---|
| Project | AWS-Task-Scheduling-Platform |
| Owner | Student ID |
| Environment | Development |
| Week | 2 |

Resource tags được sử dụng để nhận diện,
quản lý và kiểm tra tài nguyên trước khi cleanup.

Không thay đổi IAM policy hoặc tạo IAM Role mới.

## 16. Infrastructure Automation

| Script | Purpose |
|---|---|
| deploy-foundation.ps1 | Triển khai AWS Foundation |
| verify-foundation.ps1 | Kiểm tra cấu hình tài nguyên |
| cleanup-foundation.ps1 | Xem trước và dọn tài nguyên |

Script location:

infrastructure/scripts/

Các cơ chế được triển khai:

- Kiểm tra lỗi AWS CLI.
- Tự động lấy Account ID và LabRole ARN.
- Tự động build Lambda packages.
- Kiểm tra tài nguyên đã tồn tại.
- Tự động lấy API Gateway endpoint.
- Cấu hình Worker environment variables.
- Thiết lập CloudWatch log retention.
- Kiểm tra Project tag trước khi cleanup.
- Preview trước khi xóa tài nguyên.
- Yêu cầu xác nhận trước khi thực hiện cleanup.

## 17. Kết quả kiểm tra Infrastructure Scripts

| Test | Status |
|---|---|
| Deployment Script Syntax | PASSED |
| Verification Script Syntax | PASSED |
| Cleanup Script Syntax | PASSED |
| Cleanup Preview | PASSED |
| Deployment from clean environment | Pending |
| Cleanup Execution | PASSED |
| Post-cleanup Verification | PASSED |
| System Resources Preservation | PASSED |

Cleanup Script đã thực thi thành công 10 yêu cầu xóa
tài nguyên thuộc dự án.

Các Lambda hệ thống, IAM LabRole và EventBridge
Schedule Group default được giữ nguyên.

Quá trình cleanup và xác minh sau cleanup được
ghi nhận trong evidence/week-2.

Cleanup Preview xác định 10 tài nguyên thuộc dự án.

Không có IAM LabRole hoặc tài nguyên hệ thống
AWS Academy trong danh sách dự kiến xóa.

## 18. Foundation Integration Testing

Các trường hợp kiểm thử:

| Test | Expected result |
|---|---|
| Demo API Health | HTTP 200 |
| Demo API Error | HTTP 500 |
| Worker Success | SUCCESS, 1 attempt |
| Worker Failure | FAILED, 3 attempts |
| HTTP Retry | 2 retries |
| DynamoDB Logging | Execution history saved |
| SQS DLQ | Failed execution message received |
| Scheduled Execution | Worker invoked automatically |
| CloudWatch Logging | Execution logs available |

Các bước kiểm thử đã được thực hiện và thu thập
minh chứng trong evidence/week-2.

Kết quả chi tiết cần được đối chiếu với dữ liệu
thực thi và minh chứng tương ứng.

## 19. Evidence

Evidence location: evidence/week-2/

| Evidence range | Content |
|---|---|
| 01-05 | Development environment and backend setup |
| 06-09 | Learner Lab and AWS CLI connection |
| 10-14 | DynamoDB and SQS |
| 15-17 | Lambda build and packaging |
| 18-25 | Demo API and API Gateway |
| 26-30 | Lambda Worker |
| 31-32 | EventBridge Schedule Group |
| 33-36 | CloudWatch |
| 37-43 | Foundation Integration Testing |
| 44 | Foundation Verification |
| 45-47 | Infrastructure Scripts and Cleanup Preview |
| 48 | AWS Budget Verification |
| 49-52 | Resource Cleanup and End Lab |


## 20. Cost and Cleanup Status

- Verification date: December 16, 2026.
- Region: us-east-1.
- Learner Lab budget: $50.00.
- Displayed usage: $0.00.
- Remaining displayed budget: $50.00.
- DynamoDB billing mode: PAY_PER_REQUEST.
- CloudWatch log retention before cleanup: 7 days.
- Resource cleanup: Completed.
- Post-cleanup verification: Completed.
- System resources: Preserved.
- Learner Lab session: Ended.

Billing information may be updated with a delay.

### Cleanup Results

| Resource | Status |
|---|---|
| EventBridge Test Schedule | Deleted |
| EventBridge Schedule Group | Deleted |
| API Gateway HTTP API | Deleted |
| Lambda Demo API | Deleted |
| Lambda Worker | Deleted |
| SQS Dead Letter Queue | Deleted |
| DynamoDB Jobs Table | Deleted |
| DynamoDB Executions Table | Deleted |
| CloudWatch Demo API Log Group | Deleted |
| CloudWatch Worker Log Group | Deleted |
| IAM LabRole | Preserved |
| Default Schedule Group | Preserved |
| AWS Academy System Resources | Preserved |

### Cleanup Evidence

- 48-AWS-Lab-Budget.png
- 49-Foundation-Cleanup-Execution.png
- 50-Post-Cleanup-Verification.png
- 51-System-Resources-Preserved.png
- 52-Learner-Lab-Ended.png

## 21. Giới hạn tại thời điểm hoàn thành AWS Foundation

- Deployment Script chưa được kiểm thử trên môi trường trống.
- Chưa hỗ trợ cập nhật toàn bộ tài nguyên đã tồn tại.
- Chưa hoàn thiện AWS SAM Infrastructure as Code.
- Chưa triển khai Job Management API.
- Chưa triển khai Dynamic Schedule Management.
- Chưa nâng cấp Worker để đọc Job từ DynamoDB.
- Chưa triển khai Execution History API.
- Chưa tích hợp Frontend.
- Chưa kiểm thử Scheduler delivery failure riêng biệt.
- Chưa kiểm thử tải và khả năng mở rộng.

## 22. Kết luận tuần 2 — AWS Foundation

AWS Foundation được tái triển khai bằng AWS CLI,
kết hợp quy trình đóng gói Lambda bằng esbuild.

Các PowerShell Script được xây dựng nhằm chuẩn hóa
quy trình triển khai, xác minh và dọn tài nguyên.

Kết quả tạo nền tảng cho việc phát triển Job Management API,
Dynamic Schedule Management và các chức năng tiếp theo.

## 23. Dynamic Schedule Management - Local Implementation

| Configuration | Value |
|---|---|
| SDK | AWS SDK for JavaScript v3 |
| Operations | CreateSchedule, UpdateSchedule, DeleteSchedule |
| Schedule name | job-{jobId} |
| Schedule group | task-scheduling-group |
| Schedule expression | Rate or Cron |
| Default timezone | Asia/Ho_Chi_Minh |
| Flexible time window | OFF |
| Schedule state | DISABLED |
| Target | task-scheduling-worker |
| Execution role | LabRole |
| Maximum event age | 300 seconds |
| Maximum retry attempts | 2 |
| Dead-letter queue | task-scheduling-dlq |
| Action after completion | NONE |

### Required scheduler configuration

| Environment variable | Purpose |
|---|---|
| WORKER_ARN | Worker Lambda ARN |
| SCHEDULER_ROLE_ARN | Existing LabRole ARN |
| DLQ_ARN | SQS dead-letter queue ARN |
| SCHEDULE_GROUP | EventBridge schedule group |

### Target payload

```json
{
  "jobId": "example-job-id",
  "scheduledAt": "<aws.scheduler.scheduled-time>",
  "schedulerExecutionId": "<aws.scheduler.execution-id>"
}
```

### Implementation status

- Scheduler client and service implemented locally.
- Schedule identity and resource configuration validated.
- AWS error mapping and Job finalization recovery implemented.
- Dynamic schedules remain DISABLED.
- Job Management API has not been deployed.
- Actual AWS schedule CRUD testing remains pending.
- No additional AWS resources were created during Task 5.

## 24. Backend Implementation Evidence

| Evidence range | Content |
|---|---|
| 53-60 | Job Management API |
| 61-62 | Dynamic Scheduler implementation |
| 63 | Scheduler unit tests |
| 64 | Job state consistency |
| 65 | Backend quality checks |
| 66 | Lambda build result |

### Local quality results

| Check | Result |
|---|---|
| Unit test files | 20/20 passed |
| Unit tests | 293/293 passed |
| Scheduler-related tests | 103/103 passed |
| Prettier | Passed |
| ESLint | Passed |
| Lambda build | 3/3 successful |

These results describe local testing and do not constitute
AWS integration test results.

## 25. Worker Upgrade - Local Implementation
<!-- task6-docs -->

Task 6 updates the demo-api and worker Lambda source and shared modules.
The previous AWS foundation and Task 5 results are historical test results.
No new AWS deployment or resource creation is claimed for Task 6.

| Local quality check | Result |
|---|---|
| Unit test files | 34/34 passed |
| Unit tests | 629/629 passed |
| Worker integration/handler tests | 33/33 passed |
| Prettier and ESLint | Passed |
| Lambda builds | 3/3 successful |
| Lambda handler import smoke tests | 3/3 passed |
| Dependency audits (all and production) | 0 reported vulnerabilities |

| Bundle | Size (MiB, rounded) |
|---|---:|
| demo-api | 0.004 |
| job-api | 2.092 |
| worker | 2.132 |

The current resource plan retains TaskSchedulingJobs,
TaskSchedulingExecutions, task-scheduling-dlq and task-scheduling-group.
Dynamic schedules must remain DISABLED until integration testing is ready.
The Job API and upgraded Worker have not been deployed to AWS.
The foundation deployment/verification scripts require updates and validation
against the new Worker event schema and Demo API routes.

Task 6 evidence is planned in evidence/week-2/ (67-81). Screenshots should be
verified before being marked as collected.

## 26. Execution History API - Week 2

Execution History API đã được triển khai và kiểm thử local.

- Hỗ trợ lấy danh sách execution theo jobId và phân trang.
- Hỗ trợ lấy chi tiết bằng jobId và executionKey.
- Các trường nội bộ như ownerToken và revision không được trả về.
- Khi không tìm thấy execution nào, API danh sách trả về danh sách rỗng;
  hiện chưa kiểm tra Job có tồn tại hay không.
- Kết quả kiểm thử local: 40 test files và 676 tests passed.
- Build thành công 4 Lambda functions.
- API chưa triển khai hoặc kiểm thử trên AWS.
- Authentication và CORS chưa hoàn thiện.

## 27. AWS Integration Testing - Week 2

The following tests were performed in AWS Learner Lab:

- Job API Lambda: create, read, update and delete a test Job.
- EventBridge Scheduler: create and update a schedule in DISABLED state,
  then verify its deletion.
- Worker Lambda: manually invoke a test Job that calls the Demo health route;
  the execution completed successfully with HTTP 200.
- Execution History Lambda: read the Worker execution from DynamoDB.
- Duplicate Worker event: returned ALREADY_COMPLETED.
- Worker failure: HTTP 500 produced a FAILED execution and an SQS DLQ message.
- Worker retry: a test with maxRetries = 2 recorded 3 attempts and 2 retries.
- One-time Scheduler test: a separately created schedule invoked Worker,
  and the resulting execution was recorded as SUCCESS.

The successful one-time Scheduler test used a manually created test Job and
schedule. It does not verify activation of a schedule through the Job API.

The first one-time Scheduler test reached Worker but failed event validation.
The target input was corrected and a second test succeeded.

## 28. Current Limitations

- Job activation is experimental and disabled by default in the local handler.
- Activation through the Job API has not been deployed or tested end-to-end on AWS.
- The local Job Service successfully enabled a test schedule on AWS.
  The test schedule was deleted afterward.
- Automatic recovery for Jobs stuck in ACTIVATING is not implemented.
- Job API and Execution History API have not been exposed through authenticated
  API Gateway routes.
- Frontend is a preview and is not connected to the backend.
- Demo health and error routes were public for testing and require cleanup.
- Infrastructure scripts must be updated to include the new resources.

## 29. Activation Route Lambda Test

A temporary Lambda with activation enabled was invoked directly using AWS CLI.

- The test created a Job with its schedule in DISABLED state.
- The activation route returned HTTP status 200 and the Job reported
  ACTIVE / ENABLED.
- The test Job was deleted through the Job API. No matching test schedule
  remained, and the temporary Lambda was deleted.

This test did not use API Gateway and did not verify HTTP authentication.
The activation route remains disabled by default in the main handler.

## 30. Activation HTTP API Test

A temporary HTTP API and Lambda were created for activation testing.
All test routes used AWS_IAM authorization.

- An unsigned create request returned HTTP 403.
- A signed create request returned HTTP 201 with the schedule DISABLED.
- A signed activation request returned HTTP 200 with the Job ACTIVE
  and its stored schedule state ENABLED.
- A signed delete request returned HTTP 204. No schedule matching the
  test Job name remained afterward.
- The temporary HTTP API and Lambda were deleted.

This test used AWS credentials and SigV4. It did not implement frontend
user authentication or automatic recovery for interrupted activation.
The main Lambda handler still disables activation by default.
