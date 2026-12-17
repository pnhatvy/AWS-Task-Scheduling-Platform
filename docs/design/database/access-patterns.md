
# DynamoDB Access Patterns

## 1. Mục tiêu

Access Patterns xác định cách ứng dụng truy cập dữ liệu trước khi triển khai cơ sở dữ liệu.

Thiết kế ưu tiên GetItem, Query và Conditional Write thay vì sử dụng Scan không cần thiết.

## 2. Access Patterns của TaskSchedulingJobs

| Nghiệp vụ | DynamoDB Operation | Điều kiện |
|---|---|---|
| Tạo Job | PutItem | jobId chưa tồn tại |
| Xem chi tiết Job | GetItem | jobId, ConsistentRead |
| Lấy danh sách Job | Scan | Phân trang, loại trừ DELETED |
| Cập nhật Job | PutItem | jobId, version và status hiện tại |
| Cập nhật trạng thái | PutItem | Conditional Write |
| Xóa logic Job | PutItem | Trạng thái DELETING và version hợp lệ |
| Đếm Job đang hoạt động | Scan | Select COUNT, status ACTIVE |
| Đọc cấu hình khi thực thi | GetItem | jobId, dự kiến Task 6 |

## 3. Access Patterns của TaskSchedulingExecutions

| Nghiệp vụ | DynamoDB Operation | Điều kiện |
|---|---|---|
| Tạo lượt thực thi | PutItem | jobId và executionKey chưa tồn tại |
| Cập nhật kết quả | UpdateItem | jobId và executionKey |
| Xem lịch sử của Job | Query | jobId |
| Xem chi tiết lượt chạy | GetItem | jobId và executionKey |
| Xem lịch sử mới nhất | Query | jobId, thứ tự giảm dần |
| Xem lịch sử theo thời gian | Query | jobId và khoảng executionKey |

## 4. Access Patterns của TaskFlowDemoReports

| Nghiệp vụ | DynamoDB Operation | Điều kiện |
|---|---|---|
| Tạo báo cáo | PutItem | reportId chưa tồn tại |
| Xem báo cáo | GetItem | reportId |
| Lấy danh sách báo cáo | Scan | Phân trang |

## 5. Truy vấn danh sách Job

Trong Phase 1, số lượng Job dự kiến nhỏ nên sử dụng Scan có phân trang.

Các Job có trạng thái DELETED được loại khỏi danh sách mặc định.

Scan vẫn tiêu thụ tài nguyên đọc đối với các bản ghi được duyệt, kể cả khi sử dụng Filter Expression.

Khi mở rộng hệ thống, cần xem xét bổ sung Global Secondary Index dựa trên tenant hoặc nhu cầu truy vấn thực tế.

## 6. Truy vấn lịch sử thực thi

Lịch sử được truy vấn bằng Partition Key jobId.

Sort Key executionKey hỗ trợ:

- Sắp xếp theo thời gian.
- Lấy lịch sử mới nhất.
- Truy vấn theo khoảng thời gian.
- Phân trang kết quả.

Sử dụng ScanIndexForward = false để lấy bản ghi mới nhất trước.

## 7. Phân trang

### Tham số API

- limit: Số lượng bản ghi yêu cầu.
- cursor: Vị trí tiếp tục truy vấn.

### Giá trị mặc định đề xuất

- limit mặc định: 20.
- limit tối đa: 100.

Cursor được xây dựng từ LastEvaluatedKey và cần được kiểm tra tính hợp lệ khi nhận lại từ client.

DynamoDB có thể trả về ít bản ghi hơn limit khi áp dụng Filter Expression.

## 8. Kiểm soát cập nhật đồng thời

Sử dụng trường version kết hợp ConditionExpression.

Khi cập nhật Job:

1. Đọc phiên bản hiện tại.
2. Kiểm tra phiên bản mà client cung cấp.
3. Thực hiện cập nhật có điều kiện.
4. Tăng version.
5. Trả về lỗi xung đột nếu phiên bản không còn phù hợp.

## 9. Kiểm soát thực thi trùng lặp

Worker tạo bản ghi Execution bằng Conditional Write.

Nếu executionKey đã tồn tại, Worker cần kiểm tra trạng thái bản ghi trước khi quyết định bỏ qua hoặc phục hồi lượt chạy.

Các request thay đổi dữ liệu cần sử dụng Idempotency Key để hạn chế tác động trùng lặp.

## 10. Index Strategy

Phase 1 chưa sử dụng Global Secondary Index.

Lý do:

- Số lượng Job dự kiến nhỏ.
- Lịch sử đã được tổ chức theo jobId.
- Giảm độ phức tạp triển khai.
- Hạn chế chi phí bổ sung.

Các chức năng thống kê toàn hệ thống cần được đánh giá riêng trước khi bổ sung Index.

## 11. Kết luận

Access Patterns hiện tại đáp ứng các chức năng quản lý Job và truy vấn lịch sử thực thi trong phạm vi Phase 1.

Thiết kế sẽ được đánh giá lại khi triển khai và kiểm thử với dữ liệu thực tế.

## 12. Worker Access Patterns - Week 2
<!-- task6-docs -->

| Operation | Table | Condition / purpose |
|---|---|---|
| Load Job | TaskSchedulingJobs | GetItem by jobId, consistent read |
| Claim execution | TaskSchedulingExecutions | Conditional PutItem; key absent |
| Check existing execution | TaskSchedulingExecutions | GetItem by jobId and executionKey |
| Record running/retrying attempt | TaskSchedulingExecutions | Conditional UpdateItem using ownerToken, revision and expected state |
| Finalize SUCCESS / FAILED | TaskSchedulingExecutions | Conditional UpdateItem using current ownership and state |

No changes to table keys or indexes are needed for these Worker patterns.
Do not automatically claim an old RUNNING/RETRYING record again.
Query-based execution history REST endpoints remain a subsequent task.
DynamoDB status persistence and SQS send are not one atomic operation.
