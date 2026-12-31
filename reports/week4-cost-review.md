# Week 4 - Cost Review

## 1. Phạm vi khảo sát

- AWS account: 411466268282.
- Region được lọc: us-east-1.
- Khoảng thời gian chọn trong Cost Explorer: 01-31/12/2026.
- Granularity: Daily.
- Group by: Service.

Đây là số liệu Cost Explorer hiển thị trong phạm vi account, region và
thời gian đã chọn; chưa phải số liệu phân bổ riêng cho dự án.

## 2. Kết quả quan sát

Cost Explorer hiển thị tổng chi phí $0.00 và 10 services.
Các service trong bảng breakdown đều hiển thị tổng $0.00.

Không kết luận hệ thống luôn miễn phí hoặc chi phí cuối cùng bằng 0.
Số tiền hiển thị có giới hạn về độ chính xác và thời điểm cập nhật;
kỳ hiện tại chưa được xem là số liệu quyết toán cuối cùng.

Bảng còn có các service không thuộc deployment Week 4 hiện tại,
ví dụ SNS và CloudFormation. Vì vậy không quy toàn bộ danh sách
service của account thành tài nguyên của dự án.

## 3. Tags và giới hạn phân bổ chi phí

Danh sách Tag trong Cost Explorer trả về 0 results.
Chưa xác định nguyên nhân; chưa lấy được báo cáo chi phí theo tag Project.

Kiểm tra trực tiếp trên tài nguyên xác nhận:

| Tài nguyên | Project | Owner |
|---|---|---|
| task-scheduling-worker | AWS-Task-Scheduling-Platform | 24110392 |
| TaskSchedulingJobs | AWS-Task-Scheduling-Platform | 24110392 |
| TaskSchedulingExecutions | AWS-Task-Scheduling-Platform | 24110392 |
| task-scheduling-dlq | AWS-Task-Scheduling-Platform | 24110392 |

Đây là các tài nguyên đã kiểm tra trực tiếp, không phải xác nhận
tags của toàn bộ tài nguyên trong account.

## 4. Biện pháp kiểm soát chi phí

- Dùng Lambda và DynamoDB on-demand, không duy trì EC2/RDS/NAT Gateway.
- Giới hạn HTTP timeout và số lần retry.
- Cấu hình CloudWatch log retention 30 ngày.
- Gỡ lịch Job thử nghiệm sau khi kiểm thử.
- Disable lịch recovery sau khi hoàn thành bài test.
- Có scripts inspect, cleanup và xác minh tài nguyên sau cleanup.

Đây là các quyết định kiểm soát tài nguyên; chưa đo được số tiền
tiết kiệm so với một cấu hình đối chứng.

## 5. Cleanup

Full cleanup Week 4 chưa hoàn thành tại thời điểm lập báo cáo này.
Cần hoàn tất demo trước khi cleanup, rồi bổ sung kết quả và evidence.
End Lab không được dùng thay cho bằng chứng tài nguyên đã được xóa.

## 6. Evidence

- [Cost overview](../evidence/week-4/11a-Cost-Explorer-Service-Overview.png)
- [Service breakdown](../evidence/week-4/11b-Cost-Explorer-Service-Breakdown.png)
- [Không có lựa chọn tag](../evidence/week-4/11c-Cost-Explorer-No-Tag-Options.png)
- [Worker tags](../evidence/week-4/11d-Worker-Resource-Tags.png)
- [DynamoDB tags](../evidence/week-4/11e-DynamoDB-Resource-Tags.png)
- [SQS tags](../evidence/week-4/11f-SQS-Resource-Tags.png)
