# Week 4 - Kết quả kiểm thử và phân tích

## 1. Phạm vi và nguồn bằng chứng

- Dự án: Task Scheduling Platform, Phase 1.
- AWS Learner Lab account: `411466268282`; region: `us-east-1`.
- Các phiên AWS được ghi nhận: 28/12/2026, 31/12/2026 và 01/01/2027.
- Frontend: React chạy local tại `http://localhost:5174`, gọi AWS APIs thật.
- Báo cáo tổng hợp kết quả đã thực hiện; không phải một lần chạy lại toàn bộ test suite.
- Evidence: [Week 4](../evidence/week-4/). Mỗi kết luận bên dưới chỉ áp dụng
  cho kịch bản và tài nguyên đã kiểm tra.

Phân biệt ba lớp bằng chứng: local automated checks, infrastructure tests dùng
AWS mock và kiểm thử tích hợp thực tế trên AWS. Không cộng các con số này
thành một tỷ lệ PASS chung hoặc suy ra coverage toàn hệ thống.

## 2. Kiểm tra local đã ghi nhận

| Nhóm | Kết quả đã ghi nhận | Giới hạn |
|---|---|---|
| Backend readiness trước rebuild | 59 test files / 881 tests, lint và build năm Lambda đạt | Checkpoint lịch sử, không phải full suite mới chạy ngày 31/12 |
| Local readiness runner | 34 checks PASS | Bao gồm scripts/plans/mocks và app checks; không chứng minh AWS đã chạy |
| Demo handler và endpoint validator sau sửa routes | 2 files / 42 tests PASS ngày 31/12 | Không thay thế request qua API Gateway hoặc scheduled POST |
| API permission tests | GET + exact POST accepted; POST wildcard/cross-API rejected; migration, denial, lost response và retry được kiểm tra bằng mock | Không phải cố tình gây AccessDenied/lost response trên AWS thật |
| Bootstrap verifier tests cập nhật | Healthy mock 20 PASS / 0 FAIL; thiếu POST permission bị phát hiện; giữ read-only behavior | Không phải full live verifier mới trên runtime đang bật flags |
| Frontend history và Dashboard | ESLint, TypeScript/Vite build đạt sau mỗi nhóm thay đổi | Chưa có automated browser test suite được ghi nhận cho nhóm này |

Nguồn: [readiness checklist](../infrastructure/week4-readiness.md),
[local check evidence](../evidence/week-4/01b-Local-Readiness-Checks.png)
và output các lần chạy test trong quá trình triển khai.
Một số output local được lưu qua terminal, chưa có ảnh riêng.

## 3. Kiểm thử deployment, authentication và Job management trên AWS

| ID | Kịch bản và kết quả mong đợi | Kết quả quan sát | Evidence |
|---|---|---|---|
| AWS-01 | Rebuild các pha và kiểm tra bootstrap | Data, Compute, Auth, Api, Monitoring hoàn thành; verifier bản 28/12 đạt 20 PASS / 0 FAIL | [Bootstrap summary](../evidence/week-4/04-Bootstrap-Verification-Summary.png) |
| AWS-02 | Cognito sign-in/sign-out | Đăng nhập hiện demo-owner; đăng xuất trở về màn hình sign-in | [Sign-in](../evidence/week-4/05-Frontend-Authentication.png), [sign-out](../evidence/week-4/05b-Frontend-Sign-Out.png) |
| AWS-03 | Tạo Job và đọc lại | Job được tạo; dữ liệu còn sau reload, schedule DISABLED | [Create](../evidence/week-4/06b-Frontend-Create-Job.png), [reload](../evidence/week-4/06c-Created-Job-After-Reload.png) |
| AWS-04 | Edit và đồng bộ schedule | Tên/expression mới còn sau reload; DynamoDB và Scheduler khớp rate(10 minutes), DISABLED | [Edit AWS readback](../evidence/week-4/06f-Edited-Job-AWS-Verified.png) |
| AWS-05 | Hủy và xác nhận Delete | Cancel giữ Job; Delete gỡ khỏi danh sách sau reload; DDB DELETED và không còn schedule | [Cancel](../evidence/week-4/06h-Delete-Cancelled.png), [delete readback](../evidence/week-4/06k-Delete-AWS-Verified.png) |
| AWS-06 | Request không có token hoặc token không hợp lệ | Cả hai trường hợp trả HTTP 401 | [Missing token](../evidence/week-4/07a-Missing-Token-401.png), [invalid token](../evidence/week-4/07b-Invalid-Token-401.png) |
| AWS-07 | Hai tab edit với version cũ | Stale write trả HTTP 409; dữ liệu đã lưu từ tab A được giữ | [409](../evidence/week-4/07c-Version-Conflict-409.png), [data preserved](../evidence/week-4/07d-Version-Conflict-Data-Preserved.png) |
| AWS-08 | Activate và scheduled GET | Schedule ENABLED trỏ Worker; history SUCCESS, HTTP 200, Attempts 1; DDB/logs có execution khớp | [Scheduler](../evidence/week-4/08c-Scheduler-Enabled.png), [DDB](../evidence/week-4/08h-DynamoDB-Execution-Verified.png), [logs](../evidence/week-4/08i-Worker-Execution-Logs.png) |
| AWS-09 | Xóa Job thành công nhưng giữ history | Job schedule không còn; history đã lưu vẫn đọc được | [Retained history](../evidence/week-4/08f-Execution-History-After-Deletion.png), [schedule removed](../evidence/week-4/08g-Successful-Job-Schedule-Removed.png) |

Bootstrap AWS-01 là cấu hình ngày 28/12, trước khi mở rộng Demo routes.
Không dùng kết quả đó để khẳng định bản verifier cập nhật ngày 31/12 đã
chạy lại toàn bộ trên AWS với runtime flags đang bật.

## 4. Recovery, retry, DLQ và alarms

| ID | Kịch bản | Kết quả và giới hạn | Evidence |
|---|---|---|---|
| AWS-10 | Controlled stale ACTIVATING fixture, actual schedule DISABLED; bật periodic recovery | Job version 3 -> 5, ACTIVE/ENABLED, schedule thực tế ENABLED; token/lease được xóa. Log RECOVERED, batch COMPLETED, recoveredCount 1, failedCount 0 | [Fixture](../evidence/week-4/09c-Stale-Activation-Fixture.png), [readback](../evidence/week-4/09e-Recovery-Result-AWS.png), [log](../evidence/week-4/09fa-Recovery-Execution-Logs.png) |
| AWS-11 | Các lượt recovery sau thành công | Không còn candidate cần xử lý; sau test gỡ Job schedule và disable recovery schedule | [Later batch](../evidence/week-4/09fb-Recovery-Execution-Logs.png), [test stopped](../evidence/week-4/09g-Recovery-Test-Stopped.png) |
| AWS-12 | GET endpoint /error trả HTTP 500 | FAILED, 3 attempts, 2 retries; Worker ghi RETRY_EXHAUSTED và dlqDelivery DELIVERED | [Frontend](../evidence/week-4/10c-Retry-Execution-Failed.png), [retry logs](../evidence/week-4/10g-Retry-Worker-Logs.png), [final log](../evidence/week-4/10h-Alarm-State-After-DLQ.png) |
| AWS-13 | Đọc trực tiếp DLQ và đối chiếu execution | Message WORKER, HTTP 500, attemptCount 3, RETRY_EXHAUSTED; executionId/scheduledAt khớp DynamoDB | [DLQ body](../evidence/week-4/10e-DLQ-Message-Verified.png), [exact DDB execution](../evidence/week-4/10f-DLQ-Execution-Correlated.png) |
| AWS-14 | DLQ visible-message alarm | Baseline OK; sau test chuyển ALARM với datapoint đạt ngưỡng | [Baseline](../evidence/week-4/10a-Alarm-Baseline.png), [after DLQ](../evidence/week-4/10h-Alarm-State-After-DLQ.png) |
| AWS-15 | Invoke Worker đồng bộ một lần với event {} | API Invoke trả StatusCode 200 nhưng FunctionError Unhandled; response Invalid execution event. Worker Errors alarm chuyển ALARM với datapoint 1 | [Invocation error](../evidence/week-4/10i-Worker-Controlled-Invocation-Error.png), [alarm](../evidence/week-4/10j-Worker-Error-Alarm.png) |

Fixture recovery được chủ động tạo trên AWS; chưa chứng minh một lỗi crash thật
hoặc mọi trường hợp concurrent invocations, expired ownership và schedule mismatch.
Lượt recovery không còn candidate không thay thế test concurrent ownership.

Trong ảnh DLQ có cùng MessageId xuất hiện lặp. Lệnh đọc ban đầu dùng visibility
timeout 0 và chưa tắt CLI auto-pagination; không dùng các dòng lặp đó làm bằng
chứng Worker đã gửi nhiều message giống nhau hoặc SQS bảo đảm exactly-once.

HTTP task FAILED và Lambda invocation failed là hai kết quả khác nhau.
Worker có thể xử lý HTTP 500, ghi FAILED và gửi DLQ mà invocation vẫn hoàn tất.
Vì vậy alarm Lambda Errors được kiểm tra bằng lỗi event riêng có kiểm soát;
StatusCode 200 của API Invoke không đồng nghĩa hàm thực thi thành công.

## 5. Hoàn thiện và kiểm thử ngày 31/12

| ID | Kịch bản | Kết quả | Evidence |
|---|---|---|---|
| AWS-16 | Sửa lệch Demo deployment routes và POST permission | Thêm 6 routes, đủ 8; cùng integration; giữ GET permission, bổ sung POST đúng path; readback đạt, không yêu cầu update Lambda environment | [Route readback](../evidence/week-4/12a-Demo-Routes-Updated.png) |
| AWS-17 | Gọi GET/POST trực tiếp qua Demo HTTP API | GET /demo/health và POST /demo/reports trả 200; POST nhận JSON và key hợp lệ, trả simulated true | [Smoke](../evidence/week-4/12b-Demo-GET-POST-Smoke.png) |
| AWS-18 | Tạo/activate scheduled POST Job | SUCCESS/200, 1 attempt, 0 retries; method POST và endpoint được đối chiếu DDB; schedule sau Delete trả [] | [Create](../evidence/week-4/12c-POST-Job-Created.png), [history](../evidence/week-4/12d-POST-Execution-Success.png), [DDB/removal](../evidence/week-4/12e-POST-AWS-Verified.png) |
| UI-01 | Tra history Job POST đã xóa | Đúng Job ID; method, endpoint, execution ID, attempts/retries và timing được hiển thị | [Details](../evidence/week-4/13a-History-Execution-Details.png) |
| UI-02 | Từ kết quả thành công, tìm not-a-job-id | Hiện lỗi Invalid UUID cho ID mới; kết quả cũ và Load more không còn hiển thị | [Search error](../evidence/week-4/13b-History-Search-Error-Clears-Results.png) |
| UI-03 | View history từ Job chưa chạy | Tự điền đúng Job ID và tải empty state; không cần nhập tay. Job tạm giữ DISABLED, sau đó đã Delete Job thử | [Action](../evidence/week-4/13c-Job-View-History-Action.png), [empty](../evidence/week-4/13d-History-Navigation-Empty.png) |
| UI-04 | Jobs mặc định và Dashboard shortcuts | Đã kiểm tra F5 mở Jobs và hai nút điều hướng đúng; ảnh ghi lại giao diện tương ứng | [Default](../evidence/week-4/14a-Default-Jobs-Page.png), [shortcuts](../evidence/week-4/14b-Dashboard-Workspace-Shortcuts.png) |

POST /demo/reports là endpoint mô phỏng để kiểm thử HTTP, không tạo báo cáo
nghiệp vụ thật. Test thành công không chứng minh hiệu ứng idempotent ở một
dịch vụ bên ngoài; Worker không cam kết exactly-once HTTP execution.

## 6. Số đo và cách diễn giải

| Mẫu | Giá trị ghi nhận | Ý nghĩa |
|---|---|---|
| Scheduled POST, scheduledAt 2026-12-31T05:26:13.000Z | HTTP 200, attempts 1, retries 0 | Một execution thành công đã đối chiếu frontend và DynamoDB |
| Execution duration của mẫu POST | 899 ms | Thời gian lifecycle từ startedAt đến lúc finalize; không phải phép đo riêng network/HTTP round-trip |
| Schedule-to-start delay của mẫu POST | 42,044 ms | Khoảng scheduledAt đến thời điểm Worker bắt đầu claim; không phải duration xử lý HTTP |
| Recovery fixture | recoveredCount 1, failedCount 0 | Kết quả một batch trong kịch bản cụ thể, không phải tỷ lệ thành công mọi lỗi |
| Controlled Worker error | 1 datapoint lỗi đạt ngưỡng alarm | Xác nhận đường invocation error -> metric/alarm trong bài test |

Scheduled time trong AWS là UTC; frontend hiển thị Asia/Ho_Chi_Minh.
05:26:13Z tương ứng 12:26:13 UTC+07:00, không phải dữ liệu bị lệch 7 giờ.

Mẫu POST có execution duration dưới một giây nhưng độ trễ từ lịch tới bắt đầu
khoảng 42 giây. Hai số đo khác nhau nên không kết luận hệ thống thực thi chính
xác đến giây. Chưa cô lập ảnh hưởng của Scheduler delivery, Lambda startup và
các bước trước claim; không quy nguyên nhân riêng cho cold start.

Các mẫu hiện có không phải benchmark có kiểm soát. Chưa tính p95/p99,
throughput, SLA, scalability hoặc tỷ lệ thành công toàn workload.

## 7. Kiểm thử còn chưa được xác nhận đầy đủ

- Cron schedule thực tế trong đợt hoàn thiện này; phần lớn evidence sử dụng rate.
- HTTP timeout/429/redirect và endpoint ngoài allowlist trên môi trường AWS mới;
  có code/unit tests không đồng nghĩa các kịch bản đó đều đã test live.
- Phân trang history nhiều trang sau thay đổi frontend; cancellation và overlapping
  pages chưa có browser evidence riêng.
- Recovery với actual schedule đã ENABLED, concurrent ownership/expired lease,
  configuration mismatch và missing schedule trên AWS thật.
- Scheduler delivery failure đưa message vào DLQ, khác application message đã kiểm tra.
- Load testing, multi-region failover và tenant isolation; không đưa vào kết luận Phase 1.
- Full cleanup và inspection sau cleanup đã hoàn tất ngày 01/01/2027; chi tiết ở mục 9.

## 8. Chi phí và mốc Git

[Cost review](week4-cost-review.md) ghi số Cost Explorer đang hiển thị,
giới hạn phân bổ theo tag và tags trên tài nguyên đại diện; chưa phải final cost.

| Commit | Nội dung |
|---|---|
| ef8eb90 | Cleanup automation và local readiness |
| 65cdcd9 | Deployment và CRUD/auth regression evidence |
| 2edea1e | Activation, recovery, retry/DLQ và alarm evidence |
| 8ed430d | Demo routes/POST permissions và scheduled POST verification |
| 2dd9ccc | History viewer và browser evidence |
| 9db0c6a | Default Jobs / Dashboard shortcuts và evidence |
| 353bdb7 | Đồng bộ hướng dẫn và trạng thái kiểm chứng |

Bản này là phần kết quả kiểm thử để dùng trong báo cáo cuối;
không thay thế báo cáo 15-30 trang, worklog, AI declaration, demo và cleanup evidence.

## 9. Cleanup và đóng phiên ngày 01/01/2027

- Pre-inspection: 21 recorded candidates, zero protected resources, zero dynamic Job schedules (15a).
- Sửa đọc concurrency bằng projection rõ ràng: giá trị null là chưa đặt reserved concurrency;
  giá trị 0 vẫn là reserved concurrency bằng 0; response mất và lỗi AWS vẫn dừng.
- Sửa parser không phụ thuộc phần `when calling` sau mã lỗi. Test bao phủ lỗi SQS
  bị ngắt dòng, AccessDenied và unknown failure; các lỗi không được phép vẫn bị chặn.
- Quiesce, parser, core inspection, final resources và execution runner tests đạt bằng mock.
  Đây là các lượt kiểm tra sửa cleanup, không phải rerun toàn bộ backend suite.
- Lần chạy thật dừng ở DATA_FAILED sau khi queue đã được gửi lệnh xóa nhưng readback
  NonExistentQueue chưa được phân loại. Resume cùng RunId
  `ccb139cf748440eda2590c364ae0dcb9` hoàn tất phần Data/Logs và final verification.
- Cleanup verified lúc `2027-01-01T01:40:32Z`: 21 recorded candidates absent (15b).
- Inspection độc lập lúc `2027-01-01T01:42:06Z`: cả 21 mục MISSING,
  dynamic Job schedules 0, protected resources 0 (15c).
- Cost Explorer sau cleanup hiển thị $0.00, 10 services trong phạm vi chọn
  01/12/2026–01/01/2027, us-east-1 (16a/16b); chưa phải final bill riêng dự án.
- End Lab được lưu ở evidence 17. Video demo đã quay; cần rà thời lượng/nội dung trước khi nộp.

Nguồn: [evidence Week 4](../evidence/week-4/), commit `ebdd8a6`.
Phạm vi cleanup là tài nguyên ghi trong state và schedules thuộc owned group,
không phải account-wide audit. Các kết quả tích hợp trước cleanup vẫn là kết quả lịch sử.
