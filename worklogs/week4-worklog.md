# WEEK 4 - WORKLOG

## 1. Thông tin sinh viên

| Thông tin | Nội dung |
|---|---|
| Sinh viên | Phan Nhật Vy |
| MSSV | 24110392 |
| Đề tài | Task Scheduling Platform (Cron-as-a-Service) |
| Tuần thực hiện | Week 4 |
| Vai trò | Phát triển, triển khai, kiểm thử và viết tài liệu |
| Mốc kết quả trong repository | Commit `ebdd8a6`, cập nhật đóng phiên ngày 01/01/2027 |
| Trạng thái | Đã tổng hợp kết quả Week 4 và nhật ký 12,5 giờ. Video đã quay; full cleanup và inspection sau cleanup hoàn tất ngày 01/01/2027. |

## 2. Nhật ký thời gian

| Ngày | Thời gian ước tính |
|---|---:|
| 25/12/2026 | 3 giờ |
| 27/12/2026 | 3 giờ |
| 28/12/2026 | 4 giờ |
| 31/12/2026 | 2,5 giờ |
| **Tổng thời gian đã thống kê** | **12,5 giờ** |

Thời gian được ước tính khi tổng hợp lại các phiên làm việc, tổng cộng 12,5 giờ,
đáp ứng yêu cầu tối thiểu 8 giờ/tuần.
Các mốc commit và kết quả được trình bày riêng ở phần sau.

Phiên hoàn tất ngày 01/01/2027 gồm quay demo, xử lý lỗi cleanup, resume,
kiểm tra sau cleanup, khảo sát chi phí và End Lab. Thời lượng phiên này chưa
thống kê, nên không cộng thêm vào tổng 12,5 giờ ở trên.

## 3. Công việc và kết quả đã kiểm chứng

| Nhóm việc | Kết quả đã ghi nhận | Nguồn đối chiếu |
|---|---|---|
| Automation triển khai | Có các pha Data, Compute, Auth, API và Monitoring; builders/validators, readback và kiểm tra account/region | `infrastructure/scripts/`, commits `f617529`, `443b217`, `4ead977` |
| Recovery và verifier | Implement automatic activation recovery; bổ sung verifier bootstrap chỉ đọc | Commits `c959e10`, `955d2cc`; [thiết kế recovery](../docs/design/activation-recovery.md) |
| Cleanup automation và local readiness | Hoàn thiện scripts inspect/plan/execute/resume/verify; checkpoint backend 59 files / 881 tests và local readiness 34 checks PASS | Commit `ef8eb90`; [readiness](../infrastructure/week4-readiness.md), evidence `01a–01b` |
| Rebuild AWS ngày 28/12 | Deploy Data → Compute → Auth → API → Monitoring; bootstrap verifier lúc đó đạt 20 PASS / 0 FAIL | Evidence `02–04`, commit `65cdcd9` |
| Authentication và CRUD | Cognito sign-in/sign-out; create/edit còn sau reload; Delete gỡ schedule và soft delete Job; Cancel giữ dữ liệu | Evidence `05–06k` |
| Kiểm tra bảo vệ API và version | Thiếu/sai token trả HTTP 401; stale version trả 409, dữ liệu mới được giữ | Evidence `07a–07d` |
| Scheduled GET và giữ history | Kích hoạt schedule; Worker thực thi SUCCESS/200, một attempt; history và DDB/logs khớp; sau Delete không còn schedule, history còn đọc được | Evidence `08a–08i`, commit `2edea1e` |
| Recovery fixture trên AWS | Chủ động tạo stale ACTIVATING với actual schedule DISABLED; recovery hoàn tất Job ACTIVE/ENABLED, version 3 → 5, cleared lease/token; recoveredCount 1, failedCount 0 | Evidence `09a–09fc`; sau test xóa Job, disable recovery schedule tại `09g` |
| Retry và DLQ | GET /error trả 500; FAILED, ba attempts, hai retries; RETRY_EXHAUSTED, DLQ DELIVERED; message được đối chiếu đúng execution trong DynamoDB | Evidence `10b–10g` |
| CloudWatch alarms | DLQ visible-message alarm chuyển ALARM; controlled invocation event `{}` tạo FunctionError và Worker Errors alarm chuyển ALARM | Evidence `10a`, `10h–10j` |
| Kiến trúc và README | Cập nhật kiến trúc deployed bằng AWS icons, định dạng drawio/PNG/SVG; đồng bộ mô tả với triển khai | Commit `fc44182`; [system architecture](../docs/architecture/system-architecture.md) |
| Cost review và tags | Cost Explorer hiển thị $0.00 trong phạm vi account/us-east-1/tháng 12; tag options rỗng; đọc trực tiếp Project/Owner trên Worker, hai bảng và SQS | Evidence `11a–11f`, commit `f651103`; [cost review](../reports/week4-cost-review.md) |
| Demo routes và POST permission | Sửa deployed Demo API từ hai lên tám routes; giữ GET permission, thêm exact POST /demo/reports; đọc lại cấu hình và chạy GET/POST smoke HTTP 200 | Evidence `12a–12b`, commit `8ed430d` |
| Scheduled POST trên AWS | SUCCESS/200, một attempt, không retry; DDB ghi method/endpoint đúng; execution duration 899 ms; sau Delete schedule trả `[]` | Evidence `12c–12e` |
| History viewer | View history từ Jobs tự điền ID; đọc history Job đã xóa; hiển thị method/endpoint/retries/timing; truy vấn lỗi xóa kết quả cũ; empty state đúng | Evidence `13a–13d`, commit `2dd9ccc` |
| Dashboard và điều hướng | Thay placeholder bằng workspace shortcuts; Jobs mặc định; đã kiểm tra hai nút điều hướng và F5 hoạt động; frontend lint/build đạt sau thay đổi | Evidence `14a–14b`, commit `9db0c6a` |
| Tài liệu tổng hợp | Đồng bộ guides với trạng thái deployment/frontend; tổng hợp test results và giới hạn kiểm chứng | Commits `353bdb7`, `d0d6353`; [test results](../reports/week4-test-results.md) |

Evidence nằm trong [evidence/week-4](../evidence/week-4/).
Các kết quả được tổng hợp từ những lần chạy trong tuần. Test local/mock và kiểm thử
AWS thật được ghi riêng trong test results; chưa tính coverage toàn hệ thống.

## 4. Khó khăn, cách xử lý và giới hạn

- Có sai lệch giữa Demo routes trong handler và cấu hình API Gateway đã deploy.
  Đã cập nhật scripts/routes và bổ sung scoped POST invoke permission; đối chiếu
  readback, smoke GET/POST rồi kiểm tra scheduled POST thật.
- Credentials Learner Lab hết hạn khi đọc tags (`ExpiredTokenException`).
  Đã cập nhật phiên credential và xác minh đúng AWS account trước khi tiếp tục;
  không lưu credential hoặc token trong repository/worklog.
- Recovery được xác nhận bằng controlled stale fixture, không phải một crash Lambda thật.
  Chưa đủ live evidence cho mọi trường hợp concurrent ownership, expired lease hoặc schedule mismatch.
- HTTP task FAILED khác với Lambda invocation failed. Worker Errors alarm được kiểm tra
  bằng event lỗi riêng; StatusCode 200 của API Invoke không đồng nghĩa function chạy thành công.
- Khi đọc DLQ ban đầu, cùng MessageId xuất hiện lặp với visibility timeout 0 và CLI pagination.
  Không suy ra Worker đã gửi nhiều message trùng hoặc có đảm bảo exactly-once.
- Mẫu scheduled POST có lifecycle duration 899 ms và schedule-to-start delay 42.044 ms.
  Hai đại lượng khác nhau; chưa có benchmark p95/p99, throughput hoặc SLA.
- Cost Explorer chưa có lựa chọn tag Project; chưa phân bổ được chi phí riêng cho dự án.
  Số $0.00 đang hiển thị chưa phải final cost hoặc kết luận hệ thống luôn miễn phí.
- Chưa xác nhận live đầy đủ cho cron trong đợt hoàn thiện, timeout/429/redirect,
  history nhiều trang sau sửa UI và Scheduler delivery-failure DLQ.
- Frontend đang chạy local và gọi AWS thật; chưa xác nhận hosting công khai.
  Tenant isolation/DAG/scalability thuộc hướng phát triển sau, không đưa vào kết quả Phase 1.

## 5. Mốc Git

| Ngày | Commit | Nội dung |
|---|---|---|
| 25/12 | `c959e10`, `f617529`, `443b217` | Recovery, staged deployment, HTTP API deployment/local validation |
| 27/12 | `4ead977`, `955d2cc` | Monitoring và read-only bootstrap verification |
| 27/12 | `9bd620a`, `7a80fc3`, `f49c671` | Cleanup inspect/preview, producer removal/drain, Compute/Cognito stages |
| 28/12 | `ef8eb90` | Hoàn thiện cleanup automation và local readiness |
| 28/12 | `65cdcd9`, `2edea1e` | AWS deployment/regression và activation/recovery/retry/DLQ/alarm evidence |
| 31/12 | `fc44182`, `f651103` | Kiến trúc/README và cost review/resource tags |
| 31/12 | `8ed430d` | Demo routes, scoped POST permission và scheduled POST verification |
| 31/12 | `2dd9ccc`, `9db0c6a` | History viewer và Dashboard shortcuts |
| 31/12 | `353bdb7`, `d0d6353` | Đồng bộ guides và tổng hợp kết quả kiểm thử |

Các commit lưu lại tiến trình phát triển và kết quả kiểm tra trong tuần.

## 6. Trạng thái cuối và công việc còn lại

- Đã có bằng chứng cho các chức năng chính Phase 1 và các cải thiện trong phạm vi đã chốt.
- Full cleanup hoàn tất ngày 01/01/2027 với RunId
  `ccb139cf748440eda2590c364ae0dcb9`; inspection độc lập xác nhận 21 tài nguyên
  ghi nhận đều MISSING và zero dynamic Job schedules tại us-east-1.
- Sửa và kiểm tra local hai lỗi cleanup: đọc concurrency chưa cấu hình và
  parser mã lỗi AWS bị ngắt dòng. Resume giữ nguyên journal; commit `ebdd8a6`.
- Cost Explorer sau cleanup hiển thị $0.00 và 10 services trong phạm vi
  01/12/2026–01/01/2027; chưa phân bổ riêng theo Project và chưa phải final bill.
- Evidence bổ sung: 15a–15c cleanup, 16a–16b cost, 17 End Lab.
- Video demo đã quay. Còn rà soát video, đồng bộ báo cáo Word với kết quả đóng
  phiên và kiểm tra bộ bài nộp. Báo cáo Word lưu ở thư mục cha của repository.

## 7. Sử dụng công cụ AI

ChatGPT/Codex hỗ trợ phân tích kiến trúc và code, đề xuất và soạn code/scripts/tests,
hướng dẫn xử lý lỗi, kiểm tra output/evidence, cải thiện UI trong phạm vi đã duyệt và
soạn tài liệu. Bản báo cáo Word và bản worklog này có hỗ trợ soạn trực tiếp bằng Codex.

Các bước triển khai, kiểm thử local/AWS, thao tác trình duyệt, thu thập evidence và
commit/push được thực hiện trực tiếp trong quá trình làm dự án. Nội dung AI hỗ trợ
được rà soát và kiểm tra trước khi sử dụng; các kết quả chưa kiểm thử hoặc chưa
hoàn tất được ghi riêng trong tài liệu.
