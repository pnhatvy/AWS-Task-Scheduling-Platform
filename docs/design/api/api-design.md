
# REST API Design

## 1. Tổng quan

Hệ thống sử dụng REST API thông qua Amazon API Gateway HTTP API và AWS Lambda.

API cung cấp các chức năng quản lý tác vụ, cấu hình lịch thực thi, truy vấn lịch sử và kiểm thử HTTP endpoint.

## 2. Quy ước chung

- Protocol: HTTPS.
- Data Format: JSON.
- API Version: v1.
- Base Path: /api/v1.
- Character Encoding: UTF-8.
- Field Naming: camelCase.
- Timestamp: ISO 8601 UTC.
- Pagination: Cursor-based.
- Authentication: Cần xác minh phương án phù hợp với AWS Learner Lab.

## 3. Danh sách API

### Job Management

| Method | Endpoint | Chức năng |
|---|---|---|
| POST | /jobs | Tạo Job |
| GET | /jobs | Danh sách Job |
| GET | /jobs/{jobId} | Chi tiết Job |
| PATCH | /jobs/{jobId} | Cập nhật Job |
| DELETE | /jobs/{jobId} | Xóa Job |

### Execution History

| Method | Endpoint | Chức năng |
|---|---|---|
| GET | /jobs/{jobId}/executions | Lịch sử thực thi |
| GET | /jobs/{jobId}/executions/{executionKey} | Chi tiết lượt thực thi |

### Optional Features

| Method | Endpoint | Chức năng |
|---|---|---|
| POST | /jobs/{jobId}/pause | Tạm dừng Job |
| POST | /jobs/{jobId}/resume | Tiếp tục Job |
| POST | /jobs/{jobId}/run | Thực thi thủ công |
| GET | /dashboard/stats | Thống kê hệ thống |

Các chức năng bổ sung được triển khai nếu tiến độ Phase 1 cho phép.

## 4. Response Format

### Success Response

```json
{
  "success": true,
  "data": {}
}
```

### Error Response

```json
{
  "success": false,
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "Invalid request data"
  }
}
```

### Pagination Response

```json
{
  "success": true,
  "data": {
    "items": [],
    "nextCursor": null
  }
}
```

## 5. Create Job

### Endpoint

POST /api/v1/jobs

### Request Body

```json
{
  "name": "Daily Sales Report",
  "description": "Generate a daily report",
  "endpoint": "https://example.invalid/demo/reports",
  "httpMethod": "POST",
  "requestBody": {
    "reportType": "daily-sales"
  },
  "scheduleExpression": "cron(0 7 * * ? *)",
  "timezone": "Asia/Ho_Chi_Minh",
  "timeoutMs": 5000,
  "retryPolicy": {
    "maxRetries": 2,
    "baseDelayMs": 1000
  }
}
```

### Success Response

HTTP 201 Created

```json
{
  "success": true,
  "data": {
    "jobId": "550e8400-e29b-41d4-a716-446655440000",
    "status": "ACTIVE",
    "scheduleState": "DISABLED",
    "version": 2
  }
}
```

Chỉ trả về thành công sau khi Job và Schedule đã được tạo thành công.

## 6. List Jobs

GET /api/v1/jobs?limit=20&cursor=...

- Hỗ trợ phân trang.
- Không hiển thị Job có trạng thái DELETED theo mặc định.
- Trả về danh sách cấu hình Job.
- Không đảm bảo thứ tự thời gian khi sử dụng DynamoDB Scan.

Success Status: 200 OK.

## 7. Get Job Detail

GET /api/v1/jobs/{jobId}

Trả về cấu hình chi tiết của Job.

Success Status: 200 OK.

Nếu Job không tồn tại, trả về 404 Not Found.

## 8. Update Job

PATCH /api/v1/jobs/{jobId}

### Request Body

```json
{
  "name": "Updated Sales Report",
  "scheduleExpression": "rate(10 minutes)",
  "version": 2
}
```

Hệ thống kiểm tra version trước khi cập nhật.

Nếu lịch thực thi thay đổi, cấu hình EventBridge Scheduler phải được đồng bộ tương ứng.

Success Status: 200 OK.

Nếu version không phù hợp, trả về 409 Conflict.

## 9. Delete Job

DELETE /api/v1/jobs/{jobId}

- Kiểm tra Job tồn tại.
- Chuyển trạng thái sang DELETING.
- Xóa EventBridge Schedule.
- Chuyển trạng thái sang DELETED.
- Giữ lại lịch sử thực thi.

Success Status: 204 No Content.

## 10. List Job Executions

GET /api/v1/jobs/{jobId}/executions?limit=20

Hỗ trợ:

- Phân trang.
- Sắp xếp lịch sử mới nhất trước.
- Truy vấn theo jobId.
- Hiển thị trạng thái và kết quả thực thi.

Success Status: 200 OK.

## 11. Get Execution Detail

GET /api/v1/jobs/{jobId}/executions/{executionKey}

executionKey cần được URL encode khi truyền qua URL.

Trả về thông tin chi tiết lượt thực thi:

- Execution ID.
- Scheduled Time.
- Start Time.
- Finish Time.
- Execution Status.
- HTTP Status Code.
- Attempt Count.
- Duration.
- Schedule Delay.
- Error Information.

Success Status: 200 OK.

## 12. Demo API

Demo API cung cấp các endpoint thuộc quyền sở hữu của nhóm.

| Method | Endpoint | Chức năng |
|---|---|---|
| GET | /demo/health | Trả về HTTP 200 |
| GET | /demo/error | Giả lập HTTP 500 |
| GET | /demo/unstable | Giả lập lỗi tạm thời |
| GET | /demo/timeout | Giả lập timeout |
| POST | /demo/reports | Tạo báo cáo giả lập |
| GET | /demo/reports | Danh sách báo cáo |

Endpoint unstable cần có cơ chế kiểm thử xác định được lần thất bại và lần thành công.

Endpoint reports là chức năng bổ sung.

## 13. API Security

- Chỉ sử dụng HTTPS.
- Kiểm tra dữ liệu bằng Zod.
- Kiểm soát quyền truy cập API quản lý.
- Kiểm tra endpoint theo allowlist.
- Giới hạn request body.
- Giới hạn tần suất tạo và thực thi Job.
- Không trả về AWS Credentials hoặc Stack Trace.
- Kiểm soát CORS theo frontend origin.

## 14. Kết luận

REST API được thiết kế để đáp ứng các chức năng bắt buộc của Phase 1.

Các endpoint và cấu trúc dữ liệu sẽ được triển khai, kiểm thử và điều chỉnh trên AWS Learner Lab.

## 15. Dynamic Schedule Management - Week 2

- Scheduler Service implements CreateSchedule, UpdateSchedule
  and DeleteSchedule using AWS SDK v3.
- Job responses include scheduleState and scheduleArn when available.
- ACTIVE indicates successful Job finalization.
- DISABLED indicates that the schedule cannot trigger the Worker.
- Schedule creation and updates currently use DISABLED.
- Schedule activation is deferred until AWS system integration.
- Deleting an already absent schedule is treated as successful.
- Job deletion preserves execution history.
- AWS integration testing remains pending.

## 16. Worker and Demo API - Week 2
<!-- task6-docs -->

The Demo API is separate from the management API under /api/v1.
The following routes are implemented locally:

| Method | Route | Behavior |
|---|---|---|
| GET | /health, /demo/health | 200 |
| GET | /error, /demo/error | 500 |
| GET | /demo/unstable | Deterministic 503 |
| GET | /demo/timeout | Responds after a 12-second delay |
| GET | /demo/reports | Synthetic report list |
| POST | /demo/reports | 200 for valid JSON and a valid Idempotency-Key |

The POST demo validates a 64-character hexadecimal idempotency key and
bounds the body to 16 KiB (400 invalid input, 413 oversized body,
415 unsupported content type). It does not implement durable deduplication
or report persistence. The unstable endpoint always fails with 503; it
does not alternate between failures and successes.

Execution history storage now includes job version, scheduler delivery
metadata, HTTP method, endpoint, retry and attempt counts. The Execution
History API is still planned; these fields describe persisted data and the
proposed public schema, not a deployed API.

This section supersedes earlier Demo API behavior descriptions.
