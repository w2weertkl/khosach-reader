# PROJECT — KOReader: TÍCH HỢP TTS ĐA NGÔN NGỮ

## 1. MỤC TIÊU
Chức năng tts nằm trong icon Play (hiện đang có xem live, chọn file để phát, phát stream, âm thanh, hẹn giờ ngủ, hướng dẫn)

Phát triển tính năng Text-to-Speech (TTS) tích hợp vào KOReader hiện tại.

Máy đọc sách ĐÍCH của V3 là máy nào? (Samsung chỉ để test) — điều này quyết định lớp 3 có bắt buộc làm ngay không
Máy TQ không GMS (Boox TQ/MeeBook…)Hệ thống cần có một nút TTS để người dùng:
- Bật và tắt chức năng đọc văn bản.
- Chọn ngôn ngữ: Tiếng Việt, Tiếng Anh, Tiếng Trung.
- Phát, tạm dừng, tiếp tục và dừng đọc.
- Đọc nội dung sách hoặc đoạn văn bản người dùng chọn.( đọc được liên tục tự sang trang tăng trải nghiệm tự động cho người dùng)
- Tiếp tục đọc khi chuyển trang theo khả năng của nền tảng.

## 2. TÍCH HỢP VỚI ÂM THANH TRÍ TUỆ

Chức năng TTS phải kết nối với hệ thống Âm thanh trí tuệ đã hoạt động đầy đủ.

Mục tiêu sử dụng:
- Có thể phát TTS đồng thời với âm thanh nền.
- Âm thanh nền tiếp tục phát trong khi TTS đọc.
- Điều chỉnh âm lượng TTS và âm thanh nền độc lập.
- TTS không làm gián đoạn chức năng Ambient Sound, Loop, Sleep Timer và Sound Mixer hiện có.
- Có cơ chế xử lý khi TTS và các chức năng Audio Player, Video Player, Live Stream hoặc hệ thống đọc khác xung đột.
- Khi TTS kết thúc hoặc dừng, âm thanh nền trở về trạng thái bình thường.

## 3. QUYỀN QUYẾT ĐỊNH CỦA OPENCODE

OpenCode được toàn quyền:
- Khảo sát source code và hạ tầng hiện tại.
- Lựa chọn TTS engine phù hợp.
- Tìm kiếm thư viện, API và giải pháp hỗ trợ ba ngôn ngữ.
- Quyết định sử dụng TTS offline, online hoặc kết hợp nếu phù hợp.
- Lựa chọn giọng đọc và cơ chế nhận diện ngôn ngữ.
- Thiết kế giao diện và vị trí nút TTS.
- Thiết kế cách kết nối TTS với Âm thanh trí tuệ.
- Quyết định cấu trúc module, quản lý tiến trình và tài nguyên.
- Tối ưu tốc độ đọc, độ trễ, CPU, RAM và dung lượng lưu trữ.

Không bắt buộc sử dụng một công nghệ hoặc kiến trúc được chỉ định trước.

Ưu tiên giải pháp ổn định, nhẹ, dễ bảo trì và tương thích với môi trường KOReader hiện tại.

## 4. QUY TRÌNH THỰC HIỆN

Giai đoạn 1 — Khảo sát:
- Đánh giá hệ thống âm thanh hiện có.
- Kiểm tra khả năng tích hợp TTS.
- So sánh các giải pháp hỗ trợ Việt, Anh, Trung.
- Xác định phương án phối hợp hai luồng âm thanh.
- Đề xuất kiến trúc và kế hoạch triển khai.

Giai đoạn 2 — Triển khai:
- Tạo nút TTS và giao diện điều khiển.
- Tích hợp lựa chọn ngôn ngữ.
- Triển khai đọc văn bản.
- Kết nối với Âm thanh trí tuệ.
- Xử lý các tình huống xung đột âm thanh.

Giai đoạn 3 — Kiểm thử: dựa trên sự kết hợp của người dùng và AI ( con người chịu trách nhiệm kiểm tra về giao diện, chức năng thực tế, âm thanh, hình ảnh)
AI chịu trách nhiệm đọc Log phát hiện lỗi trong quá trình kiểm của con người (phân chia công việc rõ ràng)
- Kiểm tra chất lượng đọc của cả ba ngôn ngữ.

- Kiểm tra phát, tạm dừng, tiếp tục và dừng.
- Kiểm tra chuyển trang khi đang đọc.
- Kiểm tra TTS đồng thời với âm thanh nền.
- Kiểm tra điều chỉnh âm lượng độc lập.
- Kiểm tra CPU, RAM, pin và độ ổn định.
- Kiểm tra hồi quy các chức năng hiện có.

## 5. RÀNG BUỘC
- Không làm hỏng hệ thống Âm thanh trí tuệ hiện tại, không làm hỏng các tính năng plugins đã thêm như AI, dịch, cấu hình của v2
- Không viết lại những module đang hoạt động tốt nếu không cần thiết.
- Không tạo audio backend trùng lặp nếu có thể tái sử dụng.
- Không để lỗi TTS làm treo hoặc thoát KOReader.
- Không tuyên bố hoàn thành nếu chưa kiểm thử thực tế.
- Hạn chế tạo tài liệu và biên bản không cần thiết.

## 6. ĐIỀU KIỆN HOÀN THÀNH

- Có nút TTS hoạt động trong KOReader.
- Chọn được Việt, Anh và Trung.
- Đọc được nội dung sách và văn bản được chọn.
- Có điều khiển phát, tạm dừng, tiếp tục và dừng.
- TTS và Âm thanh trí tuệ phát đồng thời ổn định.
- Điều chỉnh được âm lượng hai luồng độc lập.
- Không ảnh hưởng các chức năng hiện có.

## 7. YÊU CẦU ĐỐI VỚI OPENCODE

Trước tiên, hãy khảo sát và lập kế hoạch kỹ thuật dựa trên source code thực tế.

Được toàn quyền quyết định công nghệ, kiến trúc, thư viện và phương án triển khai. Không cần chờ phê duyệt từng lựa chọn kỹ thuật thông thường.

Ưu tiên tận dụng hạ tầng hiện tại, tránh xây dựng lại những gì đã hoạt động.

Kế hoạch phải thực tế, chỉ rõ phương án được chọn, lý do lựa chọn, rủi ro và cách kiểm thử. Không mở rộng phạm vi ngoài mục tiêu trên.
## ADB_TEST.md ghi chú cách test của AI v1 v2 v3... > bạn có thể ghi thêm để tăng hiệu quả,
