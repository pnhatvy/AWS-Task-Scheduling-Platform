# Week 4 - Cost Review

## 1. Phạm vi khảo sát

- AWS account: 411466268282.
- Region được lọc: us-east-1.
- Khảo sát trước cleanup: 01–31/12/2026.
- Khảo sát sau cleanup ngày 01/01/2027: giao diện chọn 01/12/2026–01/01/2027,
  có cột Jan-01 trong bảng breakdown.
- Granularity: Daily.
- Group by: Service.

Đây là số liệu Cost Explorer hiển thị trong phạm vi account, region và
thời gian đã chọn; chưa phải số liệu phân bổ riêng cho dự án.

## 2. Kết quả quan sát

Trước và sau cleanup, Cost Explorer đều hiển thị tổng chi phí $0.00 và 10 services
trong phạm vi khảo sát tương ứng. Ảnh sau cleanup 16a/16b có Date Range,
Daily, Group by Service và bộ lọc US East (N. Virginia).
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

Full cleanup Week 4 hoàn tất ngày 01/01/2027, RunId
`ccb139cf748440eda2590c364ae0dcb9`. Tổng kết lúc 01:40:32 UTC và inspection
độc lập lúc 01:42:06 UTC xác nhận đủ 21 tài nguyên đã ghi nhận không còn,
không còn Job schedule động trong owned group tại us-east-1.
Kết quả không phải kiểm kê toàn account hoặc mọi region. Deployment state và
journal được giữ để đối chiếu; Lab đã End sau khi kiểm tra.

Hai lỗi gặp khi chạy cleanup đã được sửa và kiểm tra local: response concurrency
chưa cấu hình và phân loại mã lỗi AWS khi stderr ngắt dòng. Resume giữ nguyên
journal để đọc lại queue đã xóa rồi tiếp tục Data/Logs; không sửa phase bằng tay.
Số $0.00 sau cleanup vẫn là số đang hiển thị, chưa phải quyết toán cuối riêng dự án.

## 6. Evidence

- [Cost overview](../evidence/week-4/11a-Cost-Explorer-Service-Overview.png)
- [Service breakdown](../evidence/week-4/11b-Cost-Explorer-Service-Breakdown.png)
- [Không có lựa chọn tag](../evidence/week-4/11c-Cost-Explorer-No-Tag-Options.png)
- [Worker tags](../evidence/week-4/11d-Worker-Resource-Tags.png)
- [DynamoDB tags](../evidence/week-4/11e-DynamoDB-Resource-Tags.png)
- [SQS tags](../evidence/week-4/11f-SQS-Resource-Tags.png)

- [Cleanup execution](../evidence/week-4/15b-Cleanup-Execution-Result.png)
- [Inspection sau cleanup](../evidence/week-4/15c-Post-Cleanup-Inspection.png)
- [Cost overview sau cleanup](../evidence/week-4/16a-Post-Cleanup-Cost-Overview.png)
- [Cost breakdown sau cleanup](../evidence/week-4/16b-Post-Cleanup-Cost-Breakdown.png)
- [End Lab](../evidence/week-4/17-End-Lab.png)
