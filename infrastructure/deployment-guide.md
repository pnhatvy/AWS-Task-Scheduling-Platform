
# AWS Deployment Guide

## Trạng thái automation tuần 4

Bộ scripts triển khai theo pha:

- Config: `infrastructure/platform.config.json`.
- Entry point: `infrastructure/scripts/deploy-platform.ps1`.
- Hàm dùng chung: `platform.common.ps1`.
- Compute: `platform.compute.ps1`.
- Cognito: `platform.auth.ps1`.
- HTTP APIs: `platform.api.ps1`, `platform.api-deploy.ps1`.
- Monitoring: `platform.monitoring.ps1`, `platform.monitoring-deploy.ps1`.

| Pha | Phạm vi | Trạng thái xác minh |
|---|---|---|
| Data | DynamoDB, GSI recovery, SQS, Scheduler group | Đã triển khai AWS ngày 28/12; evidence 03a |
| Compute | Năm Lambda ở trạng thái bootstrap | Đã bootstrap năm Lambda ngày 28/12; evidence 03b |
| Auth | Cognito pool, public client và classic Hosted UI domain | Đã triển khai Cognito ngày 28/12; evidence 03c |
| Api | Demo API, Management API, JWT authorizer, routes, Lambda permissions và Demo API URL | Đã triển khai 28/12; mở rộng Demo routes/POST permission và kiểm thử 31/12 |
| Monitoring | Năm log groups, hai alarms và recovery schedule DISABLED | Đã triển khai 28/12; có evidence alarm transitions và recovery có kiểm soát |

Thứ tự triển khai: Data → Compute → Auth → Api → Monitoring.
Các pha đã được chạy trên AWS ngày 28/12/2026; đây là mốc đã ghi nhận,
không phải xác nhận tài nguyên hiện tại ở mọi thời điểm sau đó.

Compute bootstrap giữ activation/recovery tắt. Pha Api nối Demo API URL
vào các Lambda liên quan. Pha Monitoring không bật hai chức năng này.

Monitoring gồm:

- Năm log groups tương ứng năm Lambda, retention 30 ngày.
- Worker Errors: Sum, chu kỳ 300 giây, ngưỡng >= 1.
- DLQ visible messages: Maximum, chu kỳ 300 giây, ngưỡng >= 1.
- Hai alarms không có actions; missing data được xử lý là notBreaching.
- Recovery schedule dùng lịch từ config, khởi tạo DISABLED.
- Scheduler gửi payload đúng hợp đồng recovery handler, dùng LabRole
  và DLQ của dự án.
- Delivery retry của recovery schedule: tối đa hai retries,
  maximum event age 300 giây.

Executor monitoring đã được kiểm thử bằng AWS mock:

- Tạo mới năm log groups, hai alarms và một recovery schedule.
- Chạy lại không tạo trùng hoặc ghi đè cấu hình đã khớp.
- Dừng trước khi thay đổi nếu thiếu state, sai ownership tags,
  schedule đang ENABLED hoặc alarm trỏ sai Lambda.
- Giữ AccessDenied là lỗi, không coi là tài nguyên chưa tồn tại.
- Từ chối triển khai khi thiếu pha Api.

Các tests giả lập không chứng minh hành vi AWS thực tế. Kiểm thử AWS riêng
đã ghi nhận recovery từ fixture stale có kiểm soát và hai alarm transitions;
không suy rộng thành toàn bộ failure/concurrency scenarios đều đã test AWS.
Xem [evidence Week 4](../evidence/week-4/), nhóm 09-10.

Lệnh xem kế hoạch, không gọi AWS:

```powershell
& ./infrastructure/scripts/deploy-platform.ps1 -Phase Data
& ./infrastructure/scripts/deploy-platform.ps1 -Phase Compute
& ./infrastructure/scripts/deploy-platform.ps1 -Phase Auth
& ./infrastructure/scripts/deploy-platform.ps1 -Phase Api
& ./infrastructure/scripts/deploy-platform.ps1 -Phase Monitoring
```

State và JSON sinh ra nằm trong `.local/platform/`, được Git ignore.
Config không chứa credentials hoặc mật khẩu.

### Fresh bootstrap và runtime đang hoạt động

Với môi trường mới, credentials hợp lệ và deployment state phù hợp,
chạy từ thư mục gốc repo:

```powershell
$ErrorActionPreference = "Stop"
foreach ($deployStage in @("Data", "Compute", "Auth", "Api", "Monitoring")) {
    & ./infrastructure/scripts/deploy-platform.ps1 -Phase $deployStage -Execute
    if (-not $?) { throw "Deployment failed at $deployStage. Stop and inspect." }
}
& ./infrastructure/scripts/verify-platform.ps1 -Execute
```

Không dùng đoạn fresh-bootstrap này để sửa riêng một route trên môi trường runtime.
Pha Api còn wire lại environment của Worker, Job API và Recovery theo bootstrap.
Khi activation/recovery flags đã bật, cần kiểm tra drift trước; không sửa cấu hình
hoặc tắt safeguards chỉ để rerun thành công. Ngày 31/12, Demo API hiện có được sửa
riêng routes/permission với preflight và readback; không cập nhật Lambda environment.

Demo API có tám routes: GET `/health`, `/error`, `/demo/health`, `/demo/error`,
`/demo/unstable`, `/demo/timeout`, `/demo/reports`; POST `/demo/reports`.
GET permission vẫn giới hạn API/account; POST statement riêng giới hạn đúng path.
Permission migration chỉ thêm statement thiếu, không xóa statement GET;
verifier yêu cầu đủ policy và từ chối statement lạ hoặc POST wildcard path.

Sau bootstrap, tạo Cognito demo user bằng bước riêng và cấu hình frontend theo
[Frontend README](../frontend/README.md). Nếu cần runtime tests, sửa riêng các
runtime flags đã được duyệt và kiểm tra readback trước khi activate Job.
Recovery schedule không tự bật cùng với runtime flag.

### Bootstrap verification

Entry point: `infrastructure/scripts/verify-platform.ps1`.
Validators và runner: `infrastructure/scripts/platform.verify.ps1`.

Verifier kiểm tra cấu hình bootstrap sau các pha Data, ComputeBootstrap,
Auth, Api và Monitoring. Activation/recovery phải còn tắt.

Mặc định chỉ xem kế hoạch, không gọi AWS:

```powershell
& ./infrastructure/scripts/verify-platform.ps1
```

Khi môi trường đã triển khai và credentials hợp lệ, đọc cấu hình AWS bằng:

```powershell
& ./infrastructure/scripts/verify-platform.ps1 -Execute
```

`-Execute` của verifier chỉ đọc AWS, không ghi deployment state,
không sửa tài nguyên và không invoke Lambda.

Đã kiểm thử local:

- Data validators: schema DynamoDB, recovery GSI, DLQ và Scheduler group.
- Lambda validators: package digest đối chiếu state, runtime, role,
  memory, timeout, readiness và managed environment.
- Cognito validators: pool, public client và classic Hosted UI domain.
- Runner mock: cấu hình hợp lệ trả 20 PASS, 0 FAIL.
- Runner phát hiện sai GSI projection, JWT audience, route authorization,
  client có secret, thiếu invoke permission và recovery schedule đã bật.
- AccessDenied được báo lỗi; các kiểm tra độc lập còn lại tiếp tục chạy.
- Thiếu deployment phase hoặc sai account bị từ chối.
- Các kịch bản runner không gọi lệnh AWS ghi hoặc ghi generated files/state.

Các validator/runner tests trên dùng fixtures và AWS mock. Verifier bản ngày
28/12 đã chạy AWS thật, đạt 20 PASS / 0 FAIL khi flags còn tắt, trước khi mở rộng
Demo routes ngày 31/12. Các test verifier cập nhật đã pass local sau thay đổi;
chưa chạy lại toàn bộ bootstrap verifier mới trên môi trường runtime có flags bật.
Kiểm tra cấu hình không thay thế HTTP end-to-end, recovery hoặc alarm transitions.

### Cleanup preview và inspection

Entry point: `infrastructure/scripts/cleanup-platform.ps1`.

- `platform.cleanup.ps1`: dựng manifest từ config và deployment state,
  hỗ trợ deployment chưa hoàn tất.
- `platform.cleanup-inspect.ps1`: đọc định danh, ownership tags,
  trạng thái và deletion protection trên AWS.

Xem phạm vi ghi trong state local, không gọi AWS:

```powershell
& ./infrastructure/scripts/cleanup-platform.ps1
```

Khi Lab hoạt động và credentials hợp lệ, inspect AWS chỉ đọc:

```powershell
& ./infrastructure/scripts/cleanup-platform.ps1 -Inspect
```

Đã kiểm thử local bằng AWS mock:

- Manifest từ chối sai account/region, ARN, ID và resource key không hỗ trợ.
- Scheduler inspection đối chiếu ownership của group và từng schedule;
  phát hiện child không nhận diện được hoặc danh sách chưa đầy đủ.
- Core inspection kiểm tra DynamoDB, SQS và metadata Lambda;
  không đọc environment values của Lambda.
- Service inspection kiểm tra HTTP API, Cognito, alarms và log groups.
- ResourceNotFound được phân biệt với AccessDenied và lỗi CLI khác.
- Deletion protection chỉ được báo cáo, không tự tắt.
- Runner kiểm tra coverage của toàn bộ manifest và tổng hợp schedules
  động trong group đã xác minh.
- Các kịch bản mock không thay đổi tài nguyên hoặc ghi state.

Phạm vi inspect là tài nguyên được ghi trong state và schedules trong
group đã xác minh. Đây không phải kiểm kê toàn bộ AWS account.
LabRole và các tài nguyên IAM khác nằm ngoài phạm vi cleanup.

Chưa chạy `-Inspect` trên AWS thật.

### Cleanup executor and local readiness

Task 3 includes the complete cleanup pipeline:

- `platform.cleanup-execute.ps1`: quiesce, producer removal, full timeout drain.
- `platform.cleanup-resources.ps1`: Lambda, alarms, Cognito domain and pool.
- `platform.cleanup-finalize.ps1`: SQS, DynamoDB, empty Scheduler group, logs last,
  and final verification of recorded resources and owned-group schedules.
- `platform.cleanup-runner.ps1`: stage dispatch, deployment fingerprint and journal resume.
- `cleanup-platform.ps1`: default plan, read-only `-Inspect`, or explicit `-Execute`.

Every delete is journaled before the AWS request and confirmed by readback.
AccessDenied, unexpected identity/protection, incomplete listings and empty read
responses stop execution. Deletion polling is bounded; uncertainty remains explicit.
Journaled DELETING groups are awaited without repeating a cascading group deletion.
Original concurrency is preserved across pause failures and resumed runs.

Execution requires `-Execute -Confirmation DELETE-411466268282`.
After a failure, inspect the journal and resume using the printed `-RunId`.
An unfinished journal blocks a new run. A local OS lock prevents parallel cleanup
processes in this workspace; do not deploy or modify resources concurrently.
No IAM operation is part of this cleanup. Logs are deleted only after other
recorded resources have been removed. Preserve evidence and cost data first.

Run local validation without opening the Lab:

```powershell
& ./infrastructure/scripts/check-platform-local.ps1 -IncludeApplicationChecks
```

See [Week 4 readiness and evidence checklist](week4-readiness.md) for verification
results, manual deployment prerequisites, environment variables, cleanup/resume
commands and planned evidence. AWS requests, journals and waits in cleanup tests
are mocked. The pipeline has not been executed on live AWS at this checkpoint.
Final verification is scoped to recorded resources, not the entire account.

The manual sections below describe historical foundation procedures. Use the
Week 4 staged entry points for the current five-Lambda platform.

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

Minh chứng được lưu trong thư mục evidence/week-1.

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


---

# Week 2 — CLI-based Deployment Automation

## 17. Mục đích

Chuẩn hóa quy trình triển khai AWS Foundation bằng
AWS CLI và PowerShell nhằm giảm thao tác thủ công,
hạn chế sai sót cấu hình và tăng khả năng tái sử dụng.

## 18. Điều kiện triển khai

- Windows PowerShell.
- Git.
- Node.js tương thích với backend/package.json.
- npm.
- AWS CLI v2.
- AWS Academy Learner Lab đang hoạt động.
- AWS temporary credentials còn hiệu lực.
- Region us-east-1.
- IAM LabRole có sẵn.
- Source code và package-lock.json đầy đủ.

Không sử dụng AWS Account cá nhân.

Không tạo IAM Role hoặc IAM User mới.

## 19. Kết nối AWS CLI

### 19.1. Khởi động Learner Lab

1. Truy cập AWS Academy Learner Lab.
2. Chọn Start Lab.
3. Chờ trạng thái AWS chuyển sang hoạt động.
4. Mở AWS Details.
5. Lấy AWS CLI temporary credentials.

### 19.2. Cấu hình Credentials

Lưu temporary credentials vào AWS credentials file
bên ngoài thư mục dự án.

Windows credentials location:

```text
%USERPROFILE%\.aws\credentials
```

Không đưa access key, secret key hoặc session token
vào source code, tài liệu hoặc GitHub.

### 19.3. Xác minh kết nối

```powershell
aws configure set region us-east-1
aws configure set output json
aws sts get-caller-identity
aws iam get-role --role-name LabRole
```

Kiểm tra Account ID đúng với Learner Lab đang hoạt động.

Không tiếp tục triển khai nếu sử dụng sai tài khoản.

## 20. Backend Preparation

Tại thư mục gốc dự án:

```powershell
cd backend
npm ci
npm run format:check
npm run lint
npm test
npm run build
```

Build script:

backend/scripts/build.mjs

Deployment packages được tạo từ các thư mục:

- backend/dist/demo-api/
- backend/dist/worker/

Quay lại thư mục gốc:

```powershell
cd ..
```

## 21. Infrastructure Scripts

```text
infrastructure/
├── aws-resources.md
├── deployment-guide.md
└── scripts/
    ├── deploy-foundation.ps1
    ├── verify-foundation.ps1
    └── cleanup-foundation.ps1
```

## 22. Kiểm tra cú pháp Script

```powershell
Get-ChildItem infrastructure/scripts/*.ps1 |
ForEach-Object {
    $tokens = $null
    $parseErrors = $null

    [System.Management.Automation.Language.Parser]::ParseFile(
        $_.FullName,
        [ref]$tokens,
        [ref]$parseErrors
    ) | Out-Null

    if ($_.Length -eq 0) {
        Write-Host "[FAIL] $($_.Name): Empty file"
    }
    elseif ($parseErrors.Count -gt 0) {
        Write-Host "[FAIL] $($_.Name)"
        $parseErrors | Format-List
    }
    else {
        Write-Host "[PASS] $($_.Name)"
    }
}
```

Syntax Check không thực thi Script và không xác nhận
tính chính xác của toàn bộ logic triển khai.

## 23. Deployment Automation

### 23.1. Kiểm tra trước khi triển khai

- Xác minh AWS Account ID.
- Xác minh Region.
- Xác minh LabRole.
- Kiểm tra temporary credentials.
- Kiểm tra tài nguyên hiện có.
- Kiểm tra source code và dependencies.

### 23.2. Chạy Deployment Script

Lệnh sử dụng cho lần tái triển khai tiếp theo:

```powershell
powershell.exe -NoProfile -File .\infrastructure\scripts\deploy-foundation.ps1
```

Không chạy lại tùy tiện khi tài nguyên đang hoạt động.

Deployment Script thực hiện:

1. Xác minh AWS environment.
2. Cài đặt dependencies.
3. Build và đóng gói Lambda.
4. Tạo DynamoDB tables.
5. Tạo SQS DLQ.
6. Tạo Lambda Demo API.
7. Tạo API Gateway.
8. Tạo Lambda Worker.
9. Tạo EventBridge Schedule Group.
10. Cấu hình CloudWatch Logs.

API Gateway endpoint được lấy tự động và truyền
vào biến môi trường DEMO_API_URL của Worker.

### 23.3. Deployment Limitations

Script chưa phải hệ thống Infrastructure as Code hoàn chỉnh.

Script bỏ qua một số tài nguyên đã tồn tại,
không đảm bảo tự động sửa cấu hình sai hoặc
khôi phục đầy đủ sau lỗi triển khai.

Chưa kiểm thử triển khai tự động từ môi trường trống.

Test Schedule không được tạo tự động bởi Deployment Script.

## 24. Infrastructure Verification

Chạy:

```powershell
powershell.exe -NoProfile -File .\infrastructure\scripts\verify-foundation.ps1
```

Verification Script kiểm tra 14 nhóm cấu hình:

1. IAM LabRole.
2. DynamoDB Jobs Table.
3. DynamoDB Executions Table.
4. SQS Dead Letter Queue.
5. Lambda Demo API.
6. Lambda Worker.
7. API Gateway HTTP API.
8. API Gateway Routes.
9. API Gateway Integration.
10. API Gateway Default Stage.
11. Worker Environment Variables.
12. EventBridge Schedule Group.
13. CloudWatch Demo API Retention.
14. CloudWatch Worker Retention.

Kết quả mong đợi:

```text
Total: 14
Passed: 14
Failed: 0
Foundation verification PASSED.
```

Nếu có lỗi, kiểm tra cấu hình tài nguyên tương ứng
trước khi tiếp tục kiểm thử hệ thống.

Verification Script không thay thế Integration Testing.

## 25. Foundation Integration Testing

### 25.1. HTTP API Testing

Lấy API Endpoint hiện tại:

```powershell
$apiUrl = aws apigatewayv2 get-apis `
    --query "Items[?Name=='task-scheduling-http-api'].ApiEndpoint | [0]" `
    --output text `
    --region us-east-1
```

Kiểm thử:

```powershell
curl.exe -i "$apiUrl/health"
curl.exe -i "$apiUrl/error"
```

Expected results:

- GET /health: HTTP 200.
- GET /error: HTTP 500.

### 25.2. Lambda Worker Testing

Tại thư mục gốc dự án:

```powershell
New-Item -ItemType Directory -Path backend/dist -Force
```

Success test:

```powershell
aws lambda invoke `
    --function-name task-scheduling-worker `
    --payload fileb://tests/fixtures/test-job-001.json `
    --region us-east-1 `
    backend/dist/worker-success-response.json

Get-Content backend/dist/worker-success-response.json
```

Failure test:

```powershell
aws lambda invoke `
    --function-name task-scheduling-worker `
    --payload fileb://tests/fixtures/test-job-002.json `
    --region us-east-1 `
    backend/dist/worker-failure-response.json

Get-Content backend/dist/worker-failure-response.json
```

Expected results:

| Test | Status | HTTP | Attempts | Retries |
|---|---|---|---|---|
| Success | SUCCESS | 200 | 1 | 0 |
| Failure | FAILED | 500 | 3 | 2 |

### 25.3. DynamoDB Verification

```powershell
aws dynamodb scan `
    --table-name TaskSchedulingExecutions `
    --region us-east-1
```

Kiểm tra trạng thái thực thi, HTTP status code,
attempts, retryCount và thời gian xử lý.

### 25.4. SQS Verification

```powershell
$queueUrl = aws sqs get-queue-url `
    --queue-name task-scheduling-dlq `
    --query QueueUrl `
    --output text `
    --region us-east-1

aws sqs receive-message `
    --queue-url $queueUrl `
    --max-number-of-messages 1 `
    --visibility-timeout 0 `
    --wait-time-seconds 5 `
    --region us-east-1
```

Không xóa message trước khi thu thập minh chứng.

### 25.5. Scheduler Testing

Tạo One-time Schedule trong task-scheduling-group.

| Configuration | Value |
|---|---|
| Schedule name | task-scheduling-test-week2 |
| Target | task-scheduling-worker |
| Execution role | LabRole |
| Time zone | Asia/Ho_Chi_Minh |
| Flexible time window | OFF |
| Maximum event age | 300 seconds |
| Retry attempts | 2 |
| DLQ | task-scheduling-dlq |
| Action after completion | NONE |

Payload:

```json
{
  "jobId": "test-scheduler-week2",
  "path": "/health"
}
```

Chọn thời điểm thực thi trong tương lai.

Sau thời điểm thực thi, kiểm tra bản ghi
test-scheduler-week2 trong TaskSchedulingExecutions
và CloudWatch Logs.

### 25.6. CloudWatch Verification

```powershell
aws logs tail "/aws/lambda/task-scheduling-worker" `
    --since 10m `
    --format short `
    --region us-east-1
```

Kiểm tra log của lượt thực thi tương ứng.

## 26. Evidence Collection

Minh chứng tuần 2 được lưu tại:

evidence/week-2/

Thu thập đầy đủ cấu hình, kết quả kiểm thử,
execution history, DLQ message và CloudWatch Logs
trước khi xóa tài nguyên.

Không công khai AWS credentials, session token,
thông tin cá nhân hoặc endpoint đang hoạt động.

## 27. Cost Verification

Trước khi kết thúc buổi làm việc:

1. Kiểm tra AWS Academy Learner Lab budget.
2. Ghi nhận tổng ngân sách và mức sử dụng hiển thị.
3. Lưu minh chứng chi phí.
4. Kiểm tra các tài nguyên đang hoạt động.
5. Xác định tài nguyên thuộc phạm vi cleanup.

Thông tin chi phí có thể được cập nhật chậm.

Không kết luận chi phí thực tế bằng 0 chỉ dựa
trên số liệu ngân sách chưa được cập nhật.

## 28. Cleanup Automation

### 28.1. Preview

```powershell
powershell.exe -NoProfile -File .\infrastructure\scripts\cleanup-foundation.ps1
```

Script hiển thị danh sách tài nguyên dự kiến xóa.

Kiểm tra:

- Đúng AWS Account.
- Đúng Region.
- Đúng Project tag.
- Không có tài nguyên hệ thống.
- Không có tài nguyên ngoài phạm vi dự án.

Preview không thực hiện xóa tài nguyên.

### 28.2. Execute Cleanup

Chỉ thực hiện sau khi đã lưu đầy đủ dữ liệu
cần thiết, minh chứng và kiểm tra chi phí.

```powershell
powershell.exe -NoProfile -File .\infrastructure\scripts\cleanup-foundation.ps1 -Execute
```

Script yêu cầu xác nhận theo định dạng:

```text
DELETE-<ACCOUNT_ID>
```

Dữ liệu DynamoDB, SQS messages và CloudWatch Logs
thuộc phạm vi cleanup sẽ bị xóa.

Không xác nhận nếu danh sách tài nguyên không chính xác.

### 28.3. Post-cleanup Verification

Chạy lại Cleanup Script ở chế độ Preview:

```powershell
powershell.exe -NoProfile -File .\infrastructure\scripts\cleanup-foundation.ps1
```

Kiểm tra lại AWS Console hoặc AWS CLI để xác nhận
các tài nguyên thuộc dự án đã được xóa hoàn toàn.

Một số thao tác xóa AWS có thể cần thời gian hoàn tất.

Không xóa LabRole, default schedule group hoặc
các tài nguyên hệ thống AWS Academy.

### 28.4. End Lab

Sau khi xác minh cleanup hoàn tất:

1. Lưu minh chứng cuối cùng.
2. Chọn End Lab.
3. Xác nhận kết thúc phiên làm việc.
4. Không tiếp tục sử dụng temporary credentials đã hết hạn.

## 29. Git Version Control

Kiểm tra các thay đổi trước khi commit:

```powershell
git status --short
git diff --stat
```

Không commit:

- AWS credentials.
- Session tokens.
- Environment files chứa secrets.
- node_modules.
- dist.
- Deployment ZIP packages.

Kiểm tra nội dung staged files trước khi push GitHub.

## 30. Kết luận

Quy trình AWS CLI và PowerShell bổ sung khả năng
tự động hóa triển khai, xác minh và cleanup cho dự án.

Các hướng dẫn triển khai thủ công của tuần 1
được giữ lại để phục vụ đối chiếu và xử lý sự cố.

Infrastructure as Code sẽ tiếp tục được hoàn thiện
trong các giai đoạn phát triển tiếp theo.

## 31. Worker Upgrade - Local Verification and Deployment Readiness
<!-- task6-docs -->

Sections 1-30 contain historical foundation deployment and test procedures.
Do not execute their legacy Worker events or redeploy foundation packages as
if they were current Task 6 integration tests.

Current Lambda source locations:
- backend/functions/demo-api/index.mjs
- backend/functions/worker/index.mjs
- backend/functions/job-api/index.mjs

Run from backend for local verification:

```powershell
npm run format:check
npm run lint
npm test
npm run build
npm audit
npm audit --omit=dev
```

Expected results at Task 6 completion: 34 test files, 629 tests, 3 builds
and no reported npm audit vulnerabilities.

Current Worker event format:

```json
{
  "jobId": "550e8400-e29b-41d4-a716-446655440000",
  "scheduledAt": "2026-12-17T06:00:00.000Z",
  "schedulerExecutionId": "example-scheduler-execution"
}
```

This is an illustrative event, not evidence of execution. The matching Job
must exist with a valid configuration, allowed endpoint, ACTIVE status and
ENABLED scheduleState for HTTP execution. Old path-only proof-of-concept
events and old fixtures do not satisfy the new Worker contract.

Before future AWS integration:
1. Review infrastructure scripts, bundle all three Lambda functions and
   configure their required environment variables.
2. Register the required Demo API and Job API routes and verify resource
   access using the existing LabRole.
3. Verify Worker timeout and HTTP retry time budget, DynamoDB conditional
   operations, and SQS DLQ delivery.
4. Test only team-owned endpoints with a dedicated test Job.
5. Enable dynamic schedules only after confirming the complete integration
   configuration and test plan. Clean up project resources afterward.

Do not run these AWS deployment steps as part of Task 6 documentation.
The Worker upgrade is locally tested only; AWS integration remains pending.
