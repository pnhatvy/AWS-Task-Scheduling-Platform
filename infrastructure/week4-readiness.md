# Week 4 — Local readiness and AWS evidence checklist

## Phạm vi checkpoint

Task 3 hoàn thiện cleanup automation và task 4 kiểm tra local trước khi dựng lại AWS.
Chưa chạy AWS deployment, inspection hoặc cleanup trong checkpoint này.
Kết quả mock không chứng minh quyền LabRole, trạng thái tài nguyên AWS hoặc hành vi tích hợp.

## Kết quả local

- Backend: 59 test files / 881 tests pass; ESLint pass; build đủ năm Lambda.
- Frontend: ESLint và TypeScript/Vite production build pass.
- Recovery bundle: `ENABLE_ACTIVATION_RECOVERY=false` trả `DISABLED`.
- Infrastructure: cú pháp 42 scripts, 20 bộ test local và 7 plan đã pass. Lượt tổng hợp chạy 19 suites; suite `test-platform-local.ps1` chạy riêng và đã được thêm vào discovery của runner.
- Git chỉ track hai `.env.example`; state, `.env.local`, bundles và ZIP được ignore.
- `.env.example` frontend dùng placeholder, không sử dụng lại định danh AWS đã xóa của tuần 3.
- Chưa commit hoặc push các thay đổi tại checkpoint này.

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

## Task 5 — Cần thao tác thủ công và mở Lab

- [ ] Start Lab và chờ trạng thái sẵn sàng.
- [ ] Cập nhật temporary credentials trên máy, không đưa vào repo/evidence/chat.
- [ ] Xác minh account `411466268282`, region `us-east-1`, quyền dùng LabRole.
- [ ] Chạy từng pha Data → Compute → Auth → Api → Monitoring, kiểm tra output mỗi pha.
- [ ] Giữ activation/recovery flags tắt và recovery schedule DISABLED khi bootstrap.
- [ ] Chạy `verify-platform.ps1 -Execute`, đối chiếu định danh mới trong state.
- [ ] Tạo demo user/password bằng bước riêng; không ghi mật khẩu vào Git.
- [ ] Cập nhật `.env.local` frontend bằng định danh mới, rồi restart dev server.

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

Không thay đổi `.env.local` hoặc thử đăng nhập bằng IDs cũ trong checkpoint local.

## Evidence tuần 4 — thu thập khi thực hiện bước tương ứng

Lưu trong `evidence/week-4/`. Các tên dưới đây là kế hoạch, chưa có ảnh minh chứng.
Ảnh CLI cần hiển thị account, region và thời gian phù hợp; không chụp token/password.

| Tên dự kiến | Nội dung | Lab |
|---|---|---|
| `01-Local-Readiness-Checks.png` | Tổng hợp local checks, ghi rõ mock | Không |
| `02-AWS-Identity-Region.png` | STS account, region, thời gian phiên | Có |
| `03-Platform-Deployment.png` | Tài nguyên/định danh được dựng lại | Có |
| `04-Bootstrap-Verification.png` | Verifier thật, flags/schedule còn tắt | Có |
| `05-Frontend-Authentication.png` | Sign-in/sign-out, không lộ token | Có |
| `06-Job-CRUD-Regression.png` | Create/list/edit/delete và reload | Có |
| `07-Authorization-Version-Conflict.png` | HTTP 401, stale version HTTP 409 | Có |
| `08-Scheduled-Execution-History.png` | Job/execution khớp frontend và AWS | Có |
| `09-Activation-Recovery.png` | Trạng thái kẹt → recovery → kết quả đối chiếu | Có |
| `10-Worker-Error-Alarm.png` | Lambda error mới và alarm transition | Có |
| `11-Retry-DLQ-Correlation.png` | Message DLQ khớp execution thất bại mới | Có |
| `12-Cost-Checkpoint.png` | Ngân sách/chi phí hiển thị, thời điểm và giới hạn số liệu | Có |
| `13-Cleanup-Inspection.png` | Phạm vi và ownership trước cleanup | Có |
| `14-Cleanup-Verified.png` | RunId, thời gian, final verification trong phạm vi | Có |
| `15-Lab-Ended.png` | Lab đã End | Có |

Giữ thêm ảnh chi tiết nếu một ảnh không thể hiện đầy đủ kết quả. Quay demo trước
cleanup; chỉ gọi endpoint do nhóm sở hữu. Test recovery, Worker alarm và DLQ cần
kịch bản có kiểm soát riêng, chưa được thực hiện trong task 3/4.
