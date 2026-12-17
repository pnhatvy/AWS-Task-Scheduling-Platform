
# Thiết kế kiến trúc hệ thống

## 1. Tổng quan

Hệ thống Task Scheduling Platform được thiết kế theo mô hình Serverless Architecture kết hợp Event-driven Architecture trên nền tảng Amazon Web Services (AWS).

Kiến trúc hướng đến việc tự động hóa quá trình lập lịch, thực thi HTTP request, quản lý lịch sử thực thi và xử lý các tác vụ thất bại mà không cần duy trì máy chủ hoạt động liên tục.

## 2. Kiến trúc tổng thể

![System Architecture](diagrams/system-architecture.png)

Hệ thống được chia thành các thành phần chính:

- Presentation Layer: Giao diện web sử dụng React và TypeScript.
- API Layer: Amazon API Gateway tiếp nhận và định tuyến HTTP request.
- Application Layer: AWS Lambda xử lý nghiệp vụ quản lý và thực thi tác vụ.
- Scheduling Layer: Amazon EventBridge Scheduler quản lý lịch thực thi.
- Data Layer: Amazon DynamoDB lưu cấu hình và lịch sử tác vụ.
- Failure Handling Layer: Amazon SQS Dead Letter Queue lưu thông tin lỗi.
- Monitoring Layer: Amazon CloudWatch theo dõi nhật ký và chỉ số hoạt động.
- Security Layer: AWS IAM LabRole quản lý quyền truy cập tài nguyên.

## 3. Vai trò của các thành phần

| Thành phần | Trách nhiệm |
|---|---|
| React Frontend | Quản lý tác vụ và hiển thị lịch sử thực thi |
| API Gateway | Tiếp nhận và định tuyến HTTP request |
| Job API Lambda | Quản lý Job và EventBridge Schedule |
| Worker Lambda | Thực hiện HTTP request, retry và ghi lịch sử |
| Demo API Lambda | Cung cấp endpoint kiểm thử thuộc quyền sở hữu của nhóm |
| EventBridge Scheduler | Kích hoạt Worker Lambda theo lịch |
| DynamoDB Jobs | Lưu cấu hình tác vụ |
| DynamoDB JobExecutions | Lưu lịch sử thực thi |
| SQS DLQ | Lưu thông tin sự kiện hoặc tác vụ thất bại |
| CloudWatch | Logging và monitoring |
| IAM LabRole | Cấp quyền tương tác giữa các dịch vụ |

## 4. Luồng quản lý tác vụ

![Job Management Sequence](diagrams/job-management.png)

### Tạo tác vụ

1. Người dùng nhập thông tin tác vụ trên giao diện web.
2. Frontend gửi HTTP request đến API Gateway.
3. API Gateway chuyển request đến Job API Lambda.
4. Lambda kiểm tra dữ liệu đầu vào và endpoint được phép sử dụng.
5. Lambda lưu cấu hình Job vào DynamoDB và tạo lịch tương ứng trên EventBridge Scheduler.
6. Hệ thống xác nhận kết quả tạo tác vụ.
7. Frontend cập nhật danh sách Job.

### Chỉnh sửa tác vụ

Job API Lambda cập nhật thông tin Job trong DynamoDB và đồng bộ cấu hình Schedule tương ứng trên EventBridge Scheduler.

### Xóa tác vụ

Job API Lambda xóa hoặc vô hiệu hóa Schedule tương ứng và cập nhật dữ liệu Job theo chính sách lưu trữ của hệ thống.

Cần xử lý trường hợp một thao tác thành công nhưng thao tác còn lại thất bại để hạn chế sự không nhất quán giữa DynamoDB và EventBridge Scheduler.

## 5. Luồng thực thi tác vụ

![Job Execution Sequence](diagrams/job-execution.png)

1. EventBridge Scheduler xác định thời điểm thực thi theo lịch đã đăng ký.
2. Scheduler kích hoạt Worker Lambda.
3. Worker Lambda đọc thông tin Job từ DynamoDB.
4. Worker kiểm tra trạng thái Job và endpoint được phép sử dụng.
5. Worker thực hiện HTTP request đến Demo API.
6. Worker ghi nhận HTTP Status Code, thời gian xử lý và kết quả.
7. Nếu xảy ra lỗi phù hợp, Worker thực hiện retry theo chính sách đã cấu hình.
8. Kết quả thực thi được lưu vào bảng JobExecutions.
9. Người dùng truy vấn lịch sử thực thi thông qua API quản lý.
10. CloudWatch ghi nhận nhật ký trong quá trình xử lý.

## 6. Cơ chế Retry và xử lý lỗi

![Retry and Failure Handling](diagrams/retry-handling.png)

### Scheduler Delivery Failure

Khi EventBridge Scheduler không thể chuyển giao sự kiện đến Lambda, Scheduler thực hiện retry theo Retry Policy.

Nếu hết số lần retry hoặc vượt quá thời gian lưu sự kiện, sự kiện thất bại được chuyển đến SQS DLQ đã cấu hình.

### HTTP Execution Failure

Khi Worker Lambda đã tiếp nhận sự kiện nhưng HTTP request thất bại, Worker chịu trách nhiệm xử lý lỗi ở tầng ứng dụng.

Các lỗi tạm thời như timeout, lỗi kết nối, HTTP 429 và một số lỗi HTTP 5xx có thể được retry với Exponential Backoff.

Khi hết số lần retry, Worker ghi nhận trạng thái thất bại vào DynamoDB và gửi thông tin lỗi đến SQS DLQ theo thiết kế.

### Lambda Asynchronous Failure

Lỗi xảy ra trong quá trình thực thi Lambda cần được phân biệt với lỗi chuyển giao của EventBridge Scheduler.

Cấu hình xử lý lỗi bất đồng bộ của Lambda cần được xác minh để tránh retry chồng chéo hoặc mất thông tin lỗi.

### Hạn chế thực thi trùng lặp

Hệ thống cần xem xét cơ chế idempotency để hạn chế tác động của các sự kiện được chuyển giao nhiều lần, đặc biệt đối với các HTTP request làm thay đổi dữ liệu.

## 7. Thiết kế bảo mật

- Sử dụng LabRole có sẵn trong AWS Learner Lab.
- Không tạo IAM User hoặc IAM Role mới.
- Chỉ cho phép gọi HTTP endpoint thuộc quyền sở hữu của nhóm.
- Kiểm tra dữ liệu đầu vào trước khi tạo Job.
- Kiểm soát quyền truy cập API quản lý.
- Giới hạn timeout, tần suất thực thi và số lần retry.
- Không lưu AWS Credentials trong mã nguồn.
- Không ghi thông tin nhạy cảm vào CloudWatch Logs.
- Kiểm tra endpoint chuyển hướng để tránh vượt qua danh sách endpoint được phép.

## 8. Khả năng quan sát hệ thống

CloudWatch được sử dụng để theo dõi:

- Số lần Lambda được kích hoạt.
- Thời gian thực thi.
- Số lượng lỗi.
- Nhật ký thực thi tác vụ.
- Hoạt động của EventBridge Scheduler.
- Số lượng thông điệp trong SQS DLQ.

Các thông tin này hỗ trợ kiểm thử, phân tích lỗi và đánh giá hiệu quả hoạt động của hệ thống.

## 9. Khả năng mở rộng

Việc tách biệt Job API Lambda và Worker Lambda giúp thành phần quản lý tác vụ và thành phần thực thi có thể hoạt động tương đối độc lập.

Kiến trúc Serverless hỗ trợ mở rộng theo nhu cầu sử dụng trong giới hạn tài nguyên và hạn mức của AWS Learner Lab.

Các hướng mở rộng trong tương lai bao gồm:

- Điều phối các tác vụ phụ thuộc bằng AWS Step Functions.
- Hỗ trợ workflow dạng DAG.
- Quản lý nhiều tenant.
- Phân quyền và giới hạn tài nguyên theo tenant.

Các chức năng mở rộng không thuộc phạm vi bắt buộc của Phase 1.

## 10. Kiểm soát chi phí

- Sử dụng DynamoDB On-demand.
- Giới hạn tần suất lập lịch.
- Cấu hình Lambda Memory và Timeout phù hợp.
- Giới hạn số lần retry.
- Thiết lập CloudWatch Log Retention.
- Theo dõi ngân sách AWS Learner Lab.
- Dọn dẹp tài nguyên sau mỗi phiên làm việc.
- Không triển khai EC2, RDS hoặc NAT Gateway khi không cần thiết.

## 11. Các quyết định kiến trúc

| Quyết định | Lý do |
|---|---|
| Serverless Architecture | Giảm công việc quản trị hạ tầng |
| Event-driven Architecture | Phù hợp với tác vụ được kích hoạt theo lịch |
| EventBridge Scheduler | Đáp ứng yêu cầu lập lịch động |
| Tách Job API và Worker | Phân chia trách nhiệm xử lý |
| DynamoDB | Phù hợp dữ liệu Job và lịch sử thực thi |
| SQS DLQ | Hỗ trợ lưu thông tin lỗi |
| API Gateway HTTP API | Cung cấp API cho frontend |
| LabRole | Tuân thủ giới hạn AWS Learner Lab |
| AWS SAM | Hỗ trợ tái triển khai nếu môi trường cho phép |

## 12. Giới hạn và các nội dung cần xác minh

- Quyền truy cập thực tế của LabRole.
- Trust Policy cho EventBridge Scheduler.
- Quyền PassRole khi tạo Schedule.
- Khả năng triển khai AWS SAM và CloudFormation.
- Phương án hosting frontend.
- Hạn mức tài nguyên và ngân sách Learner Lab.
- Độ chính xác lập lịch và độ trễ thực thi.
- Cơ chế retry và xử lý lỗi bất đồng bộ.

## 13. Kết luận

Kiến trúc được đề xuất đáp ứng các yêu cầu chính của đề tài Task Scheduling Platform, bao gồm quản lý tác vụ, lập lịch động, thực thi HTTP request, lưu lịch sử và xử lý lỗi.

Thiết kế là cơ sở để triển khai các thành phần AWS trong những giai đoạn tiếp theo.

Tính khả thi và hiệu quả của kiến trúc sẽ được xác minh thông qua quá trình triển khai và kiểm thử thực tế trên AWS Learner Lab.

## 14. Worker Architecture - Week 2
<!-- task6-docs -->

This section describes Task 6 local implementation and takes precedence over
the Week 1 proof-of-concept execution flow. Existing diagrams are retained as
historical design evidence.

```mermaid
flowchart TD
    A[Scheduler event] --> B[Worker handler]
    B --> C[Validate event and load Job]
    C --> D{Eligible and valid Job?}
    D -->|No| E[Skip or reject]
    D -->|Yes| F[Conditional execution claim]
    F --> G{Claim acquired?}
    G -->|Duplicate| H[Skip duplicate]
    G -->|Uncertain or stale| I[Reconciliation required]
    G -->|Yes| J[HTTP execution with timeout]
    J --> K{Successful response?}
    K -->|Yes| L[Persist SUCCESS]
    K -->|No| M{GET retry allowed and time remains?}
    M -->|Yes| N[Persist RETRYING and backoff]
    N --> J
    M -->|No| O[Persist FAILED]
    O --> P[Send sanitized SQS DLQ message]
    P --> Q[Return outcome and log delivery status]
```

- Worker handler delegates to ExecutionService.
- JobLoader reads the Jobs table and checks ACTIVE / ENABLED and configuration.
- ExecutionRepository manages conditional claims and ownership/revision checks.
- HTTP execution is restricted to allowed team-owned endpoints.
- DLQ delivery occurs after persisting FAILED; failed delivery is reported
  as unconfirmed, not silently treated as successful.
- DynamoDB writes and SQS sends are separate operations; automatic
  reconciliation and outbox processing are not implemented.
- Dynamic schedules remain DISABLED until AWS system integration.
  The diagram describes the intended deployed flow; tests so far are local.
