
# AWS Deployment Guide

## 1. Mục đích

Tài liệu hướng dẫn triển khai, cấu hình và kiểm thử các thành phần AWS của dự án AWS Task Scheduling Platform trên môi trường AWS Academy Learner Lab.

## 2. Điều kiện triển khai

- AWS Academy Learner Lab đang hoạt động.
- Region: us-east-1 (N. Virginia).
- IAM Role: LabRole.
- Source code Lambda đã được lưu trong thư mục backend.
- Có quyền truy cập AWS Management Console.
- Không sử dụng AWS Account cá nhân.
- Không tạo IAM Role hoặc IAM User mới.

## 3. Thứ tự triển khai

1. Amazon DynamoDB.
2. Amazon SQS.
3. Lambda Demo API.
4. Amazon API Gateway.
5. Lambda Worker.
6. Tạo dữ liệu kiểm thử.
7. Kiểm thử Lambda Worker.
8. Amazon EventBridge Scheduler.
9. Amazon CloudWatch.
10. Kiểm tra chi phí và dọn tài nguyên.

## 4. Triển khai Amazon DynamoDB

### 4.1. Tạo bảng TaskSchedulingJobs

1. Truy cập Amazon DynamoDB.
2. Chọn Tables.
3. Chọn Create table.
4. Nhập Table name: TaskSchedulingJobs.
5. Partition key: jobId.
6. Data type: String.
7. Không sử dụng Sort key.
8. Khuyến nghị sử dụng On-demand capacity cho môi trường thử nghiệm.
9. Thêm resource tags nếu được cấp quyền.
10. Chọn Create table.
11. Chờ trạng thái Active.

### 4.2. Tạo bảng TaskSchedulingExecutions

1. Chọn Create table.
2. Table name: TaskSchedulingExecutions.
3. Partition key: jobId (String).
4. Sort key: executionKey (String).
5. Khuyến nghị sử dụng On-demand capacity.
6. Thêm resource tags nếu được cấp quyền.
7. Chọn Create table.
8. Chờ trạng thái Active.

## 5. Triển khai Amazon SQS

1. Truy cập Amazon SQS.
2. Chọn Create queue.
3. Queue type: Standard.
4. Queue name: task-scheduling-dlq.
5. Cấu hình queue phù hợp với môi trường thử nghiệm.
6. Thêm resource tags nếu được cấp quyền.
7. Chọn Create queue.

Queue được sử dụng để lưu thông tin công việc thất bại sau khi Lambda Worker đã thực hiện hết số lần retry.

## 6. Triển khai Lambda Demo API

### 6.1. Tạo Lambda Function

1. Truy cập AWS Lambda.
2. Chọn Create function.
3. Chọn Author from scratch.
4. Function name: task-scheduling-demo-api.
5. Runtime: Node.js 22.x.
6. Architecture: x86_64.
7. Execution role: Use an existing role.
8. Chọn LabRole.
9. Chọn Create function.

### 6.2. Triển khai source code

1. Mở file backend/demo-api/index.mjs.
2. Sao chép source code vào Lambda Code Editor.
3. Chọn Deploy.

### 6.3. Kiểm thử

Tạo test event TestHealth:

```json
{
  "version": "2.0",
  "rawPath": "/health",
  "requestContext": {
    "http": {
      "method": "GET",
      "path": "/health"
    }
  }
}
```

Kết quả mong đợi: statusCode = 200.

Tạo test event TestError:

```json
{
  "version": "2.0",
  "rawPath": "/error",
  "requestContext": {
    "http": {
      "method": "GET",
      "path": "/error"
    }
  }
}
```

Kết quả mong đợi: statusCode = 500.

## 7. Triển khai Amazon API Gateway

### 7.1. Tạo HTTP API

1. Truy cập Amazon API Gateway.
2. Chọn Create API.
3. Chọn HTTP API.
4. Chọn Build.
5. API name: task-scheduling-http-api.
6. IP address type: IPv4.
7. Chọn Add integration.
8. Integration type: Lambda.
9. Chọn task-scheduling-demo-api.
10. Payload format version: 2.0.

### 7.2. Cấu hình Routes

| Method | Route | Integration |
|---|---|---|
| GET | /health | task-scheduling-demo-api |
| GET | /error | task-scheduling-demo-api |

### 7.3. Cấu hình Stage

- Stage name: $default.
- Auto-deploy: Enabled.

Kiểm tra cấu hình và chọn Create.

### 7.4. Kiểm thử API

Truy cập Stages, chọn $default và sao chép Invoke URL.

Kiểm thử hai endpoint:

```text
<INVOKE_URL>/health
<INVOKE_URL>/error
```

Kết quả mong đợi:

- /health: HTTP 200.
- /error: HTTP 500.

Invoke URL cần được lưu lại để cấu hình Lambda Worker.

## 8. Triển khai Lambda Worker

### 8.1. Tạo Lambda Function

1. Truy cập AWS Lambda.
2. Chọn Create function.
3. Chọn Author from scratch.
4. Function name: task-scheduling-worker.
5. Runtime: Node.js 22.x.
6. Architecture: x86_64.
7. Execution role: LabRole.
8. Chọn Create function.

### 8.2. General Configuration

| Configuration | Value |
|---|---|
| Description | Task Scheduling Platform Worker |
| Memory | 128 MB |
| Timeout | 30 seconds |
| Ephemeral storage | 512 MB |

### 8.3. Environment Variables

Truy cập Configuration > Environment variables > Edit.

| Key | Value |
|---|---|
| DEMO_API_URL | Invoke URL của API Gateway |
| DLQ_NAME | task-scheduling-dlq |
| EXECUTIONS_TABLE | TaskSchedulingExecutions |
| JOBS_TABLE | TaskSchedulingJobs |

DEMO_API_URL không chứa đường dẫn /health hoặc /error.

### 8.4. Triển khai source code

1. Mở backend/worker/index.mjs.
2. Sao chép source code vào Lambda Code Editor.
3. Chọn Deploy.


## 9. Chuẩn bị dữ liệu kiểm thử

Trong tuần 1, Lambda Worker nhận trực tiếp thông tin công việc
từ Lambda event mà chưa truy vấn bảng TaskSchedulingJobs.

Dữ liệu kiểm thử được lưu tại:

- tests/fixtures/test-job-001.json
- tests/fixtures/test-job-002.json

| Job ID | Path | Expected HTTP status |
|---|---|---|
| test-job-001 | /health | 200 |
| test-job-002 | /error | 500 |

Bảng TaskSchedulingJobs được khởi tạo để chuẩn bị cho chức năng
Job Management trong tuần 2.

Không cần tạo item trong bảng TaskSchedulingJobs để thực hiện
kiểm thử Worker ở giai đoạn AWS Foundation.

## 10. Kiểm thử Lambda Worker


### 10.1. Success Test

Tạo test event:

```json
{
  "jobId": "test-job-001",
  "path": "/health"
}
```

Dữ liệu kiểm thử được lưu tại:
`tests/fixtures/test-job-001.json`.

Kết quả mong đợi:

- status: SUCCESS.
- statusCode: 200.
- attempts: 1.
- retryCount: 0.
- Lịch sử thực thi được lưu vào DynamoDB.


### 10.2. Failure Test

Tạo test event:

```json
{
  "jobId": "test-job-002",
  "path": "/error"
}
```

Dữ liệu kiểm thử được lưu tại:
`tests/fixtures/test-job-002.json`.

Kết quả mong đợi:

- status: FAILED.
- statusCode: 500.
- attempts: 3.
- retryCount: 2.
- Lịch sử thực thi được lưu vào DynamoDB.
- Thông tin thất bại được gửi đến SQS.

Lambda có thể thực thi thành công về mặt kỹ thuật trong khi công
việc HTTP có trạng thái FAILED. Hai trạng thái này cần được phân biệt.

### 10.3. Kiểm tra DynamoDB

1. Truy cập DynamoDB.
2. Chọn Explore items.
3. Chọn TaskSchedulingExecutions.
4. Chọn Scan.
5. Chọn Run.
6. Kiểm tra các bản ghi thực thi.

### 10.4. Kiểm tra SQS

1. Truy cập Amazon SQS.
2. Chọn task-scheduling-dlq.
3. Chọn Send and receive messages.
4. Chọn Poll for messages.
5. Chọn message nhận được.
6. Chọn View details.
7. Kiểm tra nội dung message.

Không xóa message trước khi hoàn thành việc thu thập minh chứng.

## 11. Triển khai EventBridge Scheduler

### 11.1. Tạo Schedule Group

1. Truy cập Amazon EventBridge.
2. Chọn Scheduler > Schedule groups.
3. Chọn Create schedule group.
4. Name: task-scheduling-group.
5. Thêm resource tags nếu được cấp quyền.
6. Chọn Create.

### 11.2. Tạo Schedule

1. Chọn Scheduler > Schedules.
2. Chọn Create schedule.

Cấu hình:

| Configuration | Value |
|---|---|
| Schedule name | task-scheduling-test |
| Schedule group | task-scheduling-group |
| Occurrence | One-time schedule |
| Time zone | Asia/Saigon (UTC+07:00) |
| Flexible time window | Off |

Chọn thời điểm thực thi trong tương lai, cách thời điểm tạo schedule khoảng 5 phút.

### 11.3. Select Target

- Target API: Templated targets.
- Target: AWS Lambda Invoke.
- Lambda function: task-scheduling-worker.

Target payload:

```json
{
  "jobId": "test-job-001"
}
```

### 11.4. Settings

- Schedule state: Enabled.
- Action after completion: NONE.
- Execution role: Use existing role.
- Existing role: LabRole.
- Encryption: AWS-owned key.

Khuyến nghị cho lần kiểm thử tái triển khai:

- Maximum age of event: 5 minutes.
- Retry attempts: 2.
- Dead-letter queue: task-scheduling-dlq.

Retry của Scheduler xử lý lỗi chuyển sự kiện đến Lambda, không thay thế cơ chế HTTP retry bên trong Lambda Worker.

### 11.5. Tạo và kiểm thử Schedule

1. Kiểm tra toàn bộ cấu hình.
2. Chọn Create schedule.
3. Chờ đến thời điểm thực thi.
4. Chờ thêm tối đa khoảng một phút để Scheduler kích hoạt target trong điều kiện bình thường.
5. Kiểm tra TaskSchedulingExecutions.
6. Kiểm tra bản ghi mới của test-job-001.
7. Kiểm tra CloudWatch Logs.

## 12. Kiểm tra Amazon CloudWatch

1. Truy cập Amazon CloudWatch.
2. Chọn Logs > Log Management.
3. Chọn /aws/lambda/task-scheduling-worker.
4. Chọn Log streams.
5. Mở log stream tương ứng với lần thực thi.
6. Kiểm tra các thông tin:

- Starting execution.
- HTTP response.
- Execution saved.
- Failed execution sent to DLQ, nếu công việc thất bại.
- START, END và REPORT.

Khuyến nghị thiết lập log retention phù hợp với thời gian thực hiện dự án thay vì lưu vô thời hạn.

## 13. Resource Tagging

| Key | Value |
|---|---|
| Project | AWS-Task-Scheduling-Platform |
| Owner | 24110392 |
| Environment | Development |
| Week | 1 |

Trong trường hợp không đủ quyền gắn tag:

- Ghi nhận lỗi AccessDeniedException.
- Lưu minh chứng lỗi.
- Không tự ý thay đổi IAM policy.
- Không tạo IAM Role mới để vượt qua giới hạn Learner Lab.

## 14. Thu thập minh chứng

Minh chứng được lưu trong thư mục evidence/tuan1.

Nội dung minh chứng bao gồm:

- Cấu hình DynamoDB.
- Cấu hình SQS.
- Lambda Demo API.
- Lambda Worker.
- API Gateway và Routes.
- Kết quả kiểm thử HTTP.
- Kết quả kiểm thử Retry.
- Execution History.
- SQS DLQ Message.
- EventBridge Schedule Group.
- EventBridge Schedule.
- Scheduled Execution History.
- CloudWatch Logs.
- Chi phí sử dụng AWS.
- Kết quả dọn tài nguyên.

Không đưa AWS credentials, access keys, session tokens hoặc thông tin nhạy cảm lên GitHub.

## 15. Kiểm tra chi phí và dọn tài nguyên

Sau khi hoàn thành kiểm thử:

1. Lưu source code về GitHub.
2. Lưu tài liệu cấu hình.
3. Lưu toàn bộ minh chứng.
4. Kiểm tra ngân sách AWS Academy Learner Lab.
5. Disable hoặc xóa schedule thử nghiệm.
6. Xác định các tài nguyên cần giữ lại cho tuần tiếp theo.
7. Xóa các tài nguyên không còn sử dụng theo yêu cầu của môn học.
8. Kiểm tra lại trạng thái tài nguyên.
9. Chọn End Lab.

Không xóa LabRole hoặc các tài nguyên hệ thống được AWS Academy tạo sẵn.

End Lab không đồng nghĩa với việc tất cả tài nguyên đã được xóa hoặc ngừng phát sinh chi phí.

## 16. Kết luận

Quy trình triển khai cho phép tái tạo các thành phần AWS Foundation, kiểm thử khả năng thực thi HTTP, xử lý retry, lưu lịch sử, chuyển thông tin thất bại đến SQS và tự động thực thi công việc bằng EventBridge Scheduler.

Đây là quy trình triển khai thủ công phục vụ giai đoạn đầu của dự án. Infrastructure as Code sẽ được hoàn thiện trong giai đoạn phát triển tiếp theo.
