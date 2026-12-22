
# BÁO CÁO TIẾN ĐỘ TUẦN 1

## THÔNG TIN ĐỀ TÀI

| Thông tin | Nội dung |
|---|---|
| Môn học | Cloud Computing |
| Học kỳ | Đợt 2 - HK1 năm học 2026-2027 |
| Đề tài | Task Scheduling Platform (Cron-as-a-Service) with EventBridge Scheduler |
| Nhóm đề tài | Serverless |
| Giảng viên hướng dẫn | Huỳnh Xuân Phụng |
| Sinh viên thực hiện | Phan Nhật Vy |
| MSSV | 24110392 |
| Môi trường triển khai | AWS Academy Learner Lab |
| AWS Region | us-east-1 (N. Virginia) |
| Giai đoạn | Week 1 - Research, Design and AWS Foundation |

**GitHub Repository:**

https://github.com/pnhatvy/AWS-Task-Scheduling-Platform

---

## 1. Mục tiêu tuần 1

Tuần 1 tập trung nghiên cứu đề tài, lựa chọn công nghệ, thiết kế kiến trúc hệ thống và xây dựng nền tảng AWS phục vụ quá trình phát triển trong các tuần tiếp theo.

Các mục tiêu chính:

- Nghiên cứu mô hình Cron-as-a-Service.
- Tìm hiểu các dịch vụ AWS cần sử dụng.
- Lựa chọn công nghệ phát triển hệ thống.
- Khởi tạo GitHub Repository và cấu trúc dự án.
- Thiết kế kiến trúc hệ thống và luồng xử lý.
- Thiết kế cơ sở dữ liệu và REST API.
- Chuẩn bị môi trường AWS Academy Learner Lab.
- Triển khai và kiểm thử các thành phần AWS Foundation.
- Thu thập minh chứng và tài liệu triển khai.
- Kiểm tra chi phí và dọn dẹp tài nguyên thử nghiệm.

## 2. Nội dung công việc và kết quả thực hiện

### 2.1. Khởi tạo và quản lý dự án

Khởi tạo GitHub Repository để quản lý source code, tài liệu nghiên cứu, tài liệu thiết kế, minh chứng và báo cáo tiến độ.

Cấu trúc dự án được phân chia theo trách nhiệm của từng thành phần:

| Thư mục | Chức năng |
|---|---|
| backend | Source code các Lambda Function |
| frontend | Source code giao diện người dùng |
| infrastructure | Tài liệu cấu hình và triển khai AWS |
| docs | Tài liệu nghiên cứu và thiết kế |
| evidence | Minh chứng thực hiện theo từng tuần |
| tests | Dữ liệu và mã nguồn kiểm thử |
| scripts | Các script hỗ trợ |
| reports | Báo cáo tiến độ |
| worklogs | Nhật ký công việc |

Git được sử dụng để theo dõi lịch sử thay đổi và quản lý các giai đoạn phát triển.

**Minh chứng:**

![GitHub Repository](../evidence/week-1/01-GitHub-Repository.png)

![Project Structure](../evidence/week-1/02-Project-Structure.png)

![Initial Commit](../evidence/week-1/03-Initial-Commit.png)

### 2.2. Nghiên cứu đề tài và lựa chọn công nghệ

Nghiên cứu mô hình Task Scheduling Platform cho phép đăng ký các công việc gọi HTTP API theo lịch, theo dõi lịch sử thực thi và xử lý các trường hợp thất bại.

Các dịch vụ AWS được lựa chọn:

| Dịch vụ | Vai trò |
|---|---|
| Amazon EventBridge Scheduler | Quản lý lịch và kích hoạt công việc |
| AWS Lambda | Xử lý nghiệp vụ và thực thi HTTP request |
| Amazon API Gateway | Cung cấp HTTP API |
| Amazon DynamoDB | Lưu thông tin công việc và lịch sử thực thi |
| Amazon SQS | Tiếp nhận thông tin công việc thất bại |
| Amazon CloudWatch | Giám sát và ghi nhật ký |
| AWS IAM | Quản lý quyền thông qua LabRole |

Hệ thống sử dụng kiến trúc Serverless nhằm giảm công việc quản lý máy chủ và phù hợp với giới hạn tài nguyên của AWS Academy Learner Lab.

Công nghệ phát triển dự kiến:

| Thành phần | Công nghệ |
|---|---|
| Frontend | ReactJS, TypeScript, Vite |
| UI | Tailwind CSS, shadcn/ui |
| Backend | Node.js 22.x |
| AWS Integration | AWS SDK for JavaScript v3 |
| Database | Amazon DynamoDB |
| Scheduling | Amazon EventBridge Scheduler |
| Version Control | Git, GitHub |
| Architecture Design | Draw.io |
| Infrastructure as Code | AWS SAM/CloudFormation, dự kiến |

Frontend và Infrastructure as Code chưa được triển khai trong tuần 1.

**Tài liệu nghiên cứu:**

- [Project Overview](../docs/research/project-overview.md)
- [AWS Services](../docs/research/aws-services.md)
- [Technology Stack](../docs/research/technology-stack.md)

**Minh chứng:**

![Research Documents](../evidence/week-1/04-Research-Documents.png)

### 2.3. Thiết kế kiến trúc hệ thống

Thiết kế kiến trúc Serverless cho hệ thống Task Scheduling Platform.

Kiến trúc dự kiến bao gồm hai luồng xử lý chính:

**Luồng quản lý công việc:**

Frontend gửi yêu cầu đến API Gateway. Lambda xử lý nghiệp vụ, lưu thông tin công việc vào DynamoDB và quản lý lịch thực thi trên EventBridge Scheduler.

**Luồng thực thi công việc:**

EventBridge Scheduler kích hoạt Lambda Worker theo lịch. Worker thực hiện HTTP request, xử lý retry khi cần thiết, lưu lịch sử thực thi vào DynamoDB và gửi thông tin thất bại đến SQS.

CloudWatch được sử dụng để ghi nhận nhật ký và hỗ trợ giám sát hệ thống.

#### Kiến trúc tổng thể

![System Architecture](../docs/architecture/diagrams/system-architecture.png)

#### Luồng quản lý công việc

![Job Management](../docs/architecture/diagrams/job-management.png)

#### Luồng thực thi công việc

![Job Execution](../docs/architecture/diagrams/job-execution.png)

#### Luồng xử lý retry và thất bại

![Retry Handling](../docs/architecture/diagrams/retry-handling.png)

**Tài liệu chi tiết:**

[System Architecture](../docs/architecture/system-architecture.md)

Các sơ đồ thể hiện kiến trúc mục tiêu của dự án. Trong tuần 1, hệ thống mới triển khai các thành phần nền tảng và kiểm thử khả năng kết nối giữa các dịch vụ AWS.

### 2.4. Thiết kế cơ sở dữ liệu

Amazon DynamoDB được lựa chọn làm cơ sở dữ liệu chính của hệ thống.

Hai bảng dữ liệu được thiết kế:

#### TaskSchedulingJobs

Lưu thông tin cấu hình công việc và phục vụ chức năng quản lý lịch thực thi.

- Partition Key: jobId (String).
- Không sử dụng Sort Key.

#### TaskSchedulingExecutions

Lưu lịch sử thực thi của từng công việc.

- Partition Key: jobId (String).
- Sort Key: executionKey (String).

Thông tin lịch sử thực thi bao gồm:

- Job ID.
- Execution ID.
- Endpoint và HTTP Method.
- Trạng thái thực thi.
- HTTP Status Code.
- Response Body.
- Error Message.
- Số lần thực thi và retry.
- Thời điểm bắt đầu và kết thúc.
- Thời gian xử lý.

Bảng TaskSchedulingJobs đã được khởi tạo nhưng chưa tích hợp vào Lambda Worker trong tuần 1.

**Tài liệu thiết kế:**

- [Database Design](../docs/design/database/database-design.md)
- [Data Dictionary](../docs/design/database/data-dictionary.md)
- [Access Patterns](../docs/design/database/access-patterns.md)

### 2.5. Thiết kế REST API

Thiết kế REST API phục vụ các nhóm chức năng:

- Tạo công việc.
- Truy vấn danh sách công việc.
- Truy vấn thông tin chi tiết.
- Cập nhật công việc.
- Xóa công việc.
- Truy vấn lịch sử thực thi.
- Xử lý lỗi và kiểm tra dữ liệu đầu vào.

Tài liệu OpenAPI được xây dựng nhằm thống nhất giao tiếp giữa Frontend và Backend trong các giai đoạn phát triển tiếp theo.

Các API quản lý công việc mới ở giai đoạn thiết kế, chưa được triển khai hoàn chỉnh trên AWS.

**Tài liệu thiết kế:**

- [API Design](../docs/design/api/api-design.md)
- [Business Rules](../docs/design/api/business-rules.md)
- [Error Handling](../docs/design/api/error-handling.md)
- [OpenAPI Specification](../docs/design/api/openapi.yaml)


### 2.5.1. Định hướng thiết kế UI/UX

Xây dựng tài liệu định hướng giao diện người dùng cho hệ thống, bao gồm:

- Danh sách màn hình và Sitemap.
- Chức năng của từng màn hình.
- Bố cục giao diện.
- Design System dự kiến.
- User Flow.
- Các trạng thái giao diện.
- Yêu cầu bảo mật Frontend.

Thiết kế giao diện trực quan và lập trình Frontend được chuyển sang tuần 2.

**Tài liệu thiết kế:**

[UI/UX Design Specification](../docs/design/ui-design.md)

### 2.6. Chuẩn bị môi trường AWS Academy Learner Lab

Khởi động AWS Academy Learner Lab và truy cập AWS Management Console.

Môi trường triển khai sử dụng Region us-east-1 và IAM Role LabRole được cung cấp sẵn.

Không tạo IAM User hoặc IAM Role mới.

Các tài nguyên được cấu hình theo quy ước tagging của dự án trong phạm vi quyền được cấp.

| Tag | Value |
|---|---|
| Project | AWS-Task-Scheduling-Platform |
| Owner | 24110392 |
| Environment | Development |
| Week | 1 |

**Minh chứng:**

![Learner Lab Environment](../evidence/week-1/05-Learner-Lab-Environment.png)

![IAM LabRole](../evidence/week-1/06-IAM-LabRole.png)

![LabRole Permissions](../evidence/week-1/07-LabRole-Permissions.png)

### 2.7. Triển khai AWS Foundation

#### a. Amazon DynamoDB

Khởi tạo hai bảng:

- TaskSchedulingJobs.
- TaskSchedulingExecutions.

Bảng Executions được sử dụng để lưu kết quả thực thi thực tế của Lambda Worker.

![DynamoDB Jobs](../evidence/week-1/08-DynamoDB-Jobs-Table.png)

![DynamoDB Executions](../evidence/week-1/09-DynamoDB-Executions-Table.png)

#### b. Amazon SQS

Khởi tạo Standard Queue có tên task-scheduling-dlq.

Queue tiếp nhận thông tin công việc thất bại sau khi Lambda Worker thực hiện hết số lần retry.

![SQS DLQ](../evidence/week-1/10-SQS-DLQ.png)

#### c. Lambda Demo API

Triển khai Lambda Function task-scheduling-demo-api nhằm cung cấp endpoint kiểm thử thuộc phạm vi sở hữu của dự án.

| Endpoint | Method | Kết quả |
|---|---|---|
| /health | GET | HTTP 200 |
| /error | GET | HTTP 500 |

Hai endpoint được sử dụng để mô phỏng trường hợp thực thi thành công và thất bại.

**Source code:**

[Demo API](../backend/functions/demo-api/index.mjs)

![Lambda Demo API](../evidence/week-1/11-Lambda-Demo-API.png)

![Demo API Test](../evidence/week-1/12-Lambda-Demo-API-Test.png)

#### d. Amazon API Gateway

Khởi tạo HTTP API task-scheduling-http-api và tích hợp với Lambda Demo API.

Cấu hình hai HTTP routes:

- GET /health.
- GET /error.

Sử dụng stage $default với Auto-deploy được bật.

![API Gateway](../evidence/week-1/13-API-Gateway.png)

![HTTP Endpoint Test](../evidence/week-1/14-HTTP-Endpoint-Test.png)

#### e. Lambda Worker

Triển khai Lambda Function task-scheduling-worker với runtime Node.js 22.x.

| Configuration | Value |
|---|---|
| Memory | 128 MB |
| Timeout | 30 seconds |
| Ephemeral Storage | 512 MB |
| Execution Role | LabRole |
| HTTP Timeout | 5 seconds |
| Maximum Attempts | 3 |

Các chức năng đã triển khai:

- Nhận Job ID và Path từ Lambda event.
- Giới hạn endpoint được phép thực thi.
- Thực hiện HTTP GET request.
- Ngăn HTTP redirect.
- Xử lý retry đối với HTTP 429, HTTP 5xx và lỗi request.
- Sử dụng Exponential Backoff với thời gian chờ 1 và 2 giây.
- Lưu lịch sử thực thi vào DynamoDB.
- Gửi thông tin công việc thất bại vào SQS.
- Ghi nhật ký thực thi vào CloudWatch.

Worker hiện tại chưa truy vấn cấu hình từ bảng TaskSchedulingJobs. Đây là phiên bản kiểm thử nền tảng trước khi triển khai chức năng Job Management.

**Source code:**

[Lambda Worker](../backend/functions/worker/index.mjs)

#### f. Amazon EventBridge Scheduler

Khởi tạo Schedule Group task-scheduling-group.

Tạo One-time Schedule task-scheduling-test để kiểm thử khả năng tự động kích hoạt Lambda Worker.

| Configuration | Value |
|---|---|
| Schedule Type | One-time |
| Time Zone | Asia/Saigon |
| Scheduled Time | 13:17:00, 11/12/2026 |
| Flexible Time Window | Off |
| Target | task-scheduling-worker |
| Execution Role | LabRole |

Schedule được cấu hình cơ chế retry và Dead Letter Queue.

Retry của Scheduler được phân biệt với cơ chế retry HTTP bên trong Lambda Worker.

![EventBridge Schedule](../evidence/week-1/18-EventBridge-Schedule.png)

![EventBridge Target](../evidence/week-1/19-EventBridge-Target.png)

![EventBridge Retry Policy](../evidence/week-1/20-EventBridge-Retry-Policy.png)

![EventBridge DLQ](../evidence/week-1/21-EventBridge-DLQ.png)

#### g. Amazon CloudWatch

CloudWatch được sử dụng để theo dõi nhật ký thực thi của Lambda.

Các thông tin được ghi nhận:

- Thời điểm bắt đầu thực thi.
- Job ID và Execution ID.
- HTTP Status Code.
- Số lần thực thi.
- Kết quả lưu dữ liệu vào DynamoDB.
- Kết quả gửi message vào SQS.
- Thời gian xử lý và bộ nhớ sử dụng.

Log Retention được cấu hình thành 7 ngày trước khi thực hiện cleanup.

![CloudWatch Worker Logs](../evidence/week-1/17-CloudWatch-Worker-Logs.png)

## 3. Kết quả kiểm thử

### 3.1. Kiểm thử thực thi thành công

Lambda Worker thực hiện HTTP request đến endpoint /health.

| Thông số | Kết quả |
|---|---|
| Job ID | test-job-001 |
| HTTP Status Code | 200 |
| Execution Status | SUCCESS |
| Attempts | 1 |
| Retry Count | 0 |
| Duration | 1463 ms |
| DynamoDB Logging | Thành công |

### 3.2. Kiểm thử thực thi thất bại

Lambda Worker thực hiện HTTP request đến endpoint /error.

| Thông số | Kết quả |
|---|---|
| Job ID | test-job-002 |
| HTTP Status Code | 500 |
| Execution Status | FAILED |
| Attempts | 3 |
| Retry Count | 2 |
| Duration | 3270 ms |
| DynamoDB Logging | Thành công |
| SQS Message | Thành công |

Kết quả xác nhận Worker có khả năng thực hiện retry và chuyển thông tin thất bại vào SQS sau khi hết số lần thử.

### 3.3. Kiểm thử thực thi tự động

EventBridge Scheduler được cấu hình để kích hoạt Lambda Worker tại thời điểm 13:17:00 ngày 11/12/2026.

| Thông số | Kết quả |
|---|---|
| Job ID | test-job-001 |
| Scheduled Time | 13:17:00 |
| Actual Execution Time | 13:17:23 |
| Execution Delay | Khoảng 23 giây |
| HTTP Status Code | 200 |
| Execution Status | SUCCESS |
| Attempts | 1 |
| Lambda Duration | 2091.85 ms |
| Memory Allocation | 128 MB |
| Maximum Memory Used | 104 MB |
| DynamoDB Logging | Thành công |

Kết quả xác nhận EventBridge Scheduler có khả năng tự động kích hoạt Lambda Worker và tạo bản ghi lịch sử thực thi.

Độ lệch khoảng 23 giây là kết quả quan sát của một lần kiểm thử, chưa đủ để đánh giá độ chính xác tổng thể của hệ thống lập lịch.

### 3.4. Tổng hợp kết quả

| Nội dung kiểm thử | Kết quả |
|---|---|
| Demo API trả về HTTP 200 | PASSED |
| Demo API trả về HTTP 500 | PASSED |
| Lambda Worker thực thi thành công | PASSED |
| Lambda Worker xử lý thất bại | PASSED |
| HTTP Retry | PASSED |
| DynamoDB Execution Logging | PASSED |
| SQS Failure Message | PASSED |
| CloudWatch Logging | PASSED |
| EventBridge Scheduled Execution | PASSED |

Các trường hợp trên là kiểm thử chức năng nền tảng. Chưa thực hiện kiểm thử tải, kiểm thử toàn bộ REST API hoặc kiểm thử riêng lỗi chuyển sự kiện từ Scheduler đến Lambda.

**Minh chứng:**

![Execution History](../evidence/week-1/15-DynamoDB-Execution-History.png)

![SQS Failure Message](../evidence/week-1/16-SQS-DLQ-Message.png)

![Scheduled Execution History](../evidence/week-1/22-Scheduler-Execution-History.png)

![Scheduler CloudWatch Logs](../evidence/week-1/23-Scheduler-CloudWatch-Logs.png)

**Dữ liệu kiểm thử:**

- [Success Test Event](../tests/fixtures/test-job-001.json)
- [Failure Test Event](../tests/fixtures/test-job-002.json)
- [Execution History CSV](../tests/fixtures/week1-execution-history.csv)

## 4. Khó khăn và hướng giải quyết

### 4.1. Giới hạn quyền AWS Academy Learner Lab

Trong quá trình gắn tag cho API Gateway bằng AWS CLI, hệ thống trả về lỗi AccessDeniedException.

Hướng xử lý:

- Ghi nhận lỗi và giới hạn quyền.
- Tiếp tục sử dụng các quyền được cung cấp.
- Không tạo IAM Role hoặc IAM User mới.
- Không thay đổi IAM Policy để vượt qua giới hạn môi trường.

Nguyên nhân quyền cụ thể của phiên CLI chưa được xác minh đầy đủ.

### 4.2. Phân biệt các cơ chế Retry

Hệ thống có nhiều lớp xử lý lỗi, bao gồm Scheduler Retry, Lambda asynchronous invocation và HTTP Retry bên trong Worker.

Hướng xử lý:

- Phân biệt lỗi chuyển sự kiện với lỗi HTTP.
- Triển khai HTTP Retry trong Lambda Worker.
- Lưu lịch sử thực thi vào DynamoDB.
- Gửi thông tin thất bại cuối cùng đến SQS.
- Tiếp tục hoàn thiện cơ chế xử lý lỗi trong các tuần sau.

### 4.3. Khả năng tái triển khai

Các tài nguyên AWS trong tuần 1 được triển khai thủ công. Việc tạo lại tài nguyên có thể mất thời gian và thay đổi Invoke URL của API Gateway.

Hướng xử lý:

- Lưu source code trên GitHub.
- Xây dựng tài liệu cấu hình AWS.
- Xây dựng hướng dẫn triển khai.
- Lưu Lambda test events.
- Lưu lịch sử thực thi dưới dạng CSV.
- Nghiên cứu Infrastructure as Code trong giai đoạn tiếp theo.

**Tài liệu:**

- [AWS Resources](../infrastructure/aws-resources.md)
- [Deployment Guide](../infrastructure/deployment-guide.md)

## 5. Chi phí và quản lý tài nguyên

Môi trường AWS Academy Learner Lab cung cấp ngân sách 50 USD.

Tại thời điểm kiểm tra, hệ thống hiển thị mức sử dụng 0 USD. Thông tin chi phí có thể được cập nhật chậm nên chưa thể khẳng định chi phí cuối cùng bằng 0.

Các biện pháp quản lý chi phí:

- Sử dụng kiến trúc Serverless.
- Không triển khai EC2 hoặc RDS không cần thiết.
- Giới hạn số lần retry.
- Giới hạn thời gian thực thi Lambda.
- Cấu hình CloudWatch Log Retention.
- Xóa tài nguyên thử nghiệm sau khi hoàn thành kiểm thử.

### Kết quả Resource Cleanup

| Tài nguyên | Trạng thái |
|---|---|
| EventBridge Test Schedule | Đã xóa |
| EventBridge Schedule Group | Đã xóa |
| API Gateway | Đã xóa |
| Lambda Worker | Đã xóa |
| Lambda Demo API | Đã xóa |
| SQS DLQ | Đã xóa |
| DynamoDB Jobs Table | Đã xóa |
| DynamoDB Executions Table | Đã xóa |
| CloudWatch Worker Log Group | Đã xóa |
| CloudWatch Demo API Log Group | Đã xóa |
| LabRole | Giữ nguyên |
| AWS Academy System Resources | Giữ nguyên |

Phiên AWS Academy Learner Lab đã được kết thúc sau khi hoàn thành cleanup.

Source code, tài liệu triển khai, dữ liệu kiểm thử và các minh chứng chức năng được lưu lại để phục vụ quá trình tái triển khai.


## 6. Tổng hợp tiến độ tuần 1

### 6.1. Công việc đã hoàn thành

| Công việc | Trạng thái |
|---|---|
| Khởi tạo GitHub Repository | Hoàn thành |
| Nghiên cứu đề tài | Hoàn thành |
| Lựa chọn công nghệ | Hoàn thành |
| Thiết kế kiến trúc hệ thống | Hoàn thành |
| Thiết kế cơ sở dữ liệu | Hoàn thành |
| Thiết kế REST API | Hoàn thành |
| Xây dựng tài liệu định hướng UI/UX | Hoàn thành |
| Chuẩn bị AWS Learner Lab | Hoàn thành |
| Triển khai AWS Foundation | Hoàn thành |
| Kiểm thử AWS Foundation | Hoàn thành |
| Lưu source code và tài liệu | Hoàn thành |
| Thu thập minh chứng triển khai và kiểm thử | Hoàn thành |
| Kiểm tra ngân sách AWS | Hoàn thành |
| Resource Cleanup và End Lab | Hoàn thành |
| Báo cáo tiến độ và Worklog | Hoàn thành |

### 6.2. Công việc chuyển sang tuần 2

| Công việc | Trạng thái |
|---|---|
| Thiết kế giao diện trực quan UI/UX | Chuyển sang tuần 2 |
| Phát triển Job Management API | Chưa triển khai |
| Tích hợp DynamoDB Jobs vào Lambda Worker | Chưa triển khai |
| Dynamic Schedule Management | Chưa triển khai |
| Execution History API | Chưa triển khai |
| Phát triển Frontend | Chưa triển khai |

### 6.3. Công việc dự kiến trong các giai đoạn tiếp theo

| Công việc | Trạng thái |
|---|---|
| Infrastructure as Code | Chưa triển khai |
| Kiểm thử tích hợp toàn hệ thống | Chưa triển khai |
| Hoàn thiện bảo mật và giám sát | Chưa triển khai |
| Kiểm thử hiệu năng | Chưa triển khai |
| Đánh giá và tối ưu chi phí | Chưa triển khai |

### 6.4. Đánh giá tiến độ

- Tổng số công việc thuộc phạm vi tuần 1: 15.
- Số công việc hoàn thành: 15/15.
- Tiến độ tuần 1 theo kế hoạch đã điều chỉnh: 100%.
- Tổng thời gian thực hiện: 9.5 giờ.
- Thời gian yêu cầu tối thiểu: 8 giờ/tuần.
- Mức độ đáp ứng yêu cầu thời gian: 118.75%.

Tuần 1 đã hoàn thành các mục tiêu nghiên cứu, thiết kế
hệ thống, xây dựng và kiểm thử AWS Foundation.

Tài liệu định hướng UI/UX đã được xây dựng. Thiết kế
giao diện trực quan và phát triển Frontend sẽ được
thực hiện trong tuần 2.

Các kết quả đạt được tạo nền tảng cho quá trình phát
triển các chức năng nghiệp vụ chính của hệ thống.

## 7. Kế hoạch tuần 2

Tuần 2 tập trung phát triển các chức năng nghiệp vụ chính của Task Scheduling Platform.

Các công việc dự kiến:

1. Tái triển khai các thành phần AWS Foundation.
2. Phát triển Lambda Job Management API.
3. Triển khai chức năng tạo, truy vấn, cập nhật và xóa công việc.
4. Tích hợp bảng TaskSchedulingJobs vào Lambda Worker.
5. Tạo và quản lý EventBridge Schedule động.
6. Hoàn thiện kiểm tra dữ liệu đầu vào và Business Rules.
7. Phát triển API truy vấn lịch sử thực thi.
8. Thiết kế UI/UX cho hệ thống.
9. Khởi tạo Frontend bằng ReactJS và TypeScript.
10. Phát triển giao diện quản lý công việc và lịch sử thực thi.
11. Kiểm thử từng thành phần.
12. Cập nhật tài liệu và báo cáo tiến độ.

## 8. Khai báo sử dụng AI

ChatGPT được sử dụng làm công cụ hỗ trợ trong quá trình thực hiện đề tài.

Phạm vi hỗ trợ:

- Phân tích yêu cầu đề tài.
- Nghiên cứu và giải thích các dịch vụ AWS.
- Đề xuất kiến trúc hệ thống.
- Hỗ trợ xây dựng tài liệu thiết kế.
- Hỗ trợ viết source code Lambda.
- Hướng dẫn cấu hình AWS.
- Hỗ trợ phân tích lỗi và kết quả kiểm thử.
- Hỗ trợ tổng hợp báo cáo tiến độ.

Các thao tác triển khai, cấu hình, kiểm thử và cleanup tài nguyên AWS được thực hiện trực tiếp trên môi trường AWS Academy Learner Lab.

Source code và cấu hình cần tiếp tục được kiểm tra, đối chiếu và nắm rõ để phục vụ quá trình phát triển và bảo vệ đề tài.

## 9. Nhật ký công việc

Nhật ký thực hiện và thời gian làm việc được trình bày tại:

[Week 1 Worklog](../worklogs/week1-worklog.md)

## 10. Kết luận

Trong tuần 1, dự án đã hoàn thành giai đoạn nghiên cứu, thiết kế kiến trúc, thiết kế cơ sở dữ liệu, thiết kế REST API và xây dựng AWS Foundation.

Các kết quả kiểm thử xác nhận khả năng kết nối giữa EventBridge Scheduler, Lambda, API Gateway, DynamoDB, SQS và CloudWatch.

Hệ thống nền tảng có khả năng thực hiện HTTP request, xử lý retry, lưu lịch sử thực thi và tự động kích hoạt công việc theo lịch.

Các chức năng quản lý công việc hoàn chỉnh, quản lý lịch động và giao diện người dùng sẽ được phát triển trong tuần 2.

Kết quả tuần 1 tạo cơ sở kỹ thuật để tiếp tục hoàn thiện Task Scheduling Platform trong các giai đoạn tiếp theo.
