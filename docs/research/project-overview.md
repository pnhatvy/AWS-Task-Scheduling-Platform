
# Tổng quan đề tài

## 1. Thông tin đề tài

- Tên đề tài: Task Scheduling Platform (Cron-as-a-Service) with EventBridge Scheduler.
- Môn học: Cloud Computing.
- Học kỳ: Đợt 2 - HK1, năm học 2026–2027.
- Giảng viên hướng dẫn: Huỳnh Xuân Phụng.
- Nhóm đề tài: Serverless.
- Số lượng thành viên: 1.
- Thời gian thực hiện: 4 tuần.

## 2. Bối cảnh và vấn đề

Trong quá trình vận hành các hệ thống phần mềm, nhiều công việc cần được thực hiện tự động theo lịch định trước, chẳng hạn như:

- Kiểm tra trạng thái hoạt động của hệ thống.
- Tạo báo cáo định kỳ.
- Đồng bộ dữ liệu giữa các hệ thống.
- Sao lưu dữ liệu.
- Cập nhật thông tin theo chu kỳ.

Phương pháp truyền thống thường sử dụng Cron Job trên máy chủ. Tuy nhiên, phương pháp này yêu cầu duy trì máy chủ hoạt động liên tục, tự quản lý lịch thực thi, xử lý lỗi và theo dõi nhật ký.

Đề tài hướng đến việc xây dựng một nền tảng lập lịch tập trung dựa trên kiến trúc Serverless của AWS, giúp giảm công việc quản trị hạ tầng và nâng cao khả năng theo dõi tác vụ.

## 3. Giải pháp đề xuất

Xây dựng nền tảng Cron-as-a-Service cho phép người dùng đăng ký các tác vụ gọi HTTP theo lịch định trước.

Amazon EventBridge Scheduler chịu trách nhiệm quản lý lịch thực thi. Khi đến thời điểm đã thiết lập, AWS Lambda được kích hoạt để thực hiện HTTP request.

Kết quả thực thi được lưu trữ trong Amazon DynamoDB. Hệ thống hỗ trợ thử lại khi xảy ra lỗi và sử dụng Amazon SQS Dead Letter Queue để lưu thông tin các tác vụ hoặc sự kiện không thể xử lý thành công.

Người dùng có thể quản lý tác vụ và theo dõi lịch sử thực thi thông qua giao diện web.

## 4. Mục tiêu đề tài

- Xây dựng hệ thống quản lý tác vụ lập lịch tập trung.
- Tự động tạo, cập nhật và xóa lịch thực thi bằng EventBridge Scheduler.
- Thực thi HTTP request bằng AWS Lambda.
- Lưu trữ cấu hình và lịch sử thực thi bằng DynamoDB.
- Xây dựng cơ chế retry và xử lý lỗi bằng SQS DLQ.
- Cung cấp giao diện quản lý và theo dõi tác vụ.
- Triển khai hệ thống trên AWS Learner Lab.
- Đánh giá khả năng hoạt động, độ trễ lập lịch và chi phí sử dụng tài nguyên.

## 5. Phạm vi chức năng

### Quản lý tác vụ

- Tạo tác vụ mới.
- Chỉnh sửa thông tin tác vụ.
- Xóa tác vụ.
- Xem danh sách và chi tiết tác vụ.
- Thiết lập HTTP Method và endpoint.
- Thiết lập lịch bằng Cron Expression hoặc Rate Expression.

### Lập lịch và thực thi

- Tạo lịch động bằng EventBridge Scheduler.
- Kích hoạt Lambda theo lịch đã đăng ký.
- Thực hiện HTTP request đến endpoint thuộc quyền sở hữu của nhóm.
- Kiểm soát thời gian chờ của HTTP request.

### Theo dõi và xử lý lỗi

- Lưu lịch sử thực thi.
- Hiển thị trạng thái thành công hoặc thất bại.
- Ghi nhận HTTP Status Code và thời gian xử lý.
- Thực hiện retry đối với lỗi phù hợp.
- Sử dụng SQS Dead Letter Queue.
- Theo dõi nhật ký bằng CloudWatch.

### Giao diện người dùng

- Trang quản lý danh sách tác vụ.
- Trang tạo và chỉnh sửa tác vụ.
- Trang lịch sử thực thi.
- Trang chi tiết kết quả thực thi.

Dashboard thống kê, tạm dừng và tiếp tục tác vụ, chạy tác vụ thủ công là các chức năng mở rộng nếu tiến độ cho phép.

## 6. Yêu cầu phi chức năng

### Bảo mật

- Chỉ thực hiện HTTP request đến endpoint thuộc quyền sở hữu của nhóm.
- Kiểm tra và xác thực dữ liệu đầu vào.
- Sử dụng LabRole có sẵn.
- Không lưu thông tin xác thực AWS trong mã nguồn.
- Kiểm soát quyền truy cập các API quản lý.

### Độ tin cậy

- Có cơ chế xử lý lỗi và retry.
- Ghi nhận kết quả của các lượt thực thi.
- Hạn chế thực thi trùng lặp đối với tác vụ có tác động đến dữ liệu.
- Đảm bảo tính nhất quán giữa cấu hình Job và Schedule.

### Khả năng mở rộng

- Sử dụng kiến trúc Serverless.
- Tách biệt thành phần quản lý tác vụ và thành phần thực thi.
- Có khả năng mở rộng trong giới hạn tài nguyên của AWS Learner Lab.

### Chi phí

- Ưu tiên các dịch vụ được quản lý và tính phí theo mức sử dụng.
- Giới hạn tần suất thực thi và số lần retry.
- Theo dõi mức sử dụng tài nguyên.
- Dọn dẹp tài nguyên sau mỗi phiên làm việc.

## 7. Kịch bản sử dụng minh họa

Người dùng tạo một tác vụ tự động tạo báo cáo doanh thu mỗi ngày lúc 07:00.

Quy trình hoạt động dự kiến:

1. Người dùng nhập thông tin tác vụ trên giao diện web.
2. API Gateway chuyển yêu cầu đến Lambda quản lý tác vụ.
3. Lambda lưu thông tin vào DynamoDB và tạo Schedule.
4. EventBridge Scheduler kích hoạt Lambda Worker theo lịch.
5. Lambda Worker gọi API tạo báo cáo do nhóm xây dựng.
6. Kết quả được lưu vào DynamoDB.
7. Nếu xảy ra lỗi phù hợp, hệ thống thực hiện retry.
8. Nếu hết số lần retry, thông tin lỗi được ghi nhận và chuyển đến DLQ theo thiết kế.
9. Người dùng theo dõi kết quả trên giao diện web.

API tạo báo cáo sử dụng dữ liệu giả lập và được xây dựng riêng để kiểm thử hệ thống.

## 8. Giới hạn triển khai

- Sử dụng AWS Learner Lab.
- Chỉ sử dụng Region us-east-1 hoặc us-west-2.
- Không tạo IAM User hoặc IAM Role mới.
- Sử dụng LabRole hoặc LabInstanceProfile có sẵn khi phù hợp.
- Gắn tag Project và Owner cho tài nguyên được hỗ trợ.
- Chỉ gọi endpoint thuộc quyền sở hữu của nhóm.
- Theo dõi ngân sách và giới hạn tài nguyên.
- Dọn dẹp tài nguyên sau mỗi phiên làm việc.
- Ghi nhận chi phí thực tế vào cuối đợt thực hiện.

## 9. Kế hoạch phát triển

### Phase 1 - Đồ án môn học

Xây dựng phiên bản hoạt động với đầy đủ chức năng quản lý tác vụ, lập lịch, thực thi, retry, DLQ và theo dõi lịch sử.

### Phase 2 - Mở rộng điều phối tác vụ

- Hỗ trợ phụ thuộc giữa các tác vụ.
- Biểu diễn workflow dưới dạng DAG.
- Nghiên cứu tích hợp AWS Step Functions.

### Phase 3 - Hệ thống Multi-tenant

- Quản lý nhiều tenant.
- Phân quyền truy cập theo tenant.
- Quản lý hạn mức sử dụng tài nguyên.

### Hướng nghiên cứu

- Độ chính xác của việc lập lịch.
- Độ trễ thực thi.
- Khả năng mở rộng khi nhiều tác vụ chạy đồng thời.
- So sánh với các phương pháp lập lịch khác.

Phase 2 và Phase 3 không thuộc phạm vi triển khai bắt buộc trong 4 tuần của môn học.

## 10. Kết quả dự kiến

- Website quản lý tác vụ.
- REST API quản lý Job.
- Hệ thống lập lịch động trên AWS.
- Lambda thực thi HTTP request.
- Cơ sở dữ liệu lưu lịch sử.
- Cơ chế retry và SQS DLQ.
- Mã nguồn và cấu hình hạ tầng trên GitHub.
- Báo cáo, minh chứng thực hành và video demo.

Các kết quả triển khai thực tế sẽ được cập nhật sau khi hoàn thành từng giai đoạn.
