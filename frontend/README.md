# Task Scheduling Platform - Frontend

React, TypeScript và Vite frontend cho bản Phase 1. Ứng dụng chạy local,
kết nối Cognito và AWS HTTP APIs; chưa xác minh hosted frontend deployment.

## 1. Chuẩn bị

- Dùng phiên bản Node được dự án hỗ trợ và npm.
- Triển khai các pha AWS theo [Deployment Guide](../infrastructure/deployment-guide.md).
- Cognito public client dùng authorization code flow với PKCE, scope `openid`.
- Callback: `http://localhost:5174/auth/callback`.
- Logout URL: `http://localhost:5174/`.

Chạy các lệnh dưới đây từ thư mục gốc repository.

```powershell
npm --prefix frontend ci
```

Chỉ cần cài dependencies khi chưa có hoặc lockfile đã thay đổi.
Tạo `frontend/.env.local` từ `frontend/.env.example` nếu file chưa tồn tại;
không ghi đè cấu hình đang dùng. Điền định danh từ deployment mới:

| Biến | Nội dung |
|---|---|
| `VITE_AUTH_AUTHORITY` | Cognito issuer URL |
| `VITE_AUTH_CLIENT_ID` | Public client ID, không có client secret |
| `VITE_AUTH_DOMAIN` | Cognito Hosted UI domain |
| `VITE_AUTH_REDIRECT_URI` | Callback đúng origin và port 5174 |
| `VITE_AUTH_POST_LOGOUT_REDIRECT_URI` | Logout về origin và port 5174 |
| `VITE_JOB_API_URL` | Management HTTP API endpoint HTTPS |
| `VITE_EXECUTION_API_URL` | Management HTTP API endpoint HTTPS |

`VITE_*` được đưa vào client bundle, không dùng để chứa passwords,
AWS credentials hoặc tokens. `.env.local` được Git ignore.
Restart Vite sau khi sửa biến môi trường.

## 2. Chạy ứng dụng

```powershell
npm --prefix frontend run dev -- --port 5174 --strictPort
```

Mở `http://localhost:5174`, giữ terminal chạy. Không tự đổi port vì phải
khớp Cognito callback/logout và Management API CORS.
Temporary AWS CLI credentials dùng cho CLI; frontend đăng nhập bằng Cognito.

## 3. Chức năng và giới hạn

- Sau khi xác thực, trang mặc định là Jobs.
- Jobs: create/edit/delete, activation và View history.
- Chỉ edit Job ACTIVE có schedule DISABLED; kiểm tra version tránh stale writes.
- Job mới có schedule DISABLED; activation là thao tác riêng.
- Executions: nhập Job ID hoặc mở trực tiếp từ Job; có refresh và phân trang.
- History hiển thị method, endpoint, HTTP status, attempts, retries, execution ID,
  scheduled/started/finished, execution duration và schedule-to-start delay.
- Thời gian hiển thị theo `Asia/Ho_Chi_Minh` (UTC+07:00).
- Tìm kiếm mới xóa kết quả cũ; lỗi load-more vẫn có thể giữ các trang đã tải
  với Job ID được ghi rõ. Rời trang hủy request đang đọc lịch sử.
- Lịch sử Job đã xóa vẫn tra được bằng Job ID đã lưu.
- Dashboard là workspace shortcuts, không có thống kê toàn hệ thống.
- Chỉ dùng endpoint thuộc Demo API của nhóm và method/path trong allowlist.
- POST có JSON object, tối đa 16 KiB; Worker thử POST tối đa một lần.
- Endpoint `/demo/reports` là demo mô phỏng, không phải hệ thống báo cáo nghiệp vụ thật.

## 4. Kiểm tra

```powershell
npm --prefix frontend run lint
npm --prefix frontend run build
```

Các lệnh này không chứng minh tích hợp AWS. Kết quả đã ghi nhận ngày
2026-12-31: lint, TypeScript/Vite build đạt sau hai nhóm cải thiện history/Dashboard.
Kiểm thử trình duyệt đã xác nhận history của Job POST đã xóa, lỗi ID không hợp lệ
không giữ kết quả cũ, View history từ Job chưa chạy hiển thị empty state,
hai workspace shortcuts và F5 mở Jobs.

Chưa kiểm thử lại phân trang nhiều trang trong nhóm cải thiện này;
không coi deduplication/cancellation đã được chứng minh đầy đủ bằng các ảnh hiện có.

Evidence: [history viewer](../evidence/week-4/13a-History-Execution-Details.png),
[history error](../evidence/week-4/13b-History-Search-Error-Clears-Results.png),
[Job navigation](../evidence/week-4/13c-Job-View-History-Action.png),
[empty history](../evidence/week-4/13d-History-Navigation-Empty.png),
[default Jobs](../evidence/week-4/14a-Default-Jobs-Page.png),
[Dashboard](../evidence/week-4/14b-Dashboard-Workspace-Shortcuts.png).

## 5. Xử lý lỗi thường gặp

- `ERR_CONNECTION_REFUSED`: kiểm tra terminal Vite còn chạy ở port 5174.
- Cognito incorrect username/password: dùng tài khoản Cognito và mật khẩu đã đổi,
  không dùng mật khẩu AWS Academy; không đưa mật khẩu vào ảnh hoặc Git.
- HTTP 401/session hết hạn: đăng nhập lại; không copy token vào báo cáo.
- HTTP 409 khi edit: hủy form, mở lại Edit để tải version hiện tại.
- Activation không xác nhận thành công: kiểm tra Job/Scheduler/logs, không bấm lặp.
- AWS CLI ExpiredTokenException: cập nhật credentials của phiên Lab mới trên máy;
  đây không phải lỗi cần sửa bằng cách đặt credentials vào frontend.
