
# Thiết kế cơ sở dữ liệu

## 1. Tổng quan

Hệ thống sử dụng Amazon DynamoDB làm cơ sở dữ liệu chính để lưu trữ cấu hình tác vụ và lịch sử thực thi.

DynamoDB được lựa chọn vì phù hợp với kiến trúc Serverless, hỗ trợ truy cập dữ liệu theo khóa và tích hợp trực tiếp với AWS Lambda.

## 2. Nguyên tắc thiết kế

- Thiết kế dữ liệu dựa trên Access Patterns.
- Sử dụng UUID để định danh tác vụ.
- Sử dụng ISO 8601 UTC để lưu thời gian.
- Tách cấu hình tác vụ và lịch sử thực thi.
- Hạn chế Scan đối với dữ liệu có kích thước lớn.
- Sử dụng Conditional Write để kiểm soát cập nhật đồng thời.
- Hạn chế xử lý trùng lặp bằng Idempotency.
- Sử dụng On-demand Capacity Mode.
- Không lưu thông tin xác thực AWS trong cơ sở dữ liệu.

## 3. Danh sách bảng

| Tên bảng | Mục đích | Phạm vi |
|---|---|---|
| TaskSchedulingJobs | Lưu cấu hình tác vụ | Bắt buộc |
| TaskSchedulingExecutions | Lưu lịch sử thực thi | Bắt buộc |
| TaskFlowDemoReports | Lưu báo cáo giả lập | Bổ sung |

## 4. Bảng TaskSchedulingJobs

### Cấu hình

- Partition Key: jobId (String).
- Sort Key: Không sử dụng.
- Capacity Mode: On-demand.
- Global Secondary Index: Chưa sử dụng trong Phase 1.

### Trách nhiệm

- Lưu thông tin định danh tác vụ.
- Lưu cấu hình HTTP request.
- Lưu cấu hình lịch thực thi.
- Lưu chính sách retry.
- Lưu trạng thái tác vụ.
- Lưu thông tin liên kết với EventBridge Scheduler.
- Theo dõi phiên bản và thời gian cập nhật.

### Ví dụ dữ liệu

```json
{
  "jobId": "550e8400-e29b-41d4-a716-446655440000",
  "name": "Daily Sales Report",
  "description": "Generate a daily sales report",
  "httpMethod": "POST",
  "endpoint": "https://example.invalid/demo/reports",
  "requestBody": {
    "reportType": "daily-sales"
  },
  "scheduleExpression": "cron(0 7 * * ? *)",
  "timezone": "Asia/Ho_Chi_Minh",
  "status": "ACTIVE",
  "scheduleState": "DISABLED",
  "scheduleName": "job-550e8400-e29b-41d4-a716-446655440000",
  "scheduleGroup": "task-scheduling-group",
  "retryPolicy": {
    "maxRetries": 2,
    "baseDelayMs": 1000
  },
  "timeoutMs": 5000,
  "version": 2,
  "createdAt": "2026-12-11T03:00:00Z",
  "updatedAt": "2026-12-11T03:00:00Z"
}
```

Endpoint trên chỉ là dữ liệu minh họa và phải được thay bằng endpoint thuộc quyền sở hữu của nhóm khi triển khai.

## 5. Bảng TaskSchedulingExecutions

### Cấu hình

- Partition Key: jobId (String).
- Sort Key: executionKey (String).
- Capacity Mode: On-demand.
- TTL Attribute: expiresAt, nếu bật chính sách tự động xóa lịch sử.

### Cấu trúc Execution Key

executionKey = scheduledAt#executionId

Cấu trúc này hỗ trợ truy vấn lịch sử theo Job và sắp xếp theo thời gian thực thi.

Execution ID cần được xác định ổn định cho cùng một lượt chạy logic để hỗ trợ kiểm soát xử lý trùng lặp.

### Trách nhiệm

- Lưu thông tin lượt thực thi.
- Lưu thời điểm dự kiến và thực tế.
- Lưu trạng thái xử lý.
- Lưu HTTP Status Code.
- Lưu số lần thực hiện request.
- Lưu thời gian xử lý.
- Lưu thông tin lỗi.
- Hỗ trợ truy vấn lịch sử thực thi.

### Ví dụ dữ liệu

```json
{
  "jobId": "550e8400-e29b-41d4-a716-446655440000",
  "executionKey": "2026-12-12T00:00:00Z#run-001",
  "executionId": "run-001",
  "scheduledAt": "2026-12-12T00:00:00Z",
  "startedAt": "2026-12-12T00:00:05Z",
  "finishedAt": "2026-12-12T00:00:06Z",
  "status": "SUCCESS",
  "httpStatusCode": 200,
  "attemptCount": 1,
  "durationMs": 1000,
  "scheduleDelayMs": 5000,
  "errorMessage": null
}
```

Các giá trị trên chỉ là dữ liệu minh họa, không phải kết quả kiểm thử thực tế.

## 6. Bảng TaskFlowDemoReports

### Cấu hình

- Partition Key: reportId (String).
- Sort Key: Không sử dụng.
- Capacity Mode: On-demand.

### Trách nhiệm

Lưu báo cáo giả lập được tạo bởi Demo API nhằm minh họa một tác vụ có tính ứng dụng thực tế.

Bảng này không thuộc yêu cầu bắt buộc và có thể được triển khai nếu tiến độ cho phép.

## 7. Quan hệ dữ liệu

Một Job có thể có nhiều Execution.

TaskSchedulingJobs (1) ---- (N) TaskSchedulingExecutions

Hai bảng liên kết thông qua jobId.

DynamoDB không sử dụng Foreign Key để đảm bảo quan hệ giữa các bảng. Tính nhất quán được kiểm soát tại tầng ứng dụng.

## 8. Vòng đời trạng thái

### Job Status

- CREATING: Đang tạo tác vụ.
- ACTIVE: Tác vụ đang hoạt động.
- UPDATING: Đang cập nhật tác vụ.
- PAUSED: Tác vụ tạm dừng.
- DELETING: Đang xóa tác vụ.
- DELETED: Tác vụ đã bị xóa logic.
- ERROR: Cấu hình hoặc đồng bộ gặp lỗi.

### Execution Status

- RUNNING: Đang thực thi.
- RETRYING: Đang thử lại.
- SUCCESS: Thực thi thành công.
- FAILED: Thực thi thất bại.

Trạng thái trung gian giúp theo dõi quá trình đồng bộ giữa DynamoDB và EventBridge Scheduler.

## 9. Chính sách xóa dữ liệu

Khi xóa Job:

1. Chuyển trạng thái Job sang DELETING.
2. Xóa Schedule tương ứng.
3. Chuyển trạng thái Job sang DELETED.
4. Giữ lại lịch sử thực thi.
5. Không hiển thị Job đã xóa trong danh sách mặc định.

Nếu xóa Schedule thất bại, hệ thống cần ghi nhận lỗi và cho phép xử lý lại.

## 10. Tính nhất quán dữ liệu

DynamoDB và EventBridge Scheduler không nằm trong cùng một giao dịch nguyên tử.

Hệ thống cần sử dụng:

- Trạng thái trung gian.
- Conditional Write.
- Version Control.
- Compensation Logic.
- Cơ chế xử lý lại khi đồng bộ thất bại.

Không trả về kết quả tạo Job thành công khi Schedule chưa được tạo thành công.

## 11. Kiểm soát thực thi trùng lặp

Worker sử dụng executionKey ổn định để định danh lượt thực thi.

Conditional Write được sử dụng để kiểm soát việc tạo bản ghi thực thi trùng lặp.

Đối với HTTP request thay đổi dữ liệu, Demo API cần hỗ trợ Idempotency Key.

Cần có cơ chế xử lý bản ghi RUNNING bị gián đoạn để tránh bỏ sót lượt thực thi.

## 12. Kiểm soát chi phí

- Sử dụng On-demand Capacity Mode.
- Giới hạn kích thước dữ liệu request và response.
- Sử dụng phân trang khi truy vấn lịch sử.
- Không lưu toàn bộ HTTP response nếu không cần thiết.
- Xem xét TTL cho dữ liệu lịch sử.
- Theo dõi mức sử dụng tài nguyên.
- Dọn dẹp tài nguyên sau mỗi phiên thực hành.

## 13. Kết luận

Thiết kế sử dụng hai bảng DynamoDB chính để đáp ứng chức năng quản lý tác vụ và theo dõi lịch sử thực thi.

Bảng DemoReports được xem xét nhằm hỗ trợ kịch bản minh họa.

Thiết kế sẽ được kiểm chứng và điều chỉnh trong quá trình triển khai thực tế trên AWS Learner Lab.

## 14. Job-Schedule Consistency - Week 2

TaskSchedulingJobs includes scheduleArn and scheduleState.

No changes to DynamoDB partition keys, sort keys or indexes
are required for these attributes.

Job lifecycle status is independent of the recorded schedule state.

Conditional writes and version checks protect Job transitions.
Create and update finalize with ACTIVE / DISABLED.
Delete finalizes with DELETED / DELETED.

If the final write fails, the recovery utility verifies whether
the expected state has already been persisted.

Unresolved failures require reconciliation. No automatic
reconciliation process or cross-service atomic transaction
is currently implemented.

The Worker upgrade is locally complete; dynamic schedule activation awaits AWS integration.

## 15. Execution Storage and Ownership - Week 2
<!-- task6-docs -->

TaskSchedulingExecutions retains partition key jobId and sort key executionKey.
The Worker uses an executionId derived by SHA-256 from normalized lowercase
jobId + "#" + normalized scheduledAt (UTC ISO milliseconds). executionKey
is scheduledAt + "#" + executionId. schedulerExecutionId is delivery metadata,
not the logical deduplication key.

A conditional Put claims a record in RUNNING state. Subsequent conditional
updates check ownership, revision and expected state. RUNNING and RETRYING
are intermediate states; SUCCESS and FAILED are terminal states.
A terminal duplicate is not replayed. Stale or unconfirmed execution state
requires reconciliation.

New metadata includes jobVersion, schedulerExecutionId, endpoint, httpMethod,
retryCount, ownerToken, revision and updatedAt. ownerToken and revision are
internal concurrency metadata. Existing execution timing and result fields
remain in use. TTL/expiresAt remains a design option; retention automation is
not implemented by Task 6.

No key schema change, new index or DemoReports table is required.
The report demo returns synthetic data. Exactly-once HTTP side effects,
automatic reconciliation and atomic DynamoDB/SQS transactions are not guaranteed.
