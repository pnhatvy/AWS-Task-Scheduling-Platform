# BÁO CÁO TIẾN ĐỘ TUẦN 2

## 1. Thông tin đề tài

- **Đề tài:** Task Scheduling Platform (Cron-as-a-Service) with EventBridge Scheduler
- **Nhóm đề tài:** Serverless
- **GVHD:** TS. Huỳnh Xuân Phụng
- **Sinh viên:** Phan Nhật Vy — **MSSV:** 24110392
- **Tổng thời gian thực hiện:** 12 giờ
- **Môi trường:** AWS Academy Learner Lab — **Region:** us-east-1

## 2. Công việc đã thực hiện

- Rà soát, chuẩn hóa backend và tái triển khai tài nguyên AWS phục vụ kiểm thử.
- Phát triển Job Management API, quản lý lịch chạy động và Execution History API.
- Phát triển và kiểm thử Worker thực hiện HTTP Request theo cấu hình Job.
- Kiểm thử thành công, thất bại, retry, DLQ và sự kiện trùng lặp.
- Kiểm thử Scheduler tự động gọi Worker bằng lịch chạy thử một lần.
- Kiểm thử kích hoạt Job qua HTTP API thử nghiệm sử dụng IAM.
- Xây dựng các màn hình Dashboard, Jobs và Executions bằng React và TypeScript; kiểm thử một số chức năng bằng mock API trên máy.
- Cập nhật mã nguồn, tài liệu và minh chứng lên GitHub.

## 3. Kết quả đạt được

### 3.1. Job Management API và Dynamic Schedule

- Đã kiểm thử tạo, đọc, cập nhật và xóa Job trên AWS; kiểm tra xung đột phiên bản khi cập nhật.
- Đã kiểm thử tạo, cập nhật và xóa schedule thông qua backend.
- Đã kiểm thử kích hoạt schedule qua Job Service và HTTP API thử nghiệm.

### 3.2. Worker và Execution History

| Nội dung kiểm thử | Kết quả |
|---|---|
| Worker gọi endpoint thử nghiệm thành công | HTTP 200, execution SUCCESS |
| Worker xử lý endpoint trả lỗi | HTTP 500, execution FAILED |
| Retry khi cấu hình tối đa 2 lần | 3 lượt thực hiện, 2 lần retry |
| Gửi thông tin thất bại đến SQS DLQ | Thành công |
| Kiểm tra sự kiện thực thi trùng lặp | ALREADY_COMPLETED |
| Scheduler tự động gọi Worker bằng lịch thử một lần | Execution SUCCESS |
| Execution History API đọc lịch sử thực thi | Thành công |

### 3.3. Kiểm thử HTTP API kích hoạt

| Trường hợp | Kết quả |
|---|---|
| Request không ký | HTTP 403 |
| Request có ký tạo Job | HTTP 201 |
| Request có ký kích hoạt Job | HTTP 200, Job ACTIVE và schedule ENABLED |
| Request có ký xóa Job | HTTP 204 |

API Gateway, Lambda và schedule dùng riêng cho bài kiểm thử đã được xóa sau khi thử. Route kích hoạt trong Lambda chính thức vẫn tắt mặc định.

### 3.4. Frontend và kiểm thử mã nguồn

- Có khung giao diện Dashboard, Jobs và Executions.
- Đã thử tạo Job, hiển thị danh sách, tải thêm Job và xem trạng thái lịch sử rỗng bằng mock API.
- Backend: 51 file kiểm thử, 724 bài kiểm thử đạt; lint và kiểm tra định dạng đạt.
- Frontend: lint và build thành công.

Frontend chưa được tích hợp hoàn chỉnh với API AWS thật.

## 4. Khó khăn và hướng giải quyết

- Việc kích hoạt liên quan đến DynamoDB và EventBridge Scheduler; nếu phản hồi gián đoạn, Job có thể ở trạng thái ACTIVATING và cần kiểm tra trước khi xử lý.
- Lịch thử một lần đầu tiên gặp lỗi kiểm tra dữ liệu event do cách mã hóa target; nội dung được điều chỉnh và lần thử sau thành công.
- CORS và xác thực frontend chưa hoàn thiện; tạm sử dụng mock API và tiếp tục tích hợp trong tuần 3.
- Cần tiếp tục rà soát tài nguyên AWS còn lại và chi phí Learner Lab.

## 5. Tiến độ và thời gian thực hiện

Các thành phần backend cốt lõi đã được triển khai và kiểm thử từng phần. Frontend có các màn hình chính và đã được thử một phần với mock API. Tổng thời gian thực hiện: **12 giờ**; thời gian yêu cầu tối thiểu: **8 giờ/tuần**.

### 5.1. Tiến độ các task tuần 2

| STT | Task | Kết quả tuần 2 | Trạng thái |
|---:|---|---|---|
| 1 | Project Audit | Rà soát project | Hoàn thành theo README |
| 2 | Backend Standardization | Chuẩn hóa backend | Hoàn thành theo README |
| 3 | AWS Foundation Redeployment | Tái triển khai tài nguyên AWS | Hoàn thành theo README |
| 4 | Job Management API | Thử các thao tác cơ bản trên AWS | Đang thực hiện |
| 5 | Dynamic Schedule Management | Thử quản lý và kích hoạt schedule trên AWS | Đang thực hiện |
| 6 | Worker Upgrade | Thử thực thi, retry, DLQ, sự kiện trùng lặp | Đang thực hiện |
| 7 | Execution History API | Thử đọc lịch sử trên AWS | Đang thực hiện |
| 8 | UI/UX Design | Có tài liệu định hướng và giao diện preview | Đang thực hiện |
| 9 | React Frontend | Có màn hình chính; thử một phần với mock API | Đang thực hiện |
| 10 | System Integration | Đã thử một số thành phần AWS; frontend chưa kết nối API thật | Tiếp tục tuần 3 |
| 11 | Integration Testing | Đã thử một số luồng riêng; chưa thử toàn bộ từ frontend | Tiếp tục tuần 3 |

### 5.2. Worklog tuần 2

Sinh viên: Phan Nhật Vy — MSSV: 24110392. Vai trò: Trưởng nhóm, phát triển và kiểm thử hệ thống.

| STT | Nội dung thực hiện | Thời gian (giờ) |
|---:|---|---:|
| 1 | Rà soát project, chuẩn hóa backend và tái triển khai AWS Foundation | 1 |
| 2 | Phát triển và kiểm thử Job Management API | 2 |
| 3 | Phát triển, kiểm thử quản lý và kích hoạt schedule | 2 |
| 4 | Phát triển, kiểm thử Worker, retry, DLQ và Execution History API | 2,5 |
| 5 | Xây dựng và kiểm thử frontend với mock API | 2 |
| 6 | Tích hợp, kiểm thử các luồng AWS và xử lý lỗi phát sinh | 1,5 |
| 7 | Cập nhật tài liệu, GitHub, minh chứng và báo cáo | 1 |
| | **Tổng cộng** | **12** |

Thời gian từng nội dung được phân bổ ước tính theo quá trình thực hiện. Chi tiết trong `worklogs/week2-worklog.md`.

## 6. Kế hoạch tuần 3

- Kết nối frontend với Job Management API và Execution History API.
- Hoàn thiện CORS, xác thực và phân quyền phù hợp.
- Tiếp tục hoàn thiện giao diện quản lý Job và lịch sử với dữ liệu thật.
- Hoàn thiện cấu hình route kích hoạt trong bản triển khai chính thức.
- Nghiên cứu và kiểm thử phương án xử lý Job bị kẹt ở ACTIVATING.
- Bổ sung giám sát CloudWatch và rà soát tự động hóa triển khai hoặc IaC.
- Kiểm thử luồng tích hợp từ frontend đến API, Scheduler, Worker và lịch sử.

## 7. Sản phẩm và minh chứng

- GitHub: https://github.com/pnhatvy/AWS-Task-Scheduling-Platform
- Mã nguồn backend, frontend; tài liệu và worklog tuần 2.
- Minh chứng trong `evidence/week-2`: `102-Worker-AWS-DLQ.png`, `103-Worker-AWS-Retry.png`, `106-Scheduler-Automatic-Execution.png`, `113-Backend-Full-Tests-724.png`, `115-HTTP-Activation-IAM-AWS.png`.

## 8. Kết luận

Trong tuần 2, các chức năng backend cốt lõi được phát triển và kiểm thử từng thành phần trên AWS Learner Lab. Hệ thống ghi nhận kết quả thực thi, xử lý retry và DLQ, đồng thời kiểm thử kích hoạt lịch chạy qua HTTP API thử nghiệm.

Frontend có các màn hình chính và được kiểm thử một phần với mock API. Việc kết nối AWS thật, hoàn thiện bảo mật, giám sát và kiểm thử toàn hệ thống tiếp tục trong tuần 3.
