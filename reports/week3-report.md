# BÁO CÁO TIẾN ĐỘ TUẦN 3

## 1. Thông tin đề tài

- **Đề tài:** Task Scheduling Platform (Cron-as-a-Service) with EventBridge Scheduler
- **Nhóm đề tài:** Serverless
- **GVHD:** TS. Huỳnh Xuân Phụng
- **Sinh viên:** Phan Nhật Vy — **MSSV:** 24110392
- **Môi trường:** AWS Academy Learner Lab, region us-east-1
- **Frontend kiểm thử:** http://localhost:5174
- **Trạng thái tuần 3:** Hoàn thành mốc tích hợp, kiểm thử và cleanup
  đã ghi nhận; các giới hạn còn lại được nêu tại mục 5.
- **Tổng thời gian ước tính:** Khoảng 10 giờ, theo ước tính hồi cứu
  được sinh viên cập nhật; phân bổ ngày 22/12 khoảng 7–8 giờ và
  ngày 24/12 khoảng 2–3 giờ.

## 2. Công việc đã thực hiện

- Tích hợp frontend với Job API và Execution History API trên AWS.
- Cấu hình Cognito để đăng nhập và đăng xuất.
- Cấu hình JWT authorizer, scope openid và CORS cho Management API.
- Triển khai và bật chức năng kích hoạt Job trong Job API Lambda.
- Kiểm thử Scheduler gọi Worker và frontend đọc lịch sử thực thi.
- Kiểm thử HTTP 500, retry và xác nhận gửi DLQ qua Worker logs.
- Cấu hình thời hạn lưu logs và hai CloudWatch alarms.
- Kiểm thử PATCH và bảo vệ xung đột version.
- Bổ sung Edit/Delete trên frontend và kiểm thử với AWS thật.
- Thu thập minh chứng, chuẩn hóa đường dẫn và push mã nguồn lên GitHub.

## 3. Kết quả đạt được

### 3.1. Xác thực và bảo vệ API

Frontend sử dụng Cognito và Authorization Code Flow với PKCE.
API client gửi access token qua Authorization header.
Management API sử dụng JWT authorizer và scope openid.

| Trường hợp | Kết quả quan sát |
|---|---|
| Đăng nhập frontend | Thành công |
| Đăng xuất frontend | Thành công |
| Request không có token | HTTP 401 |
| Request dùng token không hợp lệ | HTTP 401 trên Job API và Execution History API |
| Preflight từ http://localhost:5174 | Có các CORS headers phù hợp |
| Preflight từ https://untrusted.example | HTTP 204, không có Access-Control-Allow-Origin |

CORS kiểm soát quyền đọc response của trang web trong trình duyệt;
JWT authorizer thực hiện kiểm tra xác thực API.
Các kết quả trên là kiểm thử chức năng xác thực và CORS cơ bản,
chưa phải kiểm thử bảo mật toàn diện.

**Commit:** `2996866`; minh chứng bổ sung trong `1d62b89`.

**Minh chứng:**
[Đăng nhập](../evidence/week-3/20-Cognito-Frontend-Sign-In.png),
[JWT authorizer](../evidence/week-3/23-Management-API-JWT-Authorizer.png),
[Token sai trả 401](../evidence/week-3/66-Management-Invalid-Token-401.png),
[Origin ngoài danh sách](../evidence/week-3/67-CORS-Untrusted-Origin.png).

### 3.2. Tích hợp Job API và kích hoạt lịch

- Frontend tạo Job qua Management API, nhận HTTP 201.
- Job được lưu trong DynamoDB và có schedule ban đầu DISABLED.
- Frontend đọc và hiển thị danh sách Job từ AWS.
- Activation được bật bằng ENABLE_JOB_ACTIVATION=true trong Job API Lambda.
- Sau thao tác Activate trên frontend, Scheduler được xác minh ENABLED.
- Worker tự chạy theo lịch; frontend hiển thị execution SUCCESS,
  HTTP 200 và một attempt.
- Execution được đối chiếu bằng Job ID và Execution ID trong DynamoDB
  và CloudWatch Worker logs.

**Commit:** `2996866`; minh chứng trong `1d62b89`.

**Minh chứng:**
[Tạo Job qua API](../evidence/week-3/32a-Frontend-AWS-Create-Job-HTTP.png),
[Kết quả activation](../evidence/week-3/47-Frontend-Job-Activation-Result.png),
[Scheduler ENABLED](../evidence/week-3/48-Activated-Scheduler-State.png),
[Execution thành công](../evidence/week-3/49-Frontend-Scheduled-Execution-Success.png),
[Worker logs](../evidence/week-3/51-Scheduled-Execution-Worker-Logs.png).

### 3.3. Retry và xác nhận gửi DLQ

Job thử gọi endpoint /error do dự án quản lý, sử dụng GET,
maxRetries=2 và baseDelayMs=1000.

| Nội dung | Kết quả |
|---|---|
| HTTP response | 500 |
| Số attempts | 3 |
| Số retries | 2 |
| Thời gian chờ retry trong log | 1000 ms, sau đó 2000 ms |
| Execution status | FAILED |
| Error code | RETRY_EXHAUSTED |
| Xác nhận gửi DLQ trong Worker logs | dlqDelivery: DELIVERED |

Frontend, DynamoDB và Worker logs khớp execution thử lỗi mới.
DELIVERED cho biết Worker đã nhận xác nhận gửi thành công từ SQS.

Lần đọc trực tiếp queue chưa trả về message khớp execution mới.
Message đọc được thuộc Job thử cũ ngày 17/12.
Vì vậy, báo cáo phân biệt xác nhận gửi DLQ qua Worker logs
với việc đọc trực tiếp message mới trong queue.

Job thử lỗi đã được xóa qua API; Scheduler và trạng thái
DELETED trong DynamoDB đã được kiểm tra.

**Commit minh chứng:** `1d62b89`.

**Minh chứng:**
[Frontend FAILED](../evidence/week-3/60-Frontend-Retry-Execution-Failed.png),
[Execution DynamoDB](../evidence/week-3/63-Retry-Failed-Execution-DynamoDB.png),
[Worker xác nhận DELIVERED](../evidence/week-3/65-Retry-Worker-DLQ-Delivered.png),
[Xác minh xóa Job thử](../evidence/week-3/62-Retry-Test-Job-Deletion-Verified.png).

### 3.4. CloudWatch monitoring

- Năm Lambda log groups của dự án được đặt retention 30 ngày.
- Alarm task-scheduling-worker-errors theo dõi AWS/Lambda Errors:
  Sum >= 1 trong kỳ 300 giây.
- Alarm task-scheduling-dlq-visible theo dõi
  ApproximateNumberOfMessagesVisible: Maximum >= 1 trong kỳ 300 giây.
- Cả hai dùng một evaluation period và treat-missing-data=notBreaching.
- Không cấu hình hành động thông báo.
- DLQ alarm chuyển ALARM khi metric ghi nhận giá trị 2.
- Worker alarm ở OK do dữ liệu thiếu được xử lý theo notBreaching;
  chưa kiểm thử chuyển trạng thái bằng một lỗi Lambda mới.

HTTP task FAILED được Worker xử lý bình thường không nhất thiết
làm tăng Lambda Errors. Đây là hai loại kết quả khác nhau.

**Commit minh chứng:** `1d62b89`.

**Minh chứng:**
[Log retention](../evidence/week-3/55-CloudWatch-Log-Retention.png),
[Alarm states](../evidence/week-3/56-CloudWatch-Alarm-States.png).

### 3.5. Cập nhật Job và bảo vệ version

- PATCH thành công trả HTTP 200.
- Tên và lịch mới được đối chiếu trong DynamoDB và Scheduler.
- Schedule vẫn DISABLED sau cập nhật.
- PATCH dùng version cũ trả HTTP 409 VERSION_CONFLICT.
- Đọc nhất quán từ DynamoDB xác nhận request bị từ chối
  không thay đổi dữ liệu.

**Commit minh chứng:** `1d62b89`.

**Minh chứng:**
[PATCH thành công](../evidence/week-3/68-Job-PATCH-HTTP-Response.png),
[DynamoDB và Scheduler](../evidence/week-3/69-Job-PATCH-DynamoDB-Scheduler.png),
[Version conflict](../evidence/week-3/70-Job-PATCH-Version-Conflict.png).

### 3.6. Edit/Delete trên frontend

- Edit đọc dữ liệu và version mới nhất trước khi mở form.
- Save changes gửi PATCH kèm version.
- Tên và lịch sửa từ giao diện vẫn hiển thị đúng sau reload.
- Delete hiển thị xác nhận với tên và Job ID.
- Cancel không xóa Job; các nút hoạt động lại.
- Xác nhận Delete thành công làm danh sách tải lại.
- Scheduler được xác minh không còn schedule của Job đã xóa.
- DynamoDB giữ bản ghi với Status và ScheduleState là DELETED.
- Lịch sử của Job thử thành công trước đó vẫn đọc được sau khi xóa.

Các thao tác này được thử trên frontend local gọi AWS APIs thật.

**Commit:** `46ccffd`.

**Minh chứng:**
[Edit thành công](../evidence/week-3/71-Frontend-Edit-Job-Result.png),
[Sau reload](../evidence/week-3/72-Frontend-Edited-Job-After-Reload.png),
[Xác nhận Delete](../evidence/week-3/73-Frontend-Delete-Confirmation.png),
[Cancel Delete](../evidence/week-3/74-Frontend-Delete-Cancelled.png),
[Delete thành công](../evidence/week-3/75-Frontend-Delete-Job-Result.png),
[Xác minh AWS](../evidence/week-3/76-Frontend-Delete-AWS-Verified.png),
[Lịch sử sau xóa](../evidence/week-3/54-Execution-History-After-Job-Delete.png).

### 3.7. Script kiểm tra cấu hình tuần 3

Đã bổ sung `infrastructure/scripts/verify-week3.ps1` để tự động hóa
việc đọc và đối chiếu cấu hình AWS đã chốt.

Script kiểm tra Lambda, activation flag, DynamoDB key schema,
DLQ, Scheduler group, Management API, CORS, JWT authorizer,
routes, integrations, log retention và cấu hình alarms.

Ngày 24/12/2026, sinh viên chạy script trên AWS Learner Lab:
19 kiểm tra đạt, 0 thất bại, exit code 0.
Account được kiểm tra riêng trước các kiểm tra tài nguyên.

Trạng thái Worker alarm là OK; DLQ alarm là ALARM.
Script đánh giá cấu hình alarm, không yêu cầu mọi alarm phải ở OK.

Kết quả này không thay thế kiểm thử toàn luồng, kiểm tra tags,
đối chiếu message của một execution cụ thể, chi phí hoặc cleanup.

Qua rà soát, các script foundation cũ chưa bao phủ đầy đủ tài nguyên
tuần 3 và vẫn sử dụng retention 7 ngày. Chưa chạy lại deploy/cleanup
bằng các script cũ trên cấu hình hiện tại.

**Minh chứng:**
[Kiểm tra cấu hình AWS](../evidence/week-3/77-Week3-Configuration-Verification.png).

### 3.8. Ngân sách và cleanup môi trường

Ngày 24/12/2026, giao diện Learner Lab hiển thị Used $0 of $50.
Đây là checkpoint ngân sách, chưa phải chi phí cuối cùng đã đối soát.

Sau khi xác nhận phạm vi xóa, sinh viên đã cleanup:

- Hai HTTP API và bốn Lambda.
- Hai bảng DynamoDB và SQS DLQ.
- Scheduler group của dự án sau khi xóa các schedule thử.
- Cognito domain và user pool.
- Hai CloudWatch alarm và năm Lambda log group.

Kiểm tra độc lập sau cleanup đạt 9 PASS, 0 FAIL:
không còn các tài nguyên đã kiểm tra; Cognito domain không còn
liên kết với user pool.

Phạm vi xác minh là tài nguyên dự án đã liệt kê tại us-east-1,
không phải toàn bộ account ở mọi region.

Tuần 4 cần dựng lại môi trường AWS và cập nhật các định danh cấu hình.
Script verification vẫn được giữ để đối chiếu sau khi dựng lại;
các giá trị mặc định hiện tham chiếu môi trường tuần 3 đã xóa.

**Minh chứng:**
[Xóa Job thử còn lại](../evidence/week-3/78-Remaining-Test-Job-Deleted.png),
[Scheduler group trống](../evidence/week-3/79-Project-Scheduler-Group-Empty.png),
[Ngân sách Lab](../evidence/week-3/80-Learner-Lab-Budget-Checkpoint.png),
[Cleanup API/Lambda/alarm](../evidence/week-3/81-APIs-Lambdas-Alarms-Cleanup.png),
[Cleanup dữ liệu và logs](../evidence/week-3/82-Data-Scheduler-Logs-Cleanup.png),
[Cleanup Cognito](../evidence/week-3/83-Cognito-Cleanup.png),
[Xác minh sau cleanup](../evidence/week-3/84-Post-Cleanup-Verification.png).

Sau khi xác minh cleanup, sinh viên đã End Lab.
Giao diện hiển thị đèn AWS đỏ và thời gian 00:00.

**Minh chứng kết thúc phiên:**
[End Lab](../evidence/week-3/85-Learner-Lab-Ended.png).

## 4. Kiểm tra mã nguồn đã ghi nhận

| Kiểm tra | Kết quả |
|---|---|
| Backend tests | 52 file, 731 tests passed |
| Backend lint và kiểm tra định dạng | Đạt |
| Build Lambda | Bốn functions build thành công |
| Frontend lint | Đạt |
| Frontend TypeScript check và build | Đạt |
| Git diff whitespace checks | Đạt |

Đây là kết quả các lần chạy trong quá trình triển khai,
không phải một lần chạy mới khi soạn báo cáo.

## 5. Khó khăn và phần chưa xác minh

- Credential Learner Lab từng bị explicit deny bởi voc-cancel-cred.
  Sau khi khởi động lại phiên và cập nhật credential, đọc logs hoạt động lại.
- Một GET Job từng trả HTTP 500; lần thử sau trả 200.
  Chưa đủ log để kết luận nguyên nhân lỗi ban đầu.
- Việc xử lý mảng JSON trong PowerShell từng gây lỗi lọc output;
  đã sửa cách duyệt từng phần tử.
- Chưa đọc trực tiếp được message DLQ khớp execution thử lỗi mới.
- Message ngày 17/12 vẫn đọc được trong phiên ngày 22/12 dù queue báo
  retention 4 ngày; nguyên nhân chưa được xác minh.
- Automatic recovery cho Job kẹt ACTIVATING chưa triển khai.
- Chưa xác minh hosted frontend deployment.
- Đã bổ sung script verification chỉ đọc; các script deploy/cleanup
  foundation cũ chưa được cập nhật cho toàn bộ cấu hình tuần 3.
  Các khoảng trống kiểm thử vẫn cần rà soát.
- Cleanup đã được xác minh trong phạm vi tài nguyên dự án tại us-east-1.
  Checkpoint Lab hiển thị Used $0 of $50; chi phí cuối cùng chưa được đối soát.

## 6. Thời gian và worklog

Tổng thời gian sinh viên ước tính hồi cứu: khoảng 10 giờ.

| Ngày | Phân bổ thời gian ước tính |
|---|---|
| 22/12/2026 | Khoảng 7–8 giờ |
| 24/12/2026 | Khoảng 2–3 giờ |

Sinh viên đã cập nhật ước tính ngày 22/12 từ 5–6 giờ thành 7–8 giờ.
Thời lượng ngày 24/12 được phân bổ từ tổng ước tính khoảng 10 giờ.
Các khoảng theo ngày không phải số đo độc lập; chưa có nhật ký
bấm giờ cho từng công việc.

Yêu cầu tối thiểu: 8 giờ/tuần.

Chi tiết: [Worklog tuần 3](../worklogs/week3-worklog.md).

## 7. Sản phẩm và commit

- GitHub: https://github.com/pnhatvy/AWS-Task-Scheduling-Platform
- Minh chứng: [evidence/week-3](../evidence/week-3/)

| Commit | Nội dung |
|---|---|
| 2996866 | Cognito authentication và AWS activation integration |
| 6c68ffc | Chuẩn hóa đường dẫn evidence và các liên kết tài liệu |
| 1d62b89 | Minh chứng tích hợp, bảo mật và monitoring đến ảnh 70 |
| 46ccffd | Edit/Delete frontend và minh chứng 71–76 |

## 8. Sử dụng AI hỗ trợ

Codex hỗ trợ phân tích code, đề xuất giải pháp, cung cấp code và lệnh,
hướng dẫn kiểm thử, đối chiếu kết quả và soạn nội dung tài liệu.

Sinh viên thực hiện chỉnh sửa mã nguồn, chạy kiểm tra, thao tác AWS,
thu thập minh chứng và commit/push.
Các kết quả chưa xác minh được ghi rõ trong báo cáo.

## 9. Kế hoạch tuần 4

- Dựng lại môi trường AWS và cập nhật API/Cognito IDs trong cấu hình.
- Đối chiếu cấu hình bằng verify-week3.ps1 sau khi cập nhật tham số.
- Rà và bổ sung kiểm thử regression trong phạm vi chức năng đã chốt.
- Cập nhật hoặc bổ sung automation triển khai/cleanup theo phương án được duyệt.
- Hoàn thiện triển khai frontend, demo và báo cáo cuối theo yêu cầu bài.
- Tiếp tục theo dõi ngân sách, đối soát chi phí và cleanup sau kiểm thử.

Các giới hạn tại mục 5 được giữ rõ; không coi kết thúc mốc tuần 3
là đã xử lý toàn bộ technical debt hoặc hoàn thành sản phẩm cuối.
