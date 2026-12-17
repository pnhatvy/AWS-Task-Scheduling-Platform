
# Business Rules

## 1. Quy tắc quản lý Job

- Mỗi Job có một jobId duy nhất.
- jobId được tạo bởi backend.
- Tên Job không được để trống.
- Tên Job có tối đa 100 ký tự.
- Mô tả có tối đa 500 ký tự.
- Mỗi Job có một EventBridge Schedule tương ứng.
- Schedule Name được tạo từ jobId.
- Chỉ Job ở trạng thái ACTIVE được thực thi.
- Job đã xóa không được kích hoạt lại.
- Lịch sử thực thi được giữ lại khi xóa Job.

## 2. Quy tắc HTTP Request

- Chỉ hỗ trợ GET và POST trong Phase 1.
- Endpoint phải sử dụng HTTPS.
- Endpoint phải thuộc allowlist của hệ thống.
- Không cho phép gọi endpoint của bên thứ ba.
- Không tự động theo HTTP redirect.
- GET không sử dụng requestBody.
- POST hỗ trợ JSON requestBody.
- Request Body có kích thước tối đa 16 KB.
- Timeout từ 1000 đến 10000 milliseconds.
- Timeout mặc định là 5000 milliseconds.

## 3. Quy tắc lập lịch

- Hỗ trợ Rate Expression và Cron Expression.
- Biểu thức phải hợp lệ theo EventBridge Scheduler.
- Múi giờ mặc định là Asia/Ho_Chi_Minh.
- Tần suất tối thiểu đề xuất là một phút.
- Flexible Time Window được tắt để phục vụ đánh giá độ trễ.
- Không cam kết thực thi chính xác đến từng giây.
- Mỗi Schedule phải liên kết với Job tương ứng.
- Schedule không được hoạt động khi Job đã bị xóa.

## 4. Quy tắc tạo Job

- Kiểm tra dữ liệu đầu vào.
- Kiểm tra endpoint.
- Tạo bản ghi với trạng thái CREATING.
- Tạo EventBridge Schedule.
- Chuyển trạng thái sang ACTIVE khi thành công.
- Chuyển trạng thái sang ERROR nếu đồng bộ thất bại.
- Thực hiện compensation khi cần thiết.
- Không trả về HTTP 201 nếu Schedule chưa được tạo thành công.

## 5. Quy tắc cập nhật Job

- Job phải tồn tại.
- Không cập nhật Job đã bị xóa.
- Client phải cung cấp version hiện tại.
- Backend sử dụng Conditional Write.
- Version được tăng sau khi cập nhật.
- Thay đổi lịch phải được đồng bộ với Scheduler.
- Nếu đồng bộ thất bại, cần phục hồi cấu hình hoặc ghi nhận trạng thái ERROR.

## 6. Quy tắc xóa Job

- Sử dụng Soft Delete.
- Chuyển Job sang trạng thái DELETING.
- Xóa Schedule tương ứng.
- Chuyển Job sang trạng thái DELETED.
- Ghi nhận deletedAt.
- Giữ lại Execution History.
- Worker phải kiểm tra trạng thái Job trước khi gửi HTTP request.

## 7. Quy tắc thực thi

- Mỗi lượt thực thi có một executionKey ổn định.
- executionKey được xác định từ định danh lượt chạy logic.
- Worker đọc cấu hình Job trước khi thực thi.
- Worker kiểm tra endpoint và trạng thái Job.
- Ghi nhận thời gian dự kiến và thời gian bắt đầu.
- HTTP 2xx được xem là thành công.
- HTTP ngoài khoảng 2xx được xử lý theo chính sách lỗi.
- Kết quả cuối cùng được lưu vào DynamoDB.
- Không lưu toàn bộ response body nếu không cần thiết.

## 8. Quy tắc Retry

- maxRetries mặc định là 2.
- maxRetries tối thiểu là 0.
- maxRetries tối đa là 2.
- Tổng số HTTP request tối đa là 3.
- baseDelayMs mặc định là 1000.
- Sử dụng Exponential Backoff.
- Retry đối với lỗi kết nối, timeout, HTTP 429, 500, 502, 503 và 504.
- Không retry các lỗi dữ liệu đầu vào.
- Không retry HTTP 400, 401, 403 và 404.
- Chỉ retry POST khi endpoint hỗ trợ Idempotency Key.

Công thức:

delay = baseDelayMs * 2^(retryIndex - 1)

Ví dụ:

- Retry lần 1: 1000 ms.
- Retry lần 2: 2000 ms.

## 9. Quy tắc Dead Letter Queue

- Scheduler Delivery Failure được xử lý bằng Scheduler Retry Policy và DLQ.
- HTTP Execution Failure được xử lý bởi Worker.
- Khi hết retry, Worker ghi trạng thái FAILED và gửi thông tin lỗi đến DLQ.
- Lambda Asynchronous Failure cần được cấu hình riêng.
- Thông điệp lỗi phải có thông tin nhận diện nguồn lỗi.
- Không lưu Credentials hoặc dữ liệu nhạy cảm trong DLQ.

## 10. Quy tắc Idempotency

- Sử dụng executionKey ổn định cho cùng một lượt chạy.
- Sử dụng Conditional Write khi tạo Execution.
- Không thực thi lại một lượt chạy đã hoàn thành thành công.
- Bản ghi RUNNING bị gián đoạn cần có cơ chế phục hồi.
- Demo API sử dụng Idempotency Key cho thao tác tạo dữ liệu.
- Không cam kết Exactly-once Execution.

## 11. Quy tắc phân trang

- Limit mặc định là 20.
- Limit tối đa là 100.
- Cursor phải được kiểm tra tính hợp lệ.
- Lịch sử thực thi được sắp xếp mới nhất trước.
- Danh sách Job không đảm bảo thứ tự khi sử dụng Scan.

## 12. Quy tắc bảo mật

- Chỉ sử dụng tài nguyên AWS được phép.
- Sử dụng LabRole có sẵn.
- Không lưu AWS Credentials trong GitHub.
- Không công khai API quản lý chưa được bảo vệ.
- Không ghi dữ liệu nhạy cảm vào CloudWatch Logs.
- Chỉ thực thi HTTP endpoint thuộc quyền sở hữu của nhóm.

## 13. Quy tắc kiểm soát tài nguyên

- Giới hạn số lượng Job đang hoạt động.
- Giới hạn tần suất thực thi.
- Giới hạn số lần retry.
- Theo dõi ngân sách AWS Learner Lab.
- Dọn dẹp tài nguyên sau mỗi phiên làm việc.

Giới hạn số Job hoạt động ban đầu đề xuất là 10 và có thể điều chỉnh sau khi kiểm tra môi trường thực tế.

## 14. Phạm vi triển khai

Các chức năng bắt buộc được ưu tiên trong Phase 1.

Pause, Resume, Manual Run, Dashboard Statistics và Demo Reports được triển khai bổ sung nếu tiến độ cho phép.

## 15. Quy tắc triển khai Job Management API - Week 2

- Job được khởi tạo với version bằng 1 và trạng thái CREATING.
- Version tăng 1 sau mỗi lần cập nhật bản ghi thành công.
- Job được tạo thành công có trạng thái ACTIVE và version bằng 2.
- Chỉ cho phép cập nhật Job đang ở trạng thái ACTIVE.
- PATCH thành công tăng version hai lần thông qua trạng thái UPDATING.
- Cho phép xóa Job ở trạng thái ACTIVE, PAUSED hoặc ERROR.
- Khi chuyển HTTP Method từ POST sang GET, requestBody cũ được loại bỏ.
- Không chấp nhận requestBody mới đối với HTTP Method GET.
- Giới hạn Job ACTIVE mặc định là 10, cấu hình qua MAX_ACTIVE_JOBS.
- Kiểm tra giới hạn Job hiện tại chưa bảo đảm tính nguyên tử khi có nhiều request đồng thời.
- Kiểm tra Cron Expression tại backend mới ở mức cơ bản.
- EventBridge Scheduler chịu trách nhiệm xác thực biểu thức lịch đầy đủ.
- Scheduler Service implements AWS SDK v3 commands for dynamic schedules.
- Kiểm thử Job Service sử dụng Mock Repository và Mock Scheduler.
- Chưa triển khai Job Management API lên AWS Learner Lab.

## 16. Dynamic Schedule Management Rules

### Schedule identity

- Schedule name: job-{jobId}.
- Schedule group: task-scheduling-group by default.
- Create client token: jobId.
- Update client token: jobId-version.
- Delete client token: delete-jobId.
- Only us-east-1 and us-west-2 are supported.
- Worker, LabRole and DLQ ARNs must belong to the same account.
- Worker and DLQ ARNs must match the configured region.

### Job and schedule states

| Operation | Intermediate state | Final state |
|---|---|---|
| Create | CREATING / UNKNOWN | ACTIVE / DISABLED |
| Update | UPDATING / UNKNOWN | ACTIVE / DISABLED |
| Delete | DELETING / UNKNOWN | DELETED / DELETED |
| Scheduler failure | Intermediate state | ERROR / UNKNOWN if persisted |

- Job status and schedule state are separate attributes.
- ACTIVE does not imply that the schedule is ENABLED.
- The current builder always creates or updates DISABLED schedules.
- ENABLED is reserved for subsequent Worker integration.
- Scheduler delivery retry is separate from HTTP execution retry.
- Finalization recovery verifies the stored version, status,
  scheduleState and scheduleArn.
- An ambiguous database failure must not trigger blind schedule deletion.
- Automatic reconciliation is not yet implemented.

## 17. Worker Execution Rules - Week 2
<!-- task6-docs -->

These rules supersede the earlier proposed Worker retry and idempotency rules.

- Event fields: jobId (UUID), scheduledAt (UTC ISO timestamp), and
  schedulerExecutionId (nonempty string, at most 256 characters).
- Only ACTIVE / ENABLED Jobs with valid configuration are executed.
  Missing or inactive Jobs are skipped without an HTTP request or DLQ entry.
- Execution identity uses the normalized jobId and scheduledAt, not the
  scheduler delivery ID.
- Conditional claims prevent concurrent processing of one execution key.
  Completed or running duplicates are skipped. Stale claims (120 seconds
  or older) or uncertain outcomes require reconciliation, not automatic replay.
- GET may retry network errors, timeouts, 429, 500, 502, 503 and 504.
  Other HTTP statuses do not qualify. POST is attempted at most once;
  the Idempotency-Key is stable but is not an exactly-once guarantee.
- maxRetries: 0-2 (default 2); timeoutMs: 1000-10000 (default 5000);
  baseDelayMs: 500-2000 (default 1000).
- Backoff is bounded by the remaining Lambda time budget, with a 10-second
  reserve heuristic. No Retry-After or jitter implementation.
- Redirects are not followed; redirect failures may be classified as network
  failures. Request and response bodies are not saved in execution history.
- FAILED must be persisted before sending the application DLQ message.
- attemptCount can include an attempt reserved before the HTTP request.
- Schedule activation is deferred to AWS system integration.
