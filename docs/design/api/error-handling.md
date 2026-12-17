
# Error Handling

## 1. Mục tiêu

Hệ thống sử dụng cơ chế xử lý lỗi thống nhất nhằm đảm bảo khả năng theo dõi, phục hồi và phân tích lỗi trong kiến trúc Serverless.

## 2. HTTP Status Codes

| Status | Ý nghĩa |
|---|---|
| 200 | Thao tác thành công |
| 201 | Tạo tài nguyên thành công |
| 204 | Xóa thành công, không có response body |
| 400 | Request không hợp lệ |
| 401 | Chưa xác thực |
| 403 | Không có quyền truy cập |
| 404 | Không tìm thấy tài nguyên |
| 409 | Xung đột dữ liệu |
| 429 | Vượt giới hạn request |
| 500 | Lỗi nội bộ hệ thống |
| 502 | Lỗi từ dịch vụ phụ thuộc |
| 503 | Dịch vụ tạm thời không khả dụng |
| 504 | Vượt thời gian chờ |

## 3. Application Error Codes

| Error Code | HTTP Status | Mô tả |
|---|---|---|
| VALIDATION_ERROR | 400 | Dữ liệu không hợp lệ |
| INVALID_SCHEDULE | 400 | Biểu thức lịch không hợp lệ |
| INVALID_CURSOR | 400 | Cursor không hợp lệ |
| UNAUTHORIZED | 401 | Chưa xác thực |
| FORBIDDEN | 403 | Không có quyền |
| ENDPOINT_NOT_ALLOWED | 403 | Endpoint không được phép |
| JOB_NOT_FOUND | 404 | Không tìm thấy Job |
| ROUTE_NOT_FOUND | 404 | Không tìm thấy API route |
| EXECUTION_NOT_FOUND | 404 | Không tìm thấy Execution |
| VERSION_CONFLICT | 409 | Xung đột phiên bản |
| INVALID_JOB_STATE | 409 | Trạng thái Job không hợp lệ |
| JOB_LIMIT_EXCEEDED | 429 | Vượt giới hạn số Job |
| RATE_LIMIT_EXCEEDED | 429 | Vượt giới hạn request |
| DATABASE_ERROR | 500 | Lỗi cơ sở dữ liệu |
| SCHEDULER_ERROR | 502 | Lỗi EventBridge Scheduler |
| SERVICE_UNAVAILABLE | 503 | Dịch vụ không khả dụng |
| INTERNAL_ERROR | 500 | Lỗi nội bộ |

## 4. Execution Error Codes

| Error Code | Mô tả |
|---|---|
| HTTP_TIMEOUT | HTTP request vượt timeout |
| NETWORK_ERROR | Lỗi kết nối |
| HTTP_CLIENT_ERROR | HTTP 4xx |
| HTTP_SERVER_ERROR | HTTP 5xx |
| HTTP_UNEXPECTED_STATUS | HTTP status không mong đợi |
| RETRY_EXHAUSTED | Đã hết số lần retry |
| SCHEDULER_DELIVERY_FAILED | Scheduler không chuyển giao được sự kiện |
| LAMBDA_EXECUTION_FAILED | Lambda thực thi thất bại |
| JOB_INACTIVE | Job không còn hoạt động |

Execution Error Code được lưu trong lịch sử hoặc thông điệp lỗi, không nhất thiết tương ứng với HTTP Status của API quản lý.

## 5. Error Response Format

```json
{
  "success": false,
  "error": {
    "code": "INVALID_SCHEDULE",
    "message": "Invalid schedule expression",
    "requestId": "example-request-id"
  }
}
```

## 6. Retry Strategy

| Trường hợp | Retry |
|---|---|
| HTTP 400 | Không |
| HTTP 401 | Không |
| HTTP 403 | Không |
| HTTP 404 | Không |
| HTTP 429 | Có |
| HTTP 500 | Có |
| HTTP 502 | Có |
| HTTP 503 | Có |
| HTTP 504 | Có |
| Network Error | Có |
| Timeout | Có |

Retry đối với POST chỉ được thực hiện khi endpoint hỗ trợ Idempotency Key.

Worker sử dụng Exponential Backoff và giới hạn tổng thời gian thực thi.

## 7. Scheduler Delivery Failure

EventBridge Scheduler chịu trách nhiệm retry khi không thể chuyển giao sự kiện đến Lambda.

Sau khi vượt giới hạn retry hoặc thời gian lưu sự kiện, Scheduler gửi sự kiện thất bại đến SQS DLQ.

Lỗi chuyển giao không đồng nghĩa với lỗi HTTP request.

## 8. HTTP Execution Failure

Worker Lambda chịu trách nhiệm xử lý lỗi HTTP.

Quy trình:

1. Thực hiện HTTP request.
2. Kiểm tra kết quả.
3. Xác định lỗi có được retry hay không.
4. Retry nếu phù hợp.
5. Ghi kết quả cuối cùng vào DynamoDB.
6. Gửi thông tin lỗi đến SQS DLQ nếu thất bại.
7. Ghi CloudWatch Logs.

## 9. Lambda Asynchronous Failure

Lỗi bất đồng bộ của Lambda cần được xử lý riêng với Scheduler Delivery Failure.

Cần cấu hình retry và failure destination phù hợp để tránh retry chồng chéo.

Worker không chủ động throw lỗi chỉ để kích hoạt Lambda retry sau khi đã xử lý và ghi nhận HTTP failure thành công.

## 10. Application DLQ Message

Ví dụ thông điệp do Worker tạo:

```json
{
  "source": "WORKER",
  "jobId": "example-job-id",
  "executionKey": "2026-12-12T00:00:00Z#run-001",
  "errorCode": "RETRY_EXHAUSTED",
  "httpStatusCode": 503,
  "attemptCount": 3,
  "failedAt": "2026-12-12T00:00:10Z"
}
```

Thông điệp từ Scheduler hoặc Lambda failure destination có cấu trúc do AWS quy định và cần được phân biệt với thông điệp do Worker tạo.

## 11. Logging Strategy

CloudWatch Logs sử dụng Structured Logging.

Các trường đề xuất:

- timestamp
- level
- requestId
- jobId
- executionId
- event
- message
- errorCode
- durationMs

Log Levels:

- INFO: Hoạt động thông thường.
- WARN: Retry hoặc lỗi có thể phục hồi.
- ERROR: Thao tác thất bại.

## 12. Data Consistency

Khi DynamoDB và EventBridge Scheduler không đồng bộ:

- Ghi nhận trạng thái ERROR.
- Ghi thông tin lỗi vào CloudWatch.
- Thực hiện compensation nếu có thể.
- Cho phép xử lý lại có kiểm soát.
- Không trả về kết quả thành công giả.

Nếu việc lưu kết quả hoặc gửi DLQ thất bại, cần ghi nhận và xử lý lại để hạn chế mất thông tin.

## 13. Security

- Không trả về Stack Trace cho client.
- Không ghi AWS Credentials vào log.
- Không lưu Authorization Header trong DLQ.
- Giới hạn kích thước errorMessage.
- Không ghi toàn bộ HTTP response nếu chứa dữ liệu nhạy cảm.

## 14. Kết luận

Cơ chế xử lý lỗi phân biệt ba nhóm chính:

- Scheduler Delivery Failure.
- HTTP Execution Failure.
- Lambda Asynchronous Failure.

Thiết kế cần được kiểm chứng thông qua các kịch bản kiểm thử thực tế trên AWS Learner Lab.

## 15. Kết quả triển khai Week 2 - Job Management API

- Sử dụng AppError để chuẩn hóa lỗi nghiệp vụ.
- Ánh xạ Application Error Code sang HTTP Status Code.
- Sử dụng Response Utility thống nhất cho các API.
- requestId được đặt bên trong đối tượng error khi có giá trị.
- HTTP 204 không chứa response body.
- Không trả về Stack Trace hoặc thông tin lỗi nội bộ cho client.
- Lambda Handler trả về ROUTE_NOT_FOUND đối với route không được hỗ trợ.
- Lỗi đồng bộ Scheduler được ghi nhận bằng trạng thái ERROR.
- Ambiguous final database writes are verified through Job finalization recovery instead of blind schedule deletion.
- Cơ chế phục hồi trạng thái trung gian chưa được triển khai đầy đủ.
- Scheduler Service uses AWS SDK v3; AWS integration testing remains pending.

## 16. Scheduler Error Mapping

| AWS exception | Application error | HTTP |
|---|---|---|
| AccessDeniedException | SERVICE_UNAVAILABLE | 503 |
| ThrottlingException | SERVICE_UNAVAILABLE | 503 |
| InternalServerException | SERVICE_UNAVAILABLE | 503 |
| ServiceQuotaExceededException | SERVICE_UNAVAILABLE | 503 |
| Other unmapped errors | SCHEDULER_ERROR | 502 |
| ResourceNotFoundException during delete | Successful deletion | 204 |

Existing AppError instances retain their original error code.

Scheduler failures attempt to persist ERROR and UNKNOWN states.
If error persistence fails, the original mapped error is preserved
and a diagnostic message is logged.

## 17. Job Finalization Recovery

After a failed final database write, the recovery utility reads
the current Job and verifies:

- Expected version.
- Expected Job status.
- Expected scheduleState.
- Expected scheduleArn.

If all values match, the finalized record is accepted.

If verification fails, the original error is propagated and
a reconciliation-required message is logged.

This mechanism does not query the actual AWS schedule state,
perform automatic reconciliation or guarantee atomic updates
across DynamoDB and EventBridge Scheduler.

## 18. Worker Error Handling - Week 2
<!-- task6-docs -->

| Category | Codes / handling |
|---|---|
| HTTP | HTTP_TIMEOUT, NETWORK_ERROR, HTTP_CLIENT_ERROR, HTTP_SERVER_ERROR, HTTP_UNEXPECTED_STATUS |
| Retry | RETRY_EXHAUSTED, EXECUTION_TIME_BUDGET_EXCEEDED |
| Event and Job | INVALID_EVENT, JOB_NOT_FOUND, JOB_INACTIVE, INVALID_JOB_CONFIGURATION, ENDPOINT_NOT_ALLOWED |
| Persistence and delivery | DATABASE_ERROR, EXECUTION_INTERRUPTED, DLQ_DELIVERY_FAILED |
| Infrastructure delivery | SCHEDULER_DELIVERY_FAILED, LAMBDA_EXECUTION_FAILED |

These codes include reserved classifications; not every code is persisted by
every path. Malformed events are rejected; absent or inactive Jobs are skipped.
Infrastructure errors are logged with sanitized metadata and propagated where
appropriate.

Worker failures are persisted before application DLQ delivery. Message fields
include source (WORKER), schemaVersion (1), jobId, executionKey, executionId,
status, scheduledAt, httpStatusCode, attemptCount, errorCode and failedAt.
Message attributes include Source and ErrorCode. No request/response body is
included.

DELIVERED means SQS acknowledged the send, not that a consumer received it.
UNCONFIRMED indicates unverified delivery and is logged. There is no durable
outbox or automatic DLQ reconciliation. SQS may deliver duplicates.
Scheduler delivery retries and Worker HTTP retries are distinct mechanisms.

The local implementation is tested with mocks; live AWS failure behavior
remains to be verified.
