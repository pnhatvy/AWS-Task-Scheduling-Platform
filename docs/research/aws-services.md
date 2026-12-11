
# Nghiên cứu các dịch vụ AWS

## 1. Tổng quan kiến trúc Serverless

Serverless là mô hình điện toán đám mây cho phép xây dựng và vận hành ứng dụng mà không cần trực tiếp quản lý máy chủ.

Nhà cung cấp dịch vụ đám mây chịu trách nhiệm quản lý hạ tầng, phân bổ tài nguyên và hỗ trợ mở rộng hệ thống.

Đề tài sử dụng kiến trúc Serverless kết hợp Event-driven Architecture để thực hiện các tác vụ theo lịch.

## 2. Amazon EventBridge Scheduler

### Giới thiệu

Amazon EventBridge Scheduler là dịch vụ lập lịch được quản lý bởi AWS, cho phép kích hoạt các dịch vụ đích tại thời điểm hoặc chu kỳ đã xác định.

### Chức năng chính

- Lập lịch một lần bằng At Expression.
- Lập lịch định kỳ bằng Rate Expression.
- Lập lịch theo thời gian cụ thể bằng Cron Expression.
- Hỗ trợ cấu hình múi giờ.
- Hỗ trợ Retry Policy.
- Hỗ trợ Dead Letter Queue.

### Ứng dụng trong đề tài

Mỗi Job đang hoạt động sẽ có một Schedule tương ứng.

Khi người dùng tạo, chỉnh sửa hoặc xóa Job, Lambda quản lý tác vụ sử dụng AWS SDK để cập nhật Schedule tương ứng.

Khi đến thời điểm thực thi, EventBridge Scheduler kích hoạt Lambda Worker.

### Ví dụ

Chạy mỗi 5 phút:

rate(5 minutes)

Chạy mỗi ngày lúc 07:00:

cron(0 7 * * ? *)

Múi giờ: Asia/Ho_Chi_Minh.

### Lý do lựa chọn

- Đáp ứng trực tiếp yêu cầu lập lịch của đề tài.
- Không cần duy trì máy chủ chạy Cron Job.
- Hỗ trợ quản lý lịch động bằng API.
- Tích hợp với Lambda và SQS.

## 3. AWS Lambda

### Giới thiệu

AWS Lambda là dịch vụ điện toán Serverless cho phép thực thi mã nguồn khi có sự kiện kích hoạt.

### Ứng dụng trong đề tài

Hệ thống dự kiến sử dụng ba nhóm Lambda Function:

#### Job API Lambda

- Tiếp nhận yêu cầu từ API Gateway.
- Kiểm tra dữ liệu đầu vào.
- Quản lý thông tin Job trong DynamoDB.
- Tạo, cập nhật và xóa EventBridge Schedule.

#### Worker Lambda

- Tiếp nhận sự kiện từ EventBridge Scheduler.
- Đọc cấu hình Job.
- Thực hiện HTTP request.
- Xử lý timeout và retry.
- Ghi lịch sử thực thi.
- Gửi thông tin lỗi đến SQS DLQ khi cần thiết.

#### Demo API Lambda

- Cung cấp các endpoint thuộc quyền sở hữu của nhóm.
- Giả lập tác vụ thực tế.
- Giả lập các trường hợp thành công, thất bại và timeout.

### Lý do lựa chọn

- Không cần quản lý EC2.
- Tích hợp với các dịch vụ AWS bắt buộc.
- Hỗ trợ Node.js và TypeScript sau quá trình build.
- Chi phí phụ thuộc vào mức sử dụng và thời gian thực thi.

## 4. Amazon API Gateway

### Giới thiệu

Amazon API Gateway là dịch vụ hỗ trợ xây dựng, triển khai và quản lý API.

### Ứng dụng trong đề tài

- Cung cấp HTTP API cho giao diện web.
- Định tuyến request đến Lambda.
- Cấu hình CORS.
- Kiểm soát truy cập và giới hạn request khi phù hợp.
- Cung cấp endpoint kiểm thử thuộc quyền sở hữu của nhóm.

### Lý do lựa chọn

API Gateway kết hợp Lambda giúp xây dựng backend mà không cần duy trì một web server hoạt động liên tục.

HTTP API được ưu tiên cho phiên bản đầu tiên do đáp ứng nhu cầu định tuyến API cơ bản.

## 5. Amazon DynamoDB

### Giới thiệu

Amazon DynamoDB là cơ sở dữ liệu NoSQL được quản lý bởi AWS, hỗ trợ mô hình Key-value và Document.

### Ứng dụng trong đề tài

Dự kiến sử dụng hai bảng chính:

#### Jobs

Lưu cấu hình tác vụ:

- Job ID.
- Tên tác vụ.
- HTTP Method.
- Endpoint.
- Schedule Expression.
- Trạng thái.
- Retry Policy.
- Thời gian tạo và cập nhật.

#### JobExecutions

Lưu lịch sử thực thi:

- Job ID.
- Execution ID.
- Thời điểm dự kiến thực thi.
- Thời điểm thực thi thực tế.
- Trạng thái.
- HTTP Status Code.
- Thời gian xử lý.
- Số lần thử.
- Thông tin lỗi.

### Lý do lựa chọn

- Phù hợp với kiến trúc Serverless.
- Không cần quản lý máy chủ cơ sở dữ liệu.
- Tích hợp với Lambda thông qua AWS SDK.
- Hỗ trợ truy vấn lịch sử theo Partition Key và Sort Key.
- Hỗ trợ chế độ On-demand và TTL.

## 6. Amazon SQS

### Giới thiệu

Amazon Simple Queue Service là dịch vụ hàng đợi thông điệp được quản lý bởi AWS.

### Dead Letter Queue

Dead Letter Queue là hàng đợi dùng để lưu các thông điệp hoặc sự kiện không thể xử lý thành công theo cơ chế retry đã cấu hình.

### Ứng dụng trong đề tài

SQS DLQ được sử dụng để ghi nhận:

- Sự kiện mà EventBridge Scheduler không thể chuyển giao thành công đến Lambda.
- Thông tin tác vụ HTTP thất bại sau khi Worker đã hết số lần retry.

Hai loại lỗi cần được phân biệt rõ ràng trong nội dung thông điệp.

### Lý do lựa chọn

- Hạn chế mất thông tin về tác vụ thất bại.
- Hỗ trợ phân tích và xử lý lỗi.
- Tích hợp với EventBridge Scheduler.
- Đáp ứng yêu cầu bắt buộc của đề tài.

## 7. Cơ chế Retry

Hệ thống cần phân biệt các tầng xử lý lỗi.

### EventBridge Scheduler Retry

Xử lý lỗi khi Scheduler không thể chuyển giao sự kiện thành công đến dịch vụ đích.

Sau khi hết chính sách retry, sự kiện có thể được chuyển vào SQS DLQ đã cấu hình.

### Application Retry

Được thực hiện bên trong Lambda Worker khi HTTP request gặp lỗi phù hợp, chẳng hạn như:

- HTTP 429.
- HTTP 500.
- HTTP 502.
- HTTP 503.
- HTTP 504.
- Lỗi kết nối hoặc timeout.

Không tự động retry mọi lỗi HTTP 4xx.

Dự kiến sử dụng Exponential Backoff với số lần thử giới hạn.

Các tác vụ có tác động đến dữ liệu cần có cơ chế idempotency để hạn chế xử lý trùng lặp.

### Lambda asynchronous invocation

EventBridge Scheduler gọi Lambda theo cơ chế bất đồng bộ.

Lỗi phát sinh sau khi Lambda đã tiếp nhận sự kiện không đồng nghĩa với lỗi chuyển giao của Scheduler.

Cần kiểm tra và cấu hình cơ chế xử lý lỗi bất đồng bộ của Lambda để tránh retry chồng chéo hoặc mất thông tin lỗi.

## 8. Amazon CloudWatch

### Giới thiệu

Amazon CloudWatch là dịch vụ theo dõi tài nguyên và ứng dụng trên AWS.

### Ứng dụng trong đề tài

- Theo dõi Lambda Logs.
- Ghi nhận lỗi trong quá trình thực thi.
- Theo dõi số lần Lambda được kích hoạt.
- Theo dõi thời gian xử lý.
- Theo dõi hoạt động của Scheduler và SQS.
- Hỗ trợ phân tích kết quả kiểm thử.

### Lý do lựa chọn

CloudWatch cung cấp khả năng quan sát hệ thống mà không cần xây dựng một nền tảng logging riêng.

Log Retention cần được cấu hình phù hợp để hạn chế chi phí lưu trữ.

## 9. AWS IAM và LabRole

AWS Identity and Access Management hỗ trợ quản lý danh tính và quyền truy cập tài nguyên AWS.

Trong phạm vi Learner Lab, hệ thống sử dụng LabRole được cung cấp sẵn.

Các quyền cần xác minh bao gồm:

- Lambda truy cập DynamoDB.
- Lambda tạo và quản lý EventBridge Schedule.
- Scheduler kích hoạt Lambda.
- Scheduler và Lambda gửi thông điệp đến SQS.
- Lambda ghi log vào CloudWatch.
- Quyền PassRole cần thiết khi cấu hình Schedule.

Không tạo IAM User hoặc IAM Role mới.

Khả năng sử dụng LabRole phụ thuộc vào Permissions Policy, Trust Policy và giới hạn của môi trường Learner Lab.

Các quyền thực tế cần được xác minh trong quá trình thực hành.

## 10. Amazon S3

Amazon S3 là dịch vụ lưu trữ đối tượng của AWS.

S3 được xem xét để lưu các file tĩnh của frontend sau khi build.

Phương án hosting cần được kiểm tra dựa trên quyền truy cập và chính sách bảo mật của AWS Learner Lab.

Không mặc định mở quyền truy cập công khai cho bucket.

## 11. Tổng hợp vai trò các dịch vụ

| Dịch vụ | Vai trò |
|---|---|
| EventBridge Scheduler | Lập lịch và kích hoạt tác vụ |
| AWS Lambda | Xử lý nghiệp vụ và thực thi HTTP |
| API Gateway | Cung cấp HTTP API |
| DynamoDB | Lưu Job và lịch sử thực thi |
| Amazon SQS | Lưu thông tin sự kiện và tác vụ thất bại |
| CloudWatch | Logging và monitoring |
| IAM LabRole | Cấp quyền truy cập tài nguyên |
| Amazon S3 | Phương án lưu trữ frontend |

## 12. Tài liệu tham khảo

- EventBridge Scheduler: https://docs.aws.amazon.com/scheduler/latest/UserGuide/what-is-scheduler.html
- AWS Lambda: https://docs.aws.amazon.com/lambda/latest/dg/welcome.html
- API Gateway: https://docs.aws.amazon.com/apigateway/latest/developerguide/welcome.html
- DynamoDB: https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Introduction.html
- Amazon SQS: https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html
- CloudWatch: https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/WhatIsCloudWatch.html
- IAM: https://docs.aws.amazon.com/IAM/latest/UserGuide/introduction.html
- Amazon S3: https://docs.aws.amazon.com/AmazonS3/latest/userguide/Welcome.html

## 13. Kết luận

Các dịch vụ được lựa chọn phù hợp với yêu cầu xây dựng nền tảng lập lịch Serverless.

Tính khả thi của kiến trúc sẽ được xác minh thông qua quá trình thiết lập và kiểm thử trực tiếp trên AWS Learner Lab.
