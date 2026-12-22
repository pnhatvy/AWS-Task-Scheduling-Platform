# WEEK 2 - WORKLOG

## 1. Thông tin sinh viên

| Thông tin | Nội dung |
|---|---|
| Sinh viên | Phan Nhật Vy |
| MSSV | 24110392 |
| Đề tài | Task Scheduling Platform (Cron-as-a-Service) |
| Tuần thực hiện | Week 2 |
| Vai trò | Trưởng nhóm; phát triển và kiểm thử hệ thống |

## 2. Nhật ký công việc

| STT | Công việc | Vai trò | Kết quả tuần 2 | Thời gian (giờ) |
|---:|---|---|---|---:|
| 1 | Rà soát project và cấu hình backend | Developer | Đã thực hiện | 0,5 |
| 2 | Chuẩn hóa backend và tái triển khai AWS Foundation | Developer / Cloud Engineer | Đã thực hiện | 0,5 |
| 3 | Phát triển Job Management API | Backend Developer | Có triển khai cục bộ | 1 |
| 4 | Kiểm thử tạo, đọc, cập nhật và xóa Job trên AWS | Tester | Đã kiểm thử các thao tác cơ bản | 1 |
| 5 | Phát triển quản lý schedule động | Backend Developer | Có triển khai cục bộ | 1 |
| 6 | Kiểm thử kích hoạt schedule và HTTP API thử nghiệm | Cloud Engineer / Tester | Đã kiểm thử trên AWS | 1 |
| 7 | Phát triển và kiểm thử Worker, retry và DLQ | Backend Developer / Tester | Đã kiểm thử các trường hợp chính | 1 |
| 8 | Phát triển và kiểm thử Execution History API | Backend Developer / Tester | Đã kiểm thử đọc lịch sử | 1,5 |
| 9 | Xây dựng khung giao diện React | Frontend Developer | Có Dashboard, Jobs và Executions | 1 |
| 10 | Kiểm thử tạo Job, danh sách và lịch sử rỗng với mock API | Frontend Developer / Tester | Đã kiểm thử một phần | 1 |
| 11 | Tích hợp và kiểm thử các luồng AWS riêng lẻ | Cloud Engineer / Tester | Đã kiểm thử một phần | 0,75 |
| 12 | Phân tích và xử lý lỗi phát sinh | Developer | Đã thực hiện trong quá trình kiểm thử | 0,75 |
| 13 | Cập nhật tài liệu, GitHub và minh chứng | Documentation | Đã thực hiện | 0,5 |
| 14 | Tổng hợp báo cáo và worklog | Documentation | Hoàn thiện bản báo cáo tuần 2 | 0,5 |
| | **Tổng thời gian** | | | **12** |

Thời gian từng công việc được phân bổ ước tính dựa trên tổng thời gian thực hiện trong tuần. Tổng thời gian: **12 giờ**. Yêu cầu tối thiểu: **8 giờ/tuần**.

## 3. Sản phẩm và kết quả đã thực hiện

- Mã nguồn Job Management API, Scheduler Service, Worker và Execution History API.
- Kết quả kiểm thử Job API, Worker, Scheduler, retry và DLQ trên AWS.
- Kết quả kiểm thử HTTP activation với API Gateway và Lambda thử nghiệm.
- Giao diện React với Dashboard, Jobs và Executions; mock API kiểm thử cục bộ.
- Kết quả kiểm thử backend: 51 file và 724 bài kiểm thử đạt.
- Minh chứng trong `evidence/week-2` và báo cáo tiến độ tuần 2.

## 4. Khó khăn

- Cần đồng bộ trạng thái Job giữa DynamoDB và EventBridge Scheduler khi kích hoạt.
- Event Scheduler từng không hợp lệ do mã hóa target; đã điều chỉnh và thử thành công.
- Chưa hoàn thiện API chính thức, CORS và xác thực để frontend kết nối AWS.
- Cần tiếp tục rà soát tài nguyên AWS còn lại và chi phí Learner Lab.

## 5. Kế hoạch tiếp theo

- Kết nối frontend với Job API và Execution History API thật.
- Hoàn thiện CORS, xác thực và phân quyền.
- Hoàn thiện route kích hoạt Job trong bản triển khai chính thức.
- Nghiên cứu xử lý Job bị kẹt ở trạng thái ACTIVATING.
- Bổ sung giám sát CloudWatch và rà soát tự động hóa triển khai.
- Kiểm thử tích hợp toàn bộ luồng từ frontend đến các dịch vụ AWS.

## 6. Liên kết

- GitHub: https://github.com/pnhatvy/AWS-Task-Scheduling-Platform
- [Week 2 Report](../reports/week2-report.md)
- [AWS Resources](../infrastructure/aws-resources.md)
- [Deployment Guide](../infrastructure/deployment-guide.md)