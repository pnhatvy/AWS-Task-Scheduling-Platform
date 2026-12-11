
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
