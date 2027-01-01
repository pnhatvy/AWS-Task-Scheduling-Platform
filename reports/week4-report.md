# BÁO CÁO TIẾN ĐỘ TUẦN 4

## 1. Thông tin đề tài

- **Mã đề tài:** 716.
- **Đề tài:** Task Scheduling Platform (Cron-as-a-Service) with EventBridge Scheduler.
- **Nhóm đề tài:** Serverless.
- **GVHD:** TS. Huỳnh Xuân Phụng.
- **Sinh viên:** Phan Nhật Vy.
- **MSSV:** 24110392.
- **Môi trường thực hiện:** AWS Academy Learner Lab, account 411466268282, region us-east-1.
- **Frontend kiểm thử:** React và TypeScript, chạy tại http://localhost:5174, kết nối các API AWS thật.
- **Thời gian đã thống kê:** 12,5 giờ, ước tính hồi cứu trong các ngày 25, 27, 28 và 31/12/2026. Phiên hoàn tất ngày 01/01/2027 chưa thống kê thời lượng, chưa cộng vào tổng này.
- **Trạng thái:** Hoàn thành mốc kiểm thử, hoàn thiện chức năng Phase 1, quay demo, cleanup và kết thúc phiên Lab. Các giới hạn còn lại được trình bày trong báo cáo.

## 2. Công việc đã thực hiện

Tiếp nối kết quả tích hợp tuần 3, tuần 4 tập trung hoàn thiện automation, xử lý activation recovery, kiểm thử regression trên môi trường AWS được dựng lại và hoàn tất hồ sơ cuối kỳ.

Các công việc chính:

- Bổ sung automatic activation recovery cho Job bị kẹt ở trạng thái ACTIVATING.
- Hoàn thiện scripts triển khai theo pha Data, Compute, Auth, API và Monitoring.
- Bổ sung verification chỉ đọc và cleanup có inspection, journal, resume, drain và xác minh sau xóa.
- Rebuild môi trường AWS, cập nhật cấu hình frontend và chạy kiểm tra bootstrap.
- Kiểm thử lại authentication, CRUD, version conflict và scheduled execution.
- Kiểm thử recovery bằng stale fixture, HTTP retry, đọc DLQ và đối chiếu execution.
- Kiểm tra hai CloudWatch alarms qua các tình huống lỗi có kiểm soát.
- Sửa sai lệch Demo routes và scoped POST invoke permission; kiểm thử GET/POST smoke và scheduled POST.
- Cải thiện history viewer, điều hướng từ Job, trạng thái lỗi/rỗng và Dashboard shortcuts.
- Cập nhật README, kiến trúc, deployment guide, test results, cost review và worklog.
- Hoàn thiện báo cáo cuối kỳ, quay video demo, kiểm tra chi phí, cleanup tài nguyên và End Lab.
- Thu thập minh chứng, sửa lỗi cleanup phát sinh trên AWS thật và commit/push mã nguồn, tài liệu lên GitHub.

## 3. Kết quả đạt được

### 3.1. Automation triển khai và kiểm tra bootstrap

Đã bổ sung scripts PowerShell triển khai theo các pha và kiểm tra danh tính tài nguyên, account, region, ownership và cấu hình. Ngày 28/12/2026 đã dựng lại Data, Compute, Auth, API và Monitoring trên AWS Learner Lab.

| Nội dung | Kết quả |
|---|---|
| Account và region | 411466268282, us-east-1 |
| Triển khai các pha | Hoàn tất Data → Compute → Auth → API → Monitoring |
| Bootstrap verifier ngày 28/12 | 20 PASS, 0 FAIL |
| Quản lý IAM | Dùng LabRole có sẵn; không tạo IAM user/role mới |

Kết quả bootstrap trên thuộc phiên bản và cấu hình ngày 28/12, trước lần mở rộng Demo routes. Không dùng kết quả này thay cho một lượt full live verifier mới sau các thay đổi sau đó.

**Minh chứng:** 01–04 trong `evidence/week-4/`.

### 3.2. Authentication, quản lý Job và scheduled GET

Đã kiểm thử frontend local với Management API trên AWS và đối chiếu trạng thái trong DynamoDB, Scheduler và Worker logs.

| Nội dung kiểm thử | Kết quả |
|---|---|
| Cognito sign-in/sign-out | Thành công |
| Tạo và sửa Job | Dữ liệu còn sau reload |
| Cancel khi xóa | Giữ nguyên Job |
| Xác nhận Delete | Gỡ schedule, soft delete Job |
| Request thiếu/sai token | HTTP 401 |
| Cập nhật bằng version cũ | HTTP 409; dữ liệu mới được giữ |
| Activate và scheduled GET | Schedule ENABLED; execution SUCCESS, HTTP 200, một attempt |
| Xem history sau Delete | Execution đã lưu vẫn đọc được |

**Minh chứng:** 05–08i.

### 3.3. Automatic activation recovery

Đã chủ động tạo stale ACTIVATING fixture trong DynamoDB, trong khi schedule thực tế DISABLED, rồi bật lịch recovery để kiểm tra.

| Nội dung | Kết quả quan sát |
|---|---|
| Trạng thái sau recovery | Job ACTIVE/ENABLED; schedule thực tế ENABLED |
| Version | 3 → 5 |
| Token và lease | Được xóa sau khi hoàn tất |
| Recovery batch | recoveredCount 1, failedCount 0 |
| Các lượt sau | Không còn candidate cần xử lý |

Sau kiểm thử đã xóa Job thử và tắt lịch recovery. Đây là kiểm thử bằng stale fixture có kiểm soát; chưa chứng minh recovery từ crash thật hoặc mọi tình huống concurrent ownership, expired lease và schedule mismatch.

**Minh chứng:** 09a–09g, gồm các ảnh logs 09fa–09fc.

### 3.4. Retry, DLQ và monitoring

| Nội dung kiểm thử | Kết quả |
|---|---|
| GET endpoint /error | HTTP 500; execution FAILED |
| Maximum retries bằng 2 | Ba attempts, hai retries |
| Kết quả cuối | RETRY_EXHAUSTED; Worker ghi dlqDelivery DELIVERED |
| Đọc trực tiếp SQS DLQ | Message khớp executionId và scheduledAt trong DynamoDB |
| DLQ visible-message alarm | Chuyển từ OK sang ALARM |
| Controlled invalid-event invocation | FunctionError Unhandled; Worker Errors alarm chuyển ALARM |

HTTP task FAILED và Lambda invocation failed là hai kết quả khác nhau. Worker có thể xử lý HTTP 500 và hoàn tất invocation bình thường; vì vậy Worker Errors alarm được kiểm tra bằng một invalid event riêng có kiểm soát.

Cùng MessageId xuất hiện lặp trong ảnh DLQ liên quan đến cách đọc dùng visibility timeout 0 và CLI pagination; không dùng các dòng lặp để kết luận Worker gửi nhiều message trùng hoặc hệ thống bảo đảm exactly-once.

**Minh chứng:** 10a–10j.

### 3.5. Demo routes và scheduled POST

Đã phát hiện deployed Demo API còn thiếu routes so với handler/allowlist. Scripts được sửa để có đủ tám routes, giữ API-scoped GET permission và bổ sung permission đúng POST /demo/reports trên cùng API/account.

| Nội dung kiểm thử | Kết quả |
|---|---|
| Routes và permission readback | Đủ tám routes, cùng integration; POST permission đúng path |
| GET /demo/health và POST /demo/reports | HTTP 200 |
| Scheduled POST | SUCCESS/200, một attempt, zero retries |
| Đối chiếu DynamoDB | Method POST và endpoint khớp Job thử |
| Sau Delete | Schedule không còn |

Endpoint /demo/reports mô phỏng việc nhận JSON request, không tạo báo cáo nghiệp vụ thật. Mẫu POST đã ghi lifecycle duration 899 ms và schedule-to-start delay 42.044 ms; hai số đo khác nhau và chưa phải benchmark hoặc SLA.

**Minh chứng:** 12a–12e.

### 3.6. Hoàn thiện frontend

- Bổ sung View history từ Jobs, tự điền Job ID khi chuyển sang Executions.
- Hiển thị method, endpoint, execution ID, HTTP status, attempts/retries, thời điểm và timing theo Asia/Ho_Chi_Minh.
- Kiểm tra history của Job đã xóa vẫn đọc được.
- Khi tìm ID không hợp lệ, hiển thị lỗi và xóa kết quả cũ; Job chưa chạy hiển thị empty state đúng.
- Jobs là trang mặc định; Dashboard dùng hai workspace shortcuts thay cho placeholder statistics.
- Kiểm tra F5 và hai nút điều hướng; frontend lint và TypeScript/Vite build đạt sau thay đổi.

Chưa kiểm thử lại history nhiều trang trong nhóm thay đổi này; không coi cancellation/deduplication đã được chứng minh đầy đủ bằng các ảnh hiện có.

**Minh chứng:** 13a–14b.

### 3.7. Chi phí và cleanup cuối kỳ

Ngày 01/01/2027, sau khi quay demo, đã thực hiện cleanup bằng RunId `ccb139cf748440eda2590c364ae0dcb9`. Hai lỗi gặp khi chạy thật đã được sửa, kiểm tra local và resume cùng journal.

| Nội dung | Kết quả |
|---|---|
| Inspection trước cleanup | 21 recorded candidates; zero protected resources; zero dynamic Job schedules |
| Cleanup verified | 21 recorded candidates absent, lúc 01/01/2027 01:40:32 UTC |
| Inspection độc lập sau cleanup | Cả 21 mục MISSING, zero dynamic Job schedules, lúc 01:42:06 UTC |
| Cost Explorer sau cleanup | Hiển thị $0.00 và 10 services; khoảng chọn 01/12/2026–01/01/2027, Daily, group by Service, region us-east-1 |
| Kết thúc phiên | Đã End Lab; đèn AWS đỏ và thời gian 00:00 |

Phạm vi cleanup là tài nguyên ghi trong state và schedules của owned group tại us-east-1, không phải kiểm kê toàn account/mọi region. Deployment state và journal được giữ để đối chiếu.

Cost Explorer chưa phân bổ được theo Project-tag. Số $0.00 đang hiển thị chưa phải quyết toán cuối riêng của dự án; không kết luận toàn bộ hệ thống luôn miễn phí.

**Minh chứng:** 11a–11f về khảo sát/tags; 15a–15c cleanup; 16a–16b chi phí sau cleanup; 17 End Lab.

## 4. Kiểm tra mã nguồn

| Nội dung kiểm tra | Kết quả đã ghi nhận |
|---|---|
| Backend readiness trước rebuild | 59 test files, 881 tests passed; lint/build năm Lambda đạt |
| Local readiness runner | 34 checks PASS |
| Demo handler và endpoint validator sau sửa routes | Hai files, 42 tests PASS |
| API permission tests | Kiểm tra scope, migration/readback, denial và lost response bằng mock |
| Cleanup/parser regression | Các bộ quiesce, AWS error parser, core inspection, final resources và execution runner đạt sau sửa lỗi |
| Frontend | ESLint và TypeScript/Vite production build đạt sau các thay đổi history/Dashboard |
| Git diff whitespace checks | Đạt trước các nhóm commit |

Đây là tổng hợp các lượt kiểm tra tại những mốc khác nhau, không phải một lần chạy lại toàn bộ suite khi soạn báo cáo. Test local/mock và kiểm thử AWS thật được phân biệt, không cộng thành coverage hoặc tỷ lệ PASS chung.

## 5. Khó khăn và hướng xử lý

### 5.1. Đồng bộ Demo routes và invoke permission

Handler có hỗ trợ routes nhưng deployment API Gateway chưa có đủ. Đã bổ sung route definitions và exact POST permission, kiểm tra cấu hình bằng readback, sau đó chạy GET/POST smoke và scheduled POST trên AWS.

### 5.2. Credentials và lỗi endpoint

Credentials Learner Lab hết hạn khi đọc tags; đã cập nhật phiên và xác minh đúng account trước khi tiếp tục. Trong phiên chuẩn bị demo ngày 01/01, GET /demo/health từng trả 500; direct Lambda invoke và request qua API Gateway sau đó trả 200. Chưa đủ bằng chứng để kết luận nguyên nhân lỗi 500 ban đầu.

### 5.3. Lỗi cleanup và resume

- Lệnh đọc concurrency chưa cấu hình không in JSON ở dạng ban đầu. Đã dùng projection trả ReservedConcurrentExecutions rõ ràng; phân biệt null với giá trị 0.
- Khi queue đã xóa, AWS trả NonExistentQueue nhưng parser phụ thuộc cụm when calling phía sau nên không nhận diện được stderr bị ngắt dòng. Đã sửa regex và bổ sung test cho lỗi ngắt dòng, AccessDenied và unknown failure.
- Resume giữ nguyên journal để đọc lại queue đã mất rồi tiếp tục Data/Logs. Các lỗi quyền và response không hợp lệ vẫn làm script dừng; không sửa phase trong journal bằng tay.
- Cleanup mất nhiều thời gian do kiểm kê phạm vi nhiều lần và gọi các lệnh AWS nối tiếp. Đã đọc journal/process để theo dõi stage trước khi xử lý lỗi.

### 5.4. Các giới hạn còn lại

- Frontend chạy local gọi AWS thật; chưa xác minh hosting công khai.
- Recovery mới có live evidence cho stale fixture, chưa bao phủ mọi tình huống crash/concurrency.
- Chưa đủ live evidence cho cron, timeout/429/redirect, history nhiều trang sau sửa UI và Scheduler delivery-failure DLQ.
- Không cam kết exactly-once HTTP execution; active Job quota chưa atomic, chưa có tenant isolation đầy đủ hoặc benchmark scalability.
- Chưa có số chi phí quyết toán riêng theo Project-tag.
- DAG/Step Functions và quota/phân quyền đa tenant thuộc hướng Phase 2–3, không đưa vào kết quả Phase 1 của học phần.

## 6. Tiến độ và thời gian thực hiện

### 6.1. Tiến độ theo nhóm công việc

| Nhóm công việc | Trạng thái cuối tuần 4 |
|---|---|
| Automation deploy/verify/cleanup | Đã hiện thực, kiểm tra local và sử dụng trên AWS |
| Rebuild và bootstrap | Hoàn tất tại mốc 28/12 |
| Auth, CRUD và scheduled execution | Đã kiểm thử các luồng đã nêu |
| Activation recovery | Đã kiểm thử stale fixture; giới hạn khác giữ rõ |
| Retry, DLQ và alarms | Đã đọc DLQ khớp execution và kiểm tra alarm transitions |
| Demo routes/POST permission | Đã sửa và kiểm thử scheduled POST |
| History/Dashboard | Đã hoàn thiện các cải thiện đã chốt và kiểm tra trình duyệt |
| Báo cáo, worklog và demo | Đã soạn báo cáo và quay video khoảng 9 phút 21 giây |
| Cleanup và End Lab | Đã xác minh 21 recorded candidates absent; End Lab |
| Cost review | Đã ghi nhận số hiển thị sau cleanup; chưa phải final bill riêng dự án |

### 6.2. Worklog tuần 4

| Ngày | Thời gian ước tính |
|---|---:|
| 25/12/2026 | 3 giờ |
| 27/12/2026 | 3 giờ |
| 28/12/2026 | 4 giờ |
| 31/12/2026 | 2,5 giờ |
| **Tổng đã thống kê** | **12,5 giờ** |

Thời gian được ước tính khi tổng hợp các phiên làm việc, vượt mức yêu cầu tối thiểu 8 giờ/tuần. Phiên hoàn tất ngày 01/01/2027 chưa thống kê thời lượng, chưa cộng vào tổng trên. Ngày commit là mốc truy vết thay đổi, không dùng để suy ra số giờ.

## 7. Sản phẩm và minh chứng

- [GitHub Repository](https://github.com/pnhatvy/AWS-Task-Scheduling-Platform).
- [Báo cáo cuối kỳ trên Google Drive](https://docs.google.com/document/d/11mLkzv1KkHc3ZWhvscvQ7rH4kqNVBhXU/edit?usp=sharing&ouid=103615212237966541471&rtpof=true&sd=true).
- [Video demo trên Google Drive](https://drive.google.com/file/d/1zQBrVAWPeof9cQZYcnHTrkqihiVCwMx7/view?usp=drive_link) — khoảng 9 phút 21 giây.
- [Nhật ký công việc tuần 4](https://github.com/pnhatvy/AWS-Task-Scheduling-Platform/blob/main/worklogs/week4-worklog.md).
- [Minh chứng tuần 4](https://github.com/pnhatvy/AWS-Task-Scheduling-Platform/tree/main/evidence/week-4).
- [Sơ đồ kiến trúc triển khai](https://github.com/pnhatvy/AWS-Task-Scheduling-Platform/blob/main/docs/architecture/diagrams/week4-deployed-architecture.png), kèm drawio/SVG trong cùng thư mục.
- [Kết quả kiểm thử và giới hạn](https://github.com/pnhatvy/AWS-Task-Scheduling-Platform/blob/main/reports/week4-test-results.md).
- [Cost review](https://github.com/pnhatvy/AWS-Task-Scheduling-Platform/blob/main/reports/week4-cost-review.md).
- [Hướng dẫn triển khai và cleanup](https://github.com/pnhatvy/AWS-Task-Scheduling-Platform/blob/main/infrastructure/deployment-guide.md).

Các mốc Git chính: ef8eb90 (local readiness/cleanup automation), 65cdcd9 và 2edea1e (AWS regression/recovery/retry/DLQ), 8ed430d (POST routes/permission), 2dd9ccc và 9db0c6a (frontend), ebdd8a6 (sửa cleanup và evidence đóng phiên), 4d457f5 (đồng bộ tài liệu cleanup/chi phí).

## 8. Công việc hoàn tất hồ sơ và chuẩn bị vấn đáp

- Nộp báo cáo tuần 4 kèm link báo cáo cuối kỳ, video, mã nguồn và evidence.
- Kiểm tra quyền truy cập hai link Drive cho giảng viên.
- Rà lại tính nhất quán giữa báo cáo, worklog và kết quả AWS đã ghi nhận.
- Chuẩn bị giải thích luồng Job → Scheduler → Worker → DynamoDB/DLQ, version conflict, activation recovery, invoke permission và quy trình cleanup/resume.
- Giữ nguyên các giới hạn chưa kiểm chứng; chỉ rebuild AWS nếu cần thực hiện một phiên kiểm thử hoặc trình bày mới.

## 9. Đánh giá kết quả tuần 4

Tuần 4 đã hoàn thiện các luồng chức năng cốt lõi của Phase 1 và bổ sung bằng chứng cho activation recovery, đọc DLQ khớp execution, Worker Errors alarm và scheduled POST. Automation đã được dùng để rebuild, kiểm tra cấu hình và cleanup deployment trong phạm vi Learner Lab.

Sau khi quay demo và lưu minh chứng, cleanup đã hoàn tất và được inspection độc lập xác nhận. Phiên Lab đã kết thúc; mã nguồn và tài liệu được giữ trên GitHub, báo cáo và video được cung cấp qua Google Drive.

Kết quả đáp ứng mốc triển khai, kiểm thử và hoàn thiện hồ sơ của tuần 4 trong phạm vi đã thực hiện. Các giới hạn về hosting, live coverage, concurrency, scalability và phân bổ chi phí được giữ rõ, không coi hoàn tất Phase 1 là đã xử lý mọi yêu cầu production.
