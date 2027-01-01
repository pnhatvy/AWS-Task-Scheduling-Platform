# Week 4 — Local readiness and AWS evidence checklist

## Trạng thái đã ghi nhận

- Task 3/4: cleanup automation và local readiness đã hoàn thành, commit `ef8eb90`.
- Ngày 28/12: deploy Data → Compute → Auth → Api → Monitoring;
  bootstrap verifier đạt 20 PASS / 0 FAIL trước khi mở rộng Demo routes.
- Kiểm thử AWS: authentication/CRUD/401/409, scheduled success,
  controlled activation recovery, retry/DLQ correlation và hai alarm transitions.
- Ngày 31/12: sửa Demo routes/POST permission, GET/POST smoke và scheduled POST;
  execution SUCCESS, 1 attempt, 0 retries, 899 ms; test schedule đã gỡ.
- History viewer và Dashboard shortcuts đã qua frontend lint/build và các
  kiểm tra trình duyệt có evidence; F5 mở Jobs và hai shortcuts đã được xác nhận.
- Ngày 01/01/2027: cleanup/resume đã hoàn tất; inspection độc lập ghi đủ 21 mục
  MISSING, zero dynamic Job schedules trong phạm vi ghi nhận. Evidence 15a–15c.
- Cost sau cleanup hiển thị $0.00 và 10 services trong khoảng chọn
  01/12/2026–01/01/2027 (16a/16b); đã End Lab (17).
- Video đã quay; còn rà soát video và bộ bài nộp. Chưa chạy lại phân trang nhiều trang.

Kết quả mock/local và AWS được ghi riêng; không gọi kết quả cũ là một test run mới.
Các hướng dẫn bootstrap bên dưới dành cho môi trường mới. Deployment đã được
cleanup ngày 01/01/2027; trạng thái runtime ở các mốc kiểm thử là dữ liệu lịch sử.

## Kết quả local

- Backend: 59 test files / 881 tests pass; ESLint pass; build đủ năm Lambda.
- Frontend: ESLint và TypeScript/Vite production build pass.
- Recovery bundle: `ENABLE_ACTIVATION_RECOVERY=false` trả `DISABLED`.
- Infrastructure: cú pháp 42 scripts, 20 bộ test local và 7 plan đã pass. Lượt tổng hợp chạy 19 suites; suite `test-platform-local.ps1` chạy riêng và đã được thêm vào discovery của runner.
- Git chỉ track hai `.env.example`; state, `.env.local`, bundles và ZIP được ignore.
- `.env.example` frontend dùng placeholder, không sử dụng lại định danh AWS đã xóa của tuần 3.
- Local readiness đã lưu trong commit `ef8eb90`; các kết quả này là lịch sử checkpoint.

Chạy lại từ thư mục gốc repo bằng Windows PowerShell:

```powershell
& ./infrastructure/scripts/check-platform-local.ps1 -IncludeApplicationChecks
```

Không cần mở Lab cho lệnh này. Mỗi suite infrastructure chạy trong process riêng,
mock AWS gateway và chặn native command discovery. App checks dùng dependency đã cài;
không tự cài thêm package. Script dừng khi một check thất bại.

## Task 3 — Cleanup đã triển khai

1. Đọc manifest và inspect identity, account, region, ownership, protection.
2. Ghi concurrency cũ vào journal trước khi pause Lambda bằng reserved concurrency 0.
3. Gỡ APIs và schedules; chờ max observed Lambda timeout + 10 giây; rescan có giới hạn.
4. Xóa Lambda → alarms → Cognito domain → Cognito pool.
5. Xóa SQS → hai DynamoDB tables (kèm indexes) → Scheduler group đã trống.
6. Xóa năm log groups sau cùng.
7. Inspect lại phạm vi đã ghi nhận; chỉ ghi `COMPLETED` khi không còn candidate/schedule.

Các module:

| File | Trách nhiệm |
|---|---|
| `platform.cleanup.ps1` | Manifest từ state và config |
| `platform.cleanup-inspect.ps1` | Inspection chỉ đọc, kiểm tra ownership và coverage |
| `platform.cleanup-execute.ps1` | Quiesce, producer removal và drain |
| `platform.cleanup-resources.ps1` | Compute và Cognito cleanup |
| `platform.cleanup-finalize.ps1` | Data, logs và final verification |
| `platform.cleanup-runner.ps1` | Thứ tự stage, state fingerprint và resume |
| `cleanup-platform.ps1` | Plan mặc định, Inspect và Execute có confirmation |

Test bao gồm: mất phản hồi, AccessDenied, journal failure, identity/protection drift,
queue listing còn hiển thị queue đã mất, phản hồi rỗng, group DELETING,
hai tables/năm logs, chạy lại và resume journal qua JSON.

### Lệnh cleanup — chỉ dùng cuối phiên AWS sau khi đủ evidence/demo

```powershell
# Chỉ xem state local; không gọi AWS.
& ./infrastructure/scripts/cleanup-platform.ps1

# Cần Lab: chỉ đọc cấu hình AWS.
& ./infrastructure/scripts/cleanup-platform.ps1 -Inspect

# Cần Lab: xóa trong phạm vi đã ghi nhận, sau khi lưu evidence/chi phí/dữ liệu.
& ./infrastructure/scripts/cleanup-platform.ps1 -Execute `
    -Confirmation DELETE-411466268282
```

Journal nằm trong `.local/platform/cleanup/runs/<RunId>.json`, được Git ignore.
Script in RunId trước khi pause. Khi lỗi, giữ journal và terminal output; không sửa
concurrency, state hoặc tài nguyên đồng thời với cleanup. Chạy lại cùng PowerShell:

```powershell
& ./infrastructure/scripts/cleanup-platform.ps1 -Execute `
    -Confirmation DELETE-411466268282 `
    -RunId <RunId-da-in-trong-output>
```

Không xóa journal để vượt qua lỗi. Resume từ chối state/config đã thay đổi, account sai
hoặc concurrency drift ngoài những giá trị đã ghi nhận. Lock file ngăn hai cleanup
process trong cùng workspace; không thay thế điều phối với AWS Console/máy khác.
Không chạy deploy cùng lúc với cleanup.

Polling dữ liệu/logs có tối đa 25 lần đọc và 24 lần chờ 5 giây mỗi resource.
Đây là giới hạn số lượt, không phải deadline tổng của AWS CLI. Hết lượt chưa mất
thì dừng, không báo xóa thành công; resume bằng cùng RunId sau khi kiểm tra.

Final verification chỉ bao phủ state và schedules trong owned group, không phải audit
toàn account. IAM/LabRole không bị đụng đến. Không kiểm tra bằng chứng physical purge
bên trong AWS. Giữ deployment state để audit; trước lần dựng mới phải lưu trữ state/journal
cũ vào nơi riêng và bắt đầu state mới, tránh áp lại IDs đã xóa.

## Task 5 — Bootstrap đã thực hiện ngày 28/12/2026

- [x] Start Lab và chờ trạng thái sẵn sàng.
- [x] Cập nhật temporary credentials trên máy, không đưa vào repo/evidence/chat.
- [x] Xác minh account `411466268282`, region `us-east-1`, quyền dùng LabRole.
- [x] Chạy từng pha Data → Compute → Auth → Api → Monitoring, kiểm tra output mỗi pha.
- [x] Giữ activation/recovery flags tắt và recovery schedule DISABLED khi bootstrap.
- [x] Chạy `verify-platform.ps1 -Execute`, đối chiếu định danh mới trong state.
- [x] Tạo demo user/password bằng bước riêng; không ghi mật khẩu vào Git.
- [x] Cập nhật `.env.local` frontend bằng định danh mới, rồi restart dev server.

Các biến cần lấy từ deployment mới:

| Biến frontend | Nguồn |
|---|---|
| `VITE_AUTH_AUTHORITY` | Issuer từ user pool mới |
| `VITE_AUTH_CLIENT_ID` | Public app client mới |
| `VITE_AUTH_DOMAIN` | Hosted UI domain mới |
| `VITE_AUTH_REDIRECT_URI` | `http://localhost:5174/auth/callback` |
| `VITE_AUTH_POST_LOGOUT_REDIRECT_URI` | `http://localhost:5174/` |
| `VITE_JOB_API_URL` | Management API endpoint mới |
| `VITE_EXECUTION_API_URL` | Management API endpoint mới |

Dùng IDs của deployment tương ứng; không tái sử dụng IDs của môi trường đã cleanup.

## Evidence Week 4 đã có

Lưu trong [evidence/week-4](../evidence/week-4/). Tên thực tế khác kế hoạch ban đầu;
không đổi tên ảnh đã commit chỉ để khớp một checklist cũ.

| Nhóm ảnh | Nội dung và phạm vi |
|---|---|
| 01a-01b | Local readiness, 34 checks; không gọi AWS |
| 02 | AWS identity/region |
| 03a-03e, 04 | Deploy các pha và bootstrap verifier bản 28/12 |
| 05-05b | Authentication / sign-out |
| 06a-06k, 07a-07d | CRUD, reload, AWS readback, 401 và stale-write 409 |
| 08a-08i | Activation, successful execution, retained history và logs |
| 09a-09g, gồm 09fa-09fc | Controlled stale recovery, periodic logs và dừng test |
| 10a-10j | Retry, DLQ message correlation, DLQ alarm và controlled Lambda error alarm |
| 11a-11f | Cost Explorer service scope, tag-filter limitation và tags đại diện |
| 12a-12e | Demo route/permission correction, GET/POST smoke và scheduled POST |
| 13a-13d | History details, search error, Job navigation và empty state |
| 14a-14b | Jobs default page và Dashboard workspace shortcuts |

[Cost review](../reports/week4-cost-review.md) phân biệt số $0.00 đang hiển thị
với chi phí cuối cùng và chi phí riêng dự án; chưa phân bổ theo tag được.

## Việc còn lại và giới hạn

- [ ] Kiểm tra bổ sung cron, timeout và từ chối endpoint ngoài nhóm nếu thực hiện;
  không coi chúng đã pass AWS chỉ vì có unit tests.
- [ ] Hoàn tất báo cáo kết quả có phân tích số đo, worklog Week 4 và AI declaration cuối.
- [x] Đã quay demo trước cleanup; còn rà soát thời lượng ≤10 phút và nội dung video.
- [x] Chạy cleanup/resume và inspection độc lập: 21 recorded candidates absent.
- [x] Lưu cleanup/cost/End Lab evidence 15a–17.
- [ ] Kiểm tra báo cáo Word, video và bộ bài nộp cuối.

CLI evidence cần account, region và thời điểm phù hợp; không chụp tokens/passwords.
Giữ nguyên ảnh thực tế, không chỉnh sửa nội dung để tạo kết quả test.
