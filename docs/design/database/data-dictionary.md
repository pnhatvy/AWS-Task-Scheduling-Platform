
# Data Dictionary

## 1. Quy ước kiểu dữ liệu

| Ký hiệu | Kiểu dữ liệu DynamoDB |
|---|---|
| S | String |
| N | Number |
| BOOL | Boolean |
| M | Map |
| L | List |
| NULL | Null |

## 2. Bảng TaskSchedulingJobs

| Trường | Kiểu | Bắt buộc | Mô tả |
|---|---|---|---|
| jobId | S | Có | UUID, Partition Key |
| name | S | Có | Tên tác vụ |
| description | S | Không | Mô tả tác vụ |
| endpoint | S | Có | HTTP endpoint được phép |
| httpMethod | S | Có | HTTP Method |
| requestBody | M | Không | Nội dung JSON gửi đi |
| scheduleExpression | S | Có | Cron hoặc Rate Expression |
| timezone | S | Có | Múi giờ thực thi |
| status | S | Có | Trạng thái Job |
| scheduleName | S | Có | Tên EventBridge Schedule |
| scheduleGroup | S | Có | Tên Schedule Group |
| scheduleArn | S | No | EventBridge Schedule ARN when available |
| scheduleState | S | Yes* | Last recorded schedule state |
| retryPolicy | M | Có | Chính sách retry |
| timeoutMs | N | Có | HTTP timeout |
| version | N | Có | Phiên bản dữ liệu |
| createdAt | S | Có | Thời gian tạo |
| updatedAt | S | Có | Thời gian cập nhật |
| deletedAt | S | Không | Thời gian xóa logic |
| lastError | S | Không | Lỗi đồng bộ gần nhất |

## 3. Retry Policy

| Trường | Kiểu | Mô tả |
|---|---|---|
| maxRetries | N | Số lần thử lại tối đa |
| baseDelayMs | N | Thời gian chờ cơ sở |

maxRetries không bao gồm lần thực thi đầu tiên.

Ví dụ maxRetries = 2 tương ứng tối đa 3 lần thực hiện HTTP request.

## 4. Bảng TaskSchedulingExecutions

| Trường | Kiểu | Bắt buộc | Mô tả |
|---|---|---|---|
| jobId | S | Có | Partition Key |
| executionKey | S | Có | Sort Key |
| executionId | S | Có | Định danh lượt thực thi |
| scheduledAt | S | Có | Thời điểm dự kiến |
| startedAt | S | Có | Thời điểm bắt đầu |
| finishedAt | S | Không | Thời điểm kết thúc |
| status | S | Có | Trạng thái thực thi |
| httpStatusCode | N | Không | HTTP Status Code |
| attemptCount | N | Có | Tổng số lần thực hiện request |
| durationMs | N | Không | Tổng thời gian xử lý |
| scheduleDelayMs | N | Có | Độ trễ bắt đầu thực thi |
| errorCode | S | Không | Mã lỗi |
| errorMessage | S | Không | Nội dung lỗi |
| expiresAt | N | Không | Unix Timestamp tính bằng giây cho TTL |

## 5. Bảng TaskFlowDemoReports

| Trường | Kiểu | Bắt buộc | Mô tả |
|---|---|---|---|
| reportId | S | Có | Partition Key |
| reportType | S | Có | Loại báo cáo |
| reportData | M | Có | Nội dung báo cáo giả lập |
| idempotencyKey | S | Có | Khóa kiểm soát xử lý trùng |
| createdAt | S | Có | Thời gian tạo |

Nếu triển khai bảng này, reportId có thể được xác định từ idempotencyKey để hỗ trợ Conditional Write và hạn chế tạo báo cáo trùng lặp.

## 6. Giá trị trạng thái

### Job Status

- CREATING
- ACTIVE
- UPDATING
- PAUSED
- DELETING
- DELETED
- ERROR

### Execution Status

- RUNNING
- RETRYING
- SUCCESS
- FAILED

## 7. Ràng buộc dữ liệu đề xuất

| Trường | Ràng buộc |
|---|---|
| name | Từ 1 đến 100 ký tự |
| description | Tối đa 500 ký tự |
| endpoint | HTTPS và thuộc danh sách được phép |
| httpMethod | GET hoặc POST trong Phase 1 |
| timezone | Múi giờ IANA hợp lệ |
| scheduleExpression | Biểu thức EventBridge hợp lệ |
| timeoutMs | Từ 1000 đến 10000 ms |
| maxRetries | Từ 0 đến 2 |
| baseDelayMs | Từ 500 đến 2000 ms |
| version | Số nguyên dương |
| attemptCount | Số nguyên không âm |
| durationMs | Số không âm |
| requestBody | Tối đa 16 KB |

Các giới hạn trên là chính sách ứng dụng đề xuất nhằm kiểm soát tài nguyên, không phải giới hạn tối đa của AWS.

## 8. Quy ước thời gian

- Sử dụng ISO 8601 UTC cho dữ liệu thời gian.
- Chuyển đổi múi giờ tại giao diện người dùng.
- Sử dụng Asia/Ho_Chi_Minh làm múi giờ mặc định.
- Sử dụng milliseconds cho thời lượng xử lý.
- Sử dụng Unix Timestamp tính bằng giây cho DynamoDB TTL.

## 9. Quy ước đặt tên

- Tên bảng: PascalCase.
- Tên thuộc tính: camelCase.
- Giá trị trạng thái: UPPER_SNAKE_CASE.
- Định danh Job: UUID.
- Tên Schedule: job-{jobId}.
- Tên Schedule Group: task-scheduling-group.

## 10. Schedule State - Week 2

| Value | Description |
|---|---|
| UNKNOWN | Schedule state is not confirmed |
| DISABLED | Schedule is configured but cannot trigger the Worker |
| ENABLED | Reserved for subsequent schedule activation |
| DELETED | Schedule deletion has been completed |

* scheduleState is initialized for newly created Jobs.
  Older records may not contain this attribute.

scheduleArn is optional and is stored after successful schedule
creation or update. It may remain in a soft-deleted record.

These attributes are application metadata, not live AWS status.

## 11. Worker Execution Attributes - Week 2
<!-- task6-docs -->

Additional execution attributes used by Task 6:

| Attribute | DynamoDB type | Meaning |
|---|---|---|
| jobVersion | N | Version of Job configuration loaded by Worker |
| schedulerExecutionId | S | Scheduler delivery metadata |
| endpoint | S | Validated team-owned HTTP endpoint |
| httpMethod | S | GET or POST |
| retryCount | N | Retry counter |
| ownerToken | S | Internal ownership token (UUID) |
| revision | N | Internal conditional-update revision |
| updatedAt | S | UTC ISO last update timestamp |

For new Worker records executionId is a SHA-256 hex digest and executionKey is
the UTC ISO scheduledAt followed by "#" and executionId. Older foundation
records may use different conventions. httpStatusCode may be null when no
HTTP response is received; scheduleDelayMs can be negative due to clock offset.
attemptCount tracks recorded/reserved attempts, not a guaranteed count of
requests delivered to a remote endpoint.

ownerToken and revision are not intended as public API fields.
requestBody and responseBody are not persisted in execution history.
