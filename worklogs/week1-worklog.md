
# WEEK 1 - WORKLOG

## 1. Thông tin sinh viên

| Thông tin | Nội dung |
|---|---|
| Sinh viên | Phan Nhật Vy |
| MSSV | 24110392 |
| Đề tài | Task Scheduling Platform (Cron-as-a-Service) |
| Tuần thực hiện | Week 1 |
| Vai trò | Individual Developer |


## 2. Nhật ký công việc

| STT | Công việc | Vai trò | Kết quả | Thời gian (giờ) |
|---:|---|---|---|---:|
| 1 | Khởi tạo GitHub Repository và cấu trúc dự án | Developer | Hoàn thành | 0.5 |
| 2 | Nghiên cứu đề tài và các dịch vụ AWS | Researcher | Hoàn thành | 0.75 |
| 3 | Lựa chọn Technology Stack | Researcher | Hoàn thành | 0.25 |
| 4 | Thiết kế kiến trúc và các sơ đồ hệ thống | System Designer | Hoàn thành | 1.0 |
| 5 | Thiết kế Database, REST API và định hướng UI/UX | System Designer | Hoàn thành | 1.0 |
| 6 | Chuẩn bị AWS Academy Learner Lab | Cloud Engineer | Hoàn thành | 0.25 |
| 7 | Triển khai DynamoDB và SQS | Cloud Engineer | Hoàn thành | 0.5 |
| 8 | Triển khai Lambda Demo API và API Gateway | Backend Developer | Hoàn thành | 0.75 |
| 9 | Triển khai Lambda Worker | Backend Developer | Hoàn thành | 1.0 |
| 10 | Kiểm thử Success, Failure và Retry | Tester | Hoàn thành | 0.75 |
| 11 | Triển khai và kiểm thử EventBridge Scheduler | Cloud Engineer | Hoàn thành | 0.75 |
| 12 | Kiểm tra CloudWatch và lưu minh chứng | Cloud Engineer | Hoàn thành | 0.5 |
| 13 | Hoàn thiện tài liệu triển khai và test fixtures | Developer | Hoàn thành | 0.5 |
| 14 | Kiểm tra ngân sách, cleanup và End Lab | Cloud Engineer | Hoàn thành | 0.5 |
| 15 | Tổng hợp báo cáo và Worklog | Documentation | Hoàn thành | 0.5 |
| | **Tổng thời gian** | | | **9.5** |

Thời gian của từng công việc được phân bổ ước tính dựa trên tổng thời gian thực hiện trong tuần.

Tổng thời gian thực hiện: 9.5 giờ (9 giờ 30 phút).

Thời gian yêu cầu tối thiểu: 8 giờ/tuần.

Mức độ đáp ứng yêu cầu thời gian: 118.75%.

## 3. Sản phẩm hoàn thành

- GitHub Repository và cấu trúc dự án.
- Tài liệu nghiên cứu đề tài.
- Tài liệu lựa chọn công nghệ.
- Sơ đồ kiến trúc tổng thể.
- Sơ đồ Job Management.
- Sơ đồ Job Execution.
- Sơ đồ Retry Handling.
- Tài liệu thiết kế Database.
- Tài liệu thiết kế REST API.
- OpenAPI Specification.
- Lambda Demo API.
- Lambda Worker.
- AWS Resources Documentation.
- Deployment Guide.
- Lambda Test Events.
- Execution History CSV.
- Minh chứng triển khai và kiểm thử AWS.
- Báo cáo tiến độ tuần 1.

## 4. Khó khăn

- Giới hạn quyền trong AWS Academy Learner Lab.
- Lỗi khi thực hiện tagging API Gateway bằng AWS CLI.
- Phân biệt các cơ chế retry trong kiến trúc Serverless.
- Quản lý cấu hình và khả năng tái triển khai tài nguyên AWS.

## 5. Kế hoạch tiếp theo

- Phát triển Job Management API.
- Tích hợp DynamoDB Jobs vào Worker.
- Quản lý EventBridge Schedule động.
- Phát triển Execution History API.
- Thiết kế UI/UX.
- Phát triển Frontend.
- Kiểm thử và tích hợp hệ thống.

## 6. Liên kết

- GitHub: https://github.com/pnhatvy/AWS-Task-Scheduling-Platform
- [Week 1 Report](../reports/week1-report.md)
- [AWS Resources](../infrastructure/aws-resources.md)
- [Deployment Guide](../infrastructure/deployment-guide.md)
