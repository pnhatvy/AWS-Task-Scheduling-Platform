
# Lựa chọn công nghệ

## 1. Tiêu chí lựa chọn

- Đáp ứng yêu cầu của giảng viên.
- Phù hợp với AWS Learner Lab.
- Có khả năng hoàn thành trong 4 tuần.
- Hạn chế chi phí vận hành.
- Phù hợp với dự án một thành viên.
- Dễ bảo trì và mở rộng.
- Có tài liệu và hệ sinh thái hỗ trợ.
- Có khả năng tái triển khai hạ tầng.

## 2. Frontend

| Công nghệ | Mục đích |
|---|---|
| React | Xây dựng giao diện web |
| TypeScript | Kiểm soát kiểu dữ liệu |
| Vite | Phát triển và build frontend |
| Tailwind CSS | Xây dựng giao diện |
| shadcn/ui | Các UI Component |
| React Router | Điều hướng trang |
| TanStack Query | Quản lý dữ liệu từ API |
| Recharts | Hiển thị biểu đồ thống kê |

### Lý do lựa chọn

React có hệ sinh thái phát triển giao diện phong phú và phù hợp với các ứng dụng quản lý.

TypeScript giúp giảm lỗi liên quan đến kiểu dữ liệu và đồng nhất cấu trúc dữ liệu giữa frontend và backend.

Vite hỗ trợ quá trình phát triển và build ứng dụng nhanh chóng.

Các thư viện giao diện giúp giảm thời gian xây dựng UI, từ đó tập trung vào các chức năng Cloud Computing.

## 3. Backend

| Công nghệ | Mục đích |
|---|---|
| Node.js | Môi trường thực thi |
| TypeScript | Ngôn ngữ phát triển |
| AWS SDK for JavaScript v3 | Tương tác với AWS Services |
| Zod | Kiểm tra dữ liệu đầu vào |
| Fetch API | Thực hiện HTTP request |

### Lý do lựa chọn

Node.js phù hợp với các tác vụ xử lý HTTP và tương tác với dịch vụ AWS.

TypeScript giúp tổ chức mã nguồn và kiểm soát kiểu dữ liệu.

AWS SDK v3 hỗ trợ quản lý EventBridge Scheduler, DynamoDB và SQS trực tiếp bằng mã nguồn.

Backend sử dụng Lambda Handler kết hợp API Gateway thay vì duy trì một Express Server hoạt động liên tục.

## 4. Cloud Infrastructure

| Thành phần | Công nghệ |
|---|---|
| Cloud Provider | Amazon Web Services |
| Environment | AWS Learner Lab |
| Region | us-east-1 |
| Architecture | Serverless |
| Compute | AWS Lambda |
| Scheduling | Amazon EventBridge Scheduler |
| API | Amazon API Gateway HTTP API |
| Database | Amazon DynamoDB |
| Message Queue | Amazon SQS |
| Monitoring | Amazon CloudWatch |
| Authorization | IAM LabRole |
| Static Storage | Amazon S3, nếu được Lab hỗ trợ |

Region us-east-1 được đề xuất để thống nhất môi trường triển khai.

Các dịch vụ phải được kiểm tra quyền truy cập thực tế trước khi triển khai.

## 5. Infrastructure as Code

### Công nghệ đề xuất

- AWS SAM.
- AWS CloudFormation.
- AWS CLI.

### Mục đích

- Khai báo tài nguyên AWS bằng mã nguồn.
- Quản lý cấu hình hạ tầng.
- Hỗ trợ tái triển khai hệ thống.
- Hạn chế sai sót khi cấu hình thủ công.
- Hỗ trợ dọn dẹp tài nguyên.

### Lưu ý

AWS SAM cần được cấu hình để sử dụng LabRole có sẵn, tránh tự động tạo IAM Role mới.

Khả năng sử dụng CloudFormation và SAM cần được xác minh trong AWS Learner Lab.

Các Schedule được tạo động trong quá trình sử dụng cần có cơ chế cleanup riêng.

## 6. Công cụ phát triển

| Công cụ | Mục đích |
|---|---|
| Visual Studio Code | Phát triển mã nguồn |
| Git | Quản lý phiên bản |
| GitHub | Lưu trữ mã nguồn và tài liệu |
| npm | Quản lý thư viện |
| Postman | Kiểm thử API |
| Vitest | Unit Testing |
| Draw.io | Thiết kế sơ đồ kiến trúc |
| Figma | Thiết kế giao diện |
| Markdown | Viết tài liệu và báo cáo |

## 7. Phiên bản công nghệ dự kiến

| Công nghệ | Phiên bản dự kiến |
|---|---|
| Node.js | 22.x |
| React | 19.x |
| TypeScript | 5.x |
| Vite | 7.x |
| Tailwind CSS | 4.x |
| AWS SDK | 3.x |
| React Router | 7.x |
| TanStack Query | 5.x |
| Zod | 4.x |
| Recharts | 3.x |

Các phiên bản trên là bộ phiên bản đề xuất, không phải danh sách phiên bản mới nhất.

Phiên bản cụ thể sẽ được xác nhận sau khi kiểm tra khả năng tương thích và môi trường Lambda Runtime.

File package-lock.json được sử dụng để cố định phiên bản thư viện đã cài đặt.

## 8. So sánh các phương án

### Lập lịch tác vụ

| Tiêu chí | Node-cron | EventBridge Scheduler |
|---|---|---|
| Máy chủ hoạt động liên tục | Cần | Không cần tự quản lý |
| Quản lý hạ tầng | Tự quản lý | AWS quản lý |
| Lập lịch động | Hỗ trợ bằng code | Hỗ trợ bằng AWS API |
| Retry và DLQ | Tự xây dựng | Hỗ trợ ở tầng chuyển giao |
| Tích hợp AWS | Cần bổ sung | Tích hợp trực tiếp |

Lựa chọn: EventBridge Scheduler.

### Backend

| Tiêu chí | EC2 + Express | API Gateway + Lambda |
|---|---|---|
| Quản lý máy chủ | Có | Không cần trực tiếp |
| Mô hình chi phí | Theo tài nguyên và thời gian hoạt động | Theo mức sử dụng |
| Mở rộng | Cần cấu hình | Dịch vụ hỗ trợ |
| Phù hợp Serverless | Thấp hơn | Cao |

Lựa chọn: API Gateway + Lambda.

### Database

| Tiêu chí | Amazon RDS | Amazon DynamoDB |
|---|---|---|
| Mô hình dữ liệu | Quan hệ | NoSQL |
| Truy vấn | SQL | Key-based và các API truy vấn |
| Quản lý năng lực | Tùy cấu hình | Hỗ trợ On-demand |
| Phù hợp dữ liệu Job và History | Có | Có |
| Yêu cầu đề tài | Không bắt buộc | Bắt buộc |

Lựa chọn: Amazon DynamoDB.

## 9. Tổ chức mã nguồn

Dự án sử dụng một GitHub repository để quản lý toàn bộ mã nguồn, tài liệu và cấu hình hạ tầng.

AWS-Task-Scheduling-Platform/
- frontend/
- backend/
- infrastructure/
- docs/
- evidence/
- worklogs/
- reports/
- tests/
- scripts/

Repository:

https://github.com/pnhatvy/AWS-Task-Scheduling-Platform

## 10. Phương án triển khai và kiểm soát chi phí

- Sử dụng DynamoDB On-demand.
- Giới hạn bộ nhớ và timeout Lambda phù hợp.
- Giới hạn tần suất lập lịch.
- Giới hạn số lần retry.
- Thiết lập thời gian lưu trữ log.
- Dọn dẹp tài nguyên sau mỗi phiên làm việc.
- Không triển khai EC2, RDS hoặc NAT Gateway nếu không cần thiết.
- Theo dõi ngân sách Learner Lab.

Không cam kết chi phí bằng 0 trước khi kiểm tra mức sử dụng thực tế.

## 11. Kết luận

Bộ công nghệ được đề xuất tập trung vào kiến trúc Serverless, khả năng tích hợp với AWS và tính khả thi trong thời gian 4 tuần.

Các công nghệ bắt buộc được xác định theo yêu cầu của giảng viên.

Các thư viện frontend, công cụ IaC và phương án hosting có thể được điều chỉnh dựa trên kết quả kiểm tra môi trường triển khai thực tế.
