# WEEK 3 - WORKLOG

## 1. Thông tin sinh viên

| Thông tin | Nội dung |
|---|---|
| Sinh viên | Phan Nhật Vy |
| MSSV | 24110392 |
| Đề tài | Task Scheduling Platform (Cron-as-a-Service) |
| Tuần thực hiện | Week 3 |
| Vai trò | Phát triển, triển khai, kiểm thử và viết tài liệu |
| Trạng thái | Hoàn thành mốc tuần 3 đã ghi nhận |

## 2. Nhật ký thời gian

| Ngày | Nội dung phiên làm việc | Thời gian ước tính |
|---|---|---|
| 22/12/2026 | Tích hợp frontend với AWS; cấu hình Cognito, JWT và CORS; triển khai activation; kiểm thử thực thi, retry, DLQ, monitoring và quản lý Job; thu thập minh chứng và cập nhật GitHub | Khoảng 7–8 giờ |
| 24/12/2026 | Cập nhật tài liệu; rà scripts foundation; bổ sung và chạy verification đạt 19 PASS / 0 FAIL; kiểm tra ngân sách; cleanup tài nguyên dự án và xác minh sau cleanup | Khoảng 2–3 giờ |

Tổng thời gian do sinh viên ước tính hồi cứu: khoảng 10 giờ.
Thời lượng ngày 22/12 được sinh viên ước tính khoảng 7–8 giờ. Ngày 24/12 được phân bổ phần còn lại
từ tổng thời gian ước tính.

Các khoảng theo ngày là phân bổ gần đúng, không phải số đo độc lập.
Chưa có nhật ký bấm giờ riêng cho từng nhóm công việc.
Yêu cầu tối thiểu: 8 giờ/tuần.

## 3. Công việc và kết quả đã kiểm chứng

| Nhóm việc | Kết quả | Minh chứng tuần 3 |
|---|---|---|
| Xác thực frontend | Đăng nhập và đăng xuất bằng Cognito | 14–21 |
| Bảo vệ Management API | JWT authorizer, scope openid; request thiếu hoặc sai token trả 401 | 22–29, 43–44, 66 |
| CORS | Origin localhost được phép; origin ngoài danh sách không nhận header cho phép | 29, 67 |
| Tạo và đọc Job | Frontend gọi AWS API; đối chiếu DynamoDB và Scheduler | 31–36 |
| Kích hoạt lịch | Triển khai code, bật activation flag và kiểm thử từ frontend | 37–48 |
| Thực thi thành công | Scheduler gọi Worker; execution SUCCESS, HTTP 200 | 49–51 |
| Xóa Job thử thành công | Schedule được xóa; lịch sử thực thi vẫn đọc được | 52–54 |
| Monitoring | Log retention 30 ngày; cấu hình alarm Worker Errors và DLQ | 55–57 |
| Retry và gửi DLQ | HTTP 500, ba attempts, hai retries; Worker logs ghi DELIVERED | 58–65 |
| PATCH và version conflict | Cập nhật đồng bộ với Scheduler; version cũ trả 409 và không đổi dữ liệu | 68–70 |
| Edit/Delete frontend | Edit lưu được sau reload; Cancel không xóa; xác nhận Delete được đối chiếu trên AWS | 71–76 |
| Verification cấu hình AWS | Script chỉ đọc kiểm tra cấu hình; ngày 24/12/2026 đạt 19 PASS, 0 FAIL, exit code 0 | 77 |
| Cleanup và ngân sách | Lab hiển thị Used $0 of $50 tại checkpoint; đã xóa tài nguyên dự án theo phạm vi duyệt, xác minh sau cleanup đạt 9 PASS / 0 FAIL tại us-east-1 | 78–84 |
| Kết thúc phiên | End Lab sau khi xác minh cleanup; đèn AWS đỏ, thời gian 00:00 | 85 |

Minh chứng nằm trong `evidence/week-3/`.
Một số số thứ tự có hậu tố a/b và tương ứng nhiều ảnh.

## 4. Khó khăn và giới hạn còn lại

- Phiên credential Learner Lab từng bị policy voc-cancel-cred chặn.
  Sau khi khởi động lại phiên và cập nhật credential, quyền đọc logs
  hoạt động trở lại.
- Một request GET Job từng trả HTTP 500; request sau khi khôi phục
  phiên lab trả 200. Chưa đủ log để kết luận nguyên nhân lỗi ban đầu.
- Lệnh xử lý mảng JSON trong PowerShell từng gây lỗi hiển thị;
  đã điều chỉnh để duyệt từng phần tử.
- Đã xác minh frontend, DynamoDB và Worker logs khớp execution lỗi mới.
  Worker ghi nhận dlqDelivery: DELIVERED, nhưng chưa đọc trực tiếp được
  message SQS khớp execution đó.
- Message cũ ngày 17/12 vẫn được đọc trong phiên ngày 22/12 dù queue
  báo retention 4 ngày; nguyên nhân chưa được xác minh.
- Automatic recovery cho Job kẹt ở ACTIVATING chưa triển khai.
- Chưa xác minh triển khai frontend lên môi trường hosting.
- Chưa kiểm thử alarm Worker Errors bằng một lỗi Lambda mới.
- Ngày 24/12 đã xác minh cleanup các tài nguyên dự án được liệt kê
  tại us-east-1, đạt 9 PASS / 0 FAIL. Kết quả không phải kiểm kê toàn
  account ở mọi region.
- Checkpoint ngân sách Lab hiển thị Used $0 of $50.
  Chưa có số liệu chi phí cuối cùng được đối soát.

## 5. Commit đã lưu trên GitHub

| Commit | Nội dung |
|---|---|
| 2996866 | Cognito authentication và tích hợp AWS activation |
| 6c68ffc | Chuẩn hóa đường dẫn evidence theo tuần |
| 1d62b89 | Minh chứng tích hợp, bảo mật và monitoring đến ảnh 70 |
| 46ccffd | Edit/Delete frontend và minh chứng 71–76 |
| 1f58163 | Báo cáo tiến độ và worklog tuần 3 |
| 0d5d136 | Script verification AWS chỉ đọc và minh chứng 77 |

## 6. Kế hoạch tuần 4

- Dựng lại môi trường AWS và cập nhật các định danh cấu hình.
- Chạy verification sau khi cập nhật tham số.
- Rà regression và các giới hạn đã ghi nhận trong phạm vi được duyệt.
- Hoàn thiện automation, triển khai frontend, demo và báo cáo cuối.
- Theo dõi ngân sách, đối soát chi phí và cleanup sau kiểm thử.

## 7. Sử dụng công cụ AI

Codex hỗ trợ phân tích code, đề xuất phương án, cung cấp code và lệnh,
hướng dẫn kiểm thử, đối chiếu output và soạn nội dung tài liệu.

Sinh viên thực hiện chỉnh sửa file, chạy kiểm tra, thao tác AWS,
thu thập minh chứng và commit/push.
Kết quả được ghi theo output và minh chứng đã cung cấp;
các phần chưa xác minh được nêu riêng.
