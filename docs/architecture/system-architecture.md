# Kiến trúc hệ thống - Week 4

## 1. Phạm vi và mốc kiểm chứng

Task Scheduling Platform là bản Phase 1 của dịch vụ lập lịch gọi HTTP,
triển khai trên AWS Learner Lab tại `us-east-1`, account `411466268282`.
Tài liệu mô tả deployment ngày 2026-12-28 và cập nhật kiểm chứng ngày 2026-12-31;
không xác nhận tài nguyên vẫn đang tồn tại ở mọi thời điểm sau đó.

![Week 4 deployed architecture](diagrams/week4-deployed-architecture.png)

- [Sơ đồ chỉnh sửa bằng draw.io](diagrams/week4-deployed-architecture.drawio).
- [Bản vector SVG](diagrams/week4-deployed-architecture.svg).
- [Thiết kế Phase 1 ban đầu](diagrams/system-architecture.png) là tài liệu lịch sử,
  không phải sơ đồ deployment hiện hành.

Sơ đồ giữ mốc cấu hình 28/12. Ngày 31/12, Demo API được mở rộng từ hai lên tám
routes và bổ sung statement invoke riêng cho POST `/demo/reports` trên cùng API.
Không thêm dịch vụ hoặc Lambda; nhãn Demo endpoints trong hình là ví dụ ở mốc cũ.
Scheduled POST đã được đối chiếu SUCCESS/HTTP 200/1 attempt/0 retries trong DynamoDB;
xem [evidence POST](../../evidence/week-4/12e-POST-AWS-Verified.png).

Các ô tham chiếu Jobs/Executions ở nhiều luồng là cùng hai bảng DynamoDB,
không phải các tài nguyên bổ sung.

## 2. Thành phần đã triển khai

| Thành phần | Trách nhiệm |
|---|---|
| React / TypeScript / Vite | Frontend chạy local tại `http://localhost:5174`, quản lý Jobs và xem lịch sử |
| Amazon Cognito | User pool, public client và Hosted UI; đăng nhập bằng OAuth authorization code flow |
| Management API Gateway HTTP API | Định tuyến CRUD, activation và execution history; JWT authorizer, scope `openid` |
| `task-scheduling-job-api` | Quản lý Job, version và dynamic schedules |
| `task-scheduling-execution-api` | Đọc danh sách và chi tiết execution từ DynamoDB |
| `task-scheduling-worker` | Đọc Job, claim execution, gọi HTTP, retry và ghi kết quả |
| Demo API Gateway HTTP API | Tám Demo routes thuộc nhóm; GET health/error/reports/timeout/unstable và POST `/demo/reports` |
| `task-scheduling-demo-api` | Trả HTTP 200/500 có kiểm soát để kiểm thử |
| `task-scheduling-activation-recovery` Lambda | Khôi phục Job ACTIVATING bị stale bằng conditional claim, token và lease |
| `TaskSchedulingJobs` | Cấu hình và trạng thái Job; GSI `JobStatusUpdatedAtIndex` phục vụ recovery |
| `TaskSchedulingExecutions` | Lịch sử execution; partition key `jobId`, sort key `executionKey` |
| EventBridge Scheduler | Group `task-scheduling-group`, lịch `job-<jobId>` và lịch recovery riêng |
| `task-scheduling-dlq` | SQS nhận application failure và Scheduler delivery failure theo hai cơ chế khác nhau |
| CloudWatch | Năm Lambda log groups, retention 30 ngày; Worker Errors và DLQ visible-message alarms |
| Existing `LabRole` | Lambda execution role và Scheduler target role, tuân thủ Learner Lab |

## 3. Authentication và quản lý Job

1. Frontend chuyển người dùng tới Cognito Hosted UI và nhận callback sau đăng nhập.
2. Frontend gửi access token tới Management HTTP API bằng Bearer authorization.
3. API Gateway kiểm tra JWT và scope trước khi gọi Lambda của route tương ứng.
4. Job API kiểm tra input và endpoint do nhóm sở hữu, ghi Job vào DynamoDB
   và tạo schedule tương ứng ở trạng thái DISABLED.
5. Chỉnh sửa dùng optimistic version checking; stale version bị từ chối HTTP 409.
6. Activation chuyển qua ACTIVATING, bật schedule hiện có, rồi hoàn tất ACTIVE/ENABLED.
   `status: ACTIVE` của Job không tự có nghĩa schedule đã ENABLED.
7. Delete gỡ schedule và đánh dấu Job DELETED; execution history được giữ lại.

Execution API đọc trực tiếp lịch sử theo Job ID. Luồng đọc lịch sử không đi qua Worker.
Frontend đã được kiểm thử local với AWS APIs; chưa xác minh hosted frontend deployment.

## 4. Scheduled execution, retry và DLQ

1. EventBridge Scheduler chuyển sự kiện tới Worker Lambda theo lịch.
2. Worker validate event trước khi đọc Job và claim execution trong DynamoDB.
3. Worker chỉ thực hiện HTTP tới endpoint được cho phép và ghi kết quả từng execution.
4. GET có thể retry lỗi tạm thời theo policy, với exponential backoff;
   POST được thử tối đa một lần để hạn chế tác động lặp.
5. Khi hết retry, execution được ghi FAILED và Worker gửi bản tóm tắt lỗi vào SQS.

Phải phân biệt các tầng lỗi:

- **Scheduler delivery failure:** Scheduler retry việc chuyển giao theo policy;
  nếu thất bại cuối cùng, Scheduler có thể gửi sự kiện tới DLQ đã cấu hình.
  Cấu hình này không đồng nghĩa đã kiểm thử trực tiếp tình huống delivery failure.
- **HTTP execution failure:** Worker nhận sự kiện thành công nhưng HTTP trả lỗi;
  Worker xử lý retry, lưu FAILED và gửi application message vào DLQ.
  Lambda invocation vẫn có thể hoàn tất thành công.
- **Lambda invocation failure:** lỗi không được xử lý làm invocation thất bại,
  được phản ánh vào metric `AWS/Lambda Errors`.
  Sơ đồ không khẳng định đã cấu hình Lambda asynchronous failure destination riêng.

Conditional execution claims hạn chế xử lý trùng. Hệ thống không bảo đảm
exactly-once HTTP execution. Không dùng HTTP 500 làm bằng chứng tự động cho Lambda Errors.

## 5. Automatic activation recovery

Lịch `task-scheduling-activation-recovery` có biểu thức `rate(1 minute)`.
Khi schedule và runtime flag được bật, nó gọi Recovery Lambda định kỳ.
Lambda query GSI tìm Job ACTIVATING quá ngưỡng stale, đọc lại và claim có điều kiện.
Token và lease bảo vệ quyền xử lý; Lambda xác minh danh tính và cấu hình schedule
trước khi enable schedule hiện có và finalize Job về ACTIVE/ENABLED.

Kiểm thử Week 4 dùng fixture stale có kiểm soát: DynamoDB ACTIVATING/ENABLED,
schedule thực tế DISABLED. Recovery tự động khôi phục Job từ version 3 lên 5,
xóa token/lease; log ghi RECOVERED và batch COMPLETED, failedCount 0.
Các lượt sau không còn candidate cần xử lý. Đây không phải bằng chứng cho mọi
tình huống crash, concurrency hoặc mất phản hồi AWS.

Sau test, Job schedules đã được gỡ và recovery schedule đã DISABLED.
Runtime flags activation/recovery vẫn được bật tại mốc kiểm thử;
không nhầm trạng thái runtime này với bootstrap defaults tắt.
Deployment đã được cleanup ngày 01/01/2027. Inspection độc lập xác nhận
21 recorded candidates absent và zero dynamic Job schedules trong phạm vi
state/owned group tại us-east-1. Sơ đồ mô tả kiến trúc đã triển khai và kiểm thử,
không biểu diễn một deployment hiện còn hoạt động.

## 6. Monitoring và bảo mật

- Năm Lambda log groups có retention 30 ngày.
- `task-scheduling-worker-errors`: metric Lambda Errors; ngưỡng 1, period 300 giây.
- `task-scheduling-dlq-visible`: SQS ApproximateNumberOfMessagesVisible;
  ngưỡng 1, period 300 giây.
- Hai alarm đã có evidence chuyển sang ALARM; không cấu hình notification actions.
- Dùng LabRole có sẵn, không tạo IAM users/roles mới. Không khẳng định role dùng chung
  của Learner Lab là một custom least-privilege role do dự án tự thiết kế.
- Management API dùng JWT, kiểm tra input, endpoint allowlist và CORS origin cấu hình.
- DynamoDB và SQS bật mã hóa phía dịch vụ; không đưa credentials hoặc token vào Git.

## 7. Quyết định kiến trúc và chi phí

| Quyết định | Lý do và đánh đổi |
|---|---|
| EventBridge Scheduler | Phù hợp yêu cầu lịch động, không duy trì cron server |
| Lambda | Compute theo lượt chạy; phải kiểm soát timeout, retry và concurrency trong Lab |
| Tách Job API / Execution API / Worker / Recovery | Phân chia quản lý, đọc lịch sử, xử lý HTTP và reconciliation |
| DynamoDB on-demand | Không quản lý database server; access pattern lịch sử theo Job và recovery qua GSI |
| SQS DLQ | Giữ thông tin failure để đối chiếu, cần phân biệt nguồn message |
| HTTP APIs và public Cognito client | Kết nối frontend với authenticated management routes |
| PowerShell automation | Rebuild, inspect, verify và cleanup trong giới hạn Learner Lab; không yêu cầu SAM mới |

Giới hạn retry/timeout, retention 30 ngày và việc không thêm EC2/RDS/NAT Gateway
giảm tài nguyên cần vận hành. Tính sẵn sàng dựa trên các managed services trong một
region; chưa kiểm chứng multi-region failover hoặc scalability ngoài giới hạn Lab.
Cost Explorer sau cleanup hiển thị $0.00 cho phạm vi chọn 01/12/2026–01/01/2027,
us-east-1; chưa có phân bổ Project-tag hoặc quyết toán cuối riêng dự án.
Xem reports/week4-cost-review.md và evidence Week 4 nhóm 15–17.

## 8. Evidence và tài liệu vận hành

- [Evidence Week 4](../../evidence/week-4/): nhóm 03-04 deployment/bootstrap,
  05-07 authentication/CRUD, 08 scheduled success, 09 recovery, 10 retry/DLQ/alarms.
- [Deployment Guide](../../infrastructure/deployment-guide.md): ưu tiên phần automation Week 4.
- [Readiness checklist](../../infrastructure/week4-readiness.md).
- Các sequence diagrams cũ dưới `diagrams/` là tài liệu thiết kế lịch sử;
  không dùng chúng để khẳng định cấu hình Week 4 chưa được mô tả ở đây.

AWS architecture icons: Amazon Web Services, phân phối qua
[awslabs/aws-icons-for-plantuml](https://github.com/awslabs/aws-icons-for-plantuml).
Icons được nhúng nguyên bản; giấy phép [CC BY-ND 2.0](diagrams/aws-icons-LICENSE.txt).
