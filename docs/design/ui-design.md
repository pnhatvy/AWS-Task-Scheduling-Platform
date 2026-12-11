
# UI/UX Design Specification

## 1. Mục đích

Tài liệu mô tả định hướng thiết kế giao diện người dùng cho hệ thống Task Scheduling Platform, làm cơ sở phát triển Frontend trong tuần 2.

Giao diện hướng đến đối tượng người dùng là lập trình viên và người quản trị có nhu cầu quản lý các tác vụ HTTP được thực thi theo lịch.

## 2. Nguyên tắc thiết kế

- Giao diện hiện đại theo phong cách SaaS Dashboard.
- Ưu tiên tính đơn giản, trực quan và dễ sử dụng.
- Thống nhất màu sắc, typography và component.
- Hiển thị rõ trạng thái công việc và kết quả thực thi.
- Hỗ trợ Responsive Design.
- Sử dụng tiếng Anh cho giao diện.
- Ưu tiên Light Mode, mở rộng Dark Mode sau.

## 3. Công nghệ Frontend dự kiến

| Công nghệ | Vai trò |
|---|---|
| ReactJS | Xây dựng giao diện |
| TypeScript | Kiểm soát kiểu dữ liệu |
| Vite | Công cụ phát triển và build |
| Tailwind CSS | Styling |
| shadcn/ui | UI Components |
| React Router | Điều hướng |
| TanStack Query | Quản lý dữ liệu từ API |
| Recharts | Biểu đồ thống kê |
| Lucide React | Hệ thống icon |

## 4. Sitemap

- Dashboard
- Jobs
  - Job List
  - Create Job
  - Edit Job
  - Job Details
- Executions
  - Execution History
  - Execution Details

## 5. Thiết kế các màn hình

### 5.1. Dashboard

Mục đích: Cung cấp cái nhìn tổng quan về hoạt động của hệ thống.

Thành phần dự kiến:

- Total Jobs.
- Active Jobs.
- Total Executions.
- Success Rate.
- Failed Executions.
- Biểu đồ số lượng thực thi theo thời gian.
- Biểu đồ tỷ lệ thành công và thất bại.
- Danh sách các lần thực thi gần đây.
- Nút Create Job.

### 5.2. Job Management

Mục đích: Quản lý danh sách công việc được lập lịch.

Thông tin hiển thị:

- Job Name.
- HTTP Method.
- Endpoint.
- Schedule.
- Status.
- Next Execution.
- Last Execution.
- Actions.

Chức năng:

- Tìm kiếm công việc.
- Lọc theo trạng thái.
- Tạo công việc.
- Xem chi tiết công việc.
- Chỉnh sửa công việc.
- Xóa công việc.
- Tạm dừng và kích hoạt lại công việc nếu được hỗ trợ.

### 5.3. Create / Edit Job

Mục đích: Tạo mới hoặc cập nhật cấu hình công việc.

Các nhóm thông tin:

#### General Information

- Job Name.
- Description.

#### HTTP Configuration

- Endpoint.
- HTTP Method.
- Request Headers.
- Request Body.

#### Schedule Configuration

- Schedule Type: Cron hoặc Rate.
- Schedule Expression.
- Timezone.

#### Retry Configuration

- Maximum Attempts.
- Retry Policy.
- Request Timeout.

Các trường cấu hình phải tuân theo Business Rules và REST API được triển khai thực tế.

Endpoint chỉ được phép thuộc phạm vi sở hữu của dự án.

### 5.4. Job Details

Mục đích: Hiển thị thông tin chi tiết của một công việc.

Thành phần:

- Thông tin công việc.
- HTTP Configuration.
- Schedule Configuration.
- Retry Configuration.
- Trạng thái hiện tại.
- Thời điểm thực thi gần nhất.
- Thời điểm thực thi tiếp theo.
- Lịch sử thực thi của công việc.
- Các thao tác chỉnh sửa và xóa.

### 5.5. Execution History

Mục đích: Theo dõi lịch sử thực thi của hệ thống.

Thông tin hiển thị:

- Execution ID.
- Job Name.
- Execution Status.
- HTTP Status Code.
- Started At.
- Duration.
- Attempts.
- Retry Count.

Chức năng:

- Tìm kiếm.
- Lọc theo Job.
- Lọc theo trạng thái.
- Lọc theo khoảng thời gian.
- Xem chi tiết lần thực thi.
- Phân trang khi được API hỗ trợ.

### 5.6. Execution Details

Mục đích: Hỗ trợ kiểm tra và phân tích kết quả thực thi.

Thành phần:

- Execution ID.
- Job ID.
- Endpoint.
- HTTP Method.
- Execution Status.
- HTTP Status Code.
- Response Body.
- Error Message.
- Attempts.
- Retry Count.
- Started At.
- Finished At.
- Duration.

Đối với công việc thất bại, giao diện hiển thị thông tin lỗi và số lần retry đã thực hiện.

## 6. Bố cục giao diện

### Sidebar

- Project Logo.
- Dashboard.
- Jobs.
- Executions.

### Header

- Breadcrumb.
- Page Title.
- Quick Actions.

### Main Content

- Statistics Cards.
- Data Tables.
- Charts.
- Forms.
- Detail Panels.

## 7. Design System dự kiến

### Color Palette

| Thành phần | Màu sắc |
|---|---|
| Primary | #4F46E5 |
| Background | #F8FAFC |
| Surface | #FFFFFF |
| Border | #E2E8F0 |
| Primary Text | #0F172A |
| Secondary Text | #64748B |
| Success | #16A34A |
| Warning | #D97706 |
| Error | #DC2626 |

### Typography

- Font Family: Inter.
- Page Title: 24-28px.
- Section Title: 18-20px.
- Body Text: 14px.
- Caption: 12px.
- Monospace Font cho Cron Expression, JSON và HTTP Response.

### Components

- Button.
- Input.
- Select.
- Data Table.
- Card.
- Badge.
- Dialog.
- Tabs.
- Tooltip.
- Toast.
- Skeleton.
- Pagination.

## 8. Trạng thái giao diện

Các màn hình cần hỗ trợ:

- Loading State: Đang tải dữ liệu.
- Empty State: Chưa có dữ liệu.
- Error State: Không thể tải dữ liệu hoặc thao tác thất bại.
- Success State: Thao tác thành công.
- Validation State: Dữ liệu nhập không hợp lệ.
- Disabled State: Thao tác không khả dụng.

## 9. User Flow

### Tạo công việc

Dashboard
-> Job Management
-> Create Job
-> Configure Job
-> Validate Input
-> Submit
-> Job Details

### Theo dõi kết quả thực thi

Dashboard
-> Execution History
-> Filter Executions
-> Execution Details

### Chỉnh sửa công việc

Job Management
-> Job Details
-> Edit Job
-> Update Configuration
-> Save Changes

### Xóa công việc

Job Management
-> Select Job
-> Delete Job
-> Confirm Deletion
-> Refresh Job List

## 10. Yêu cầu bảo mật giao diện

- Không lưu AWS Credentials trong Frontend.
- Không hiển thị thông tin xác thực nhạy cảm.
- Kiểm tra dữ liệu đầu vào trước khi gửi API.
- Backend chịu trách nhiệm xác thực Business Rules.
- Yêu cầu xác nhận trước khi xóa công việc.
- Không cho phép đăng ký endpoint ngoài phạm vi được phép.
- Hiển thị thông báo lỗi phù hợp, tránh tiết lộ thông tin nhạy cảm.

## 11. Phạm vi triển khai

### Week 1

- Xác định danh sách màn hình.
- Xác định chức năng từng màn hình.
- Đề xuất bố cục và Design System.
- Xác định User Flow.
- Hoàn thành tài liệu định hướng UI/UX.

### Week 2

- Thiết kế giao diện trực quan.
- Khởi tạo ReactJS Frontend.
- Xây dựng các UI Components.
- Phát triển các màn hình chính.
- Tích hợp với REST API theo tiến độ Backend.
- Kiểm thử giao diện.

## 12. Kết luận

Tài liệu UI/UX Design Specification xác định định hướng
giao diện và trải nghiệm người dùng cho Task Scheduling
Platform.

Các nội dung trong tài liệu là thiết kế dự kiến, chưa phải
giao diện đã triển khai. Thiết kế trực quan và phát triển
Frontend sẽ được thực hiện trong tuần 2.
