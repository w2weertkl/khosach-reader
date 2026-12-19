# Kế hoạch tiếp tục V3.5 — Tab 8C

2026-11-15 · **Kế hoạch, chưa thực thi.** Đọc `AGENTS.md`, `STATE.md` header
(9) và `ADB-TEST.md [V3.5]`; các checklist/handover cũ có thể đã lỗi thời.
Ưu tiên kiểm thử tay lỗi B; không điều tra lại A/C nếu không có triệu chứng mới.

## 1. Trạng thái cần hiểu đúng

- **A:** theo bằng chứng máy, ở backend **Tự động**, engine hệ thống bị treo rồi
  app chuyển sang Piper, giữ trang/câu; chưa chứng minh engine hệ thống đã hoạt
  động. Chọn riêng **Hệ thống máy** không tự chuyển Piper. Player được tạo không
  tự chứng minh đã nghe tiếng; xác nhận nghe bằng tai khi nghiệm thu. Ngưỡng chờ
  thực tế khoảng 38 giây ở case đã đo, không hứa chuyển ngay.
- **B:** code và verify có rồi, **chưa test đổi tay/bút thật**. ADB inject tay
  không thay thế stylus; không đánh dấu PASS dựa trên host.
- **C:** nút “Xem bản vẽ” đã test máy, text/JSON không đổi theo báo cáo. Theo
  code hiện tại, đường `view_only` kiểm dữ liệu trước khi mở, nhưng vẫn mở
  canvas có nút Lưu; **không mô tả là chế độ khóa ghi**. Xem có lưu được hay
  không và mong muốn của người dùng nếu việc đó quan trọng, không tự đổi UX.
- `stage-apk.sh` đã liệt kê 9 file Viết và 6 file TTS, nhưng VERSION hiện vẫn
  `V1.3.14-noflashcard-20261113`; các fix đang được push trên máy, **chưa nằm
  trong APK đã bàn giao**. Chạy stage với marker cũ không đủ cho bản phát hành.
- T9 orphan và T11 regression từng còn mở; AI thiếu key được báo BLOCKED. Ngoài
  test B còn các gate đóng gói/cài mới khi xuất APK, không nói cả dự án đã xong
  chỉ vì B đạt.

## 2. Bước 1 — test B với người dùng

1. Kiểm kết nối Tab 8C `9E0C3DC4`, màn hình và canvas hiện tại; xác nhận trước
   khi Hủy rằng không có nét chưa lưu người dùng muốn giữ. Dùng canvas hoặc
   highlight **mẫu riêng**, không sửa/xóa notes, JSON hay annotation thật.
2. Người dùng vẽ **ngón → nhấc hẳn → bút**, ít nhất 10 lần; rồi **bút → nhấc
   hẳn → ngón**, ít nhất 10 lần. Ghi số lần nét sau không xuất hiện. Thử thêm
   vài lần chuyển nhanh và đặt tay cạnh bút, ghi riêng, không nhầm với 20 lượt
   nhấc hẳn. Xong nhấn **Hủy**, xác nhận không lưu; kiểm trang vẫn chạm/lật
   bình thường. Không cho rằng test này chứng minh palm rejection toàn diện.
3. **PASS:** 10/10 mỗi chiều, không mất nét; Hủy không làm đổi bản đã lưu,
   không crash và đọc sách bình thường. Có bất kỳ lần fail → ghi FAIL, thứ tự
   và thời điểm; kiểm log nền ngay (cả `keep.log*`), so với hành vi mắt người.
   Nếu máy hoặc bút chưa sẵn sàng → BLOCKED, tiếp tục các phần độc lập.
4. Nếu tái hiện: tái hiện trên mẫu, thu log sự kiện tối thiểu không có nội dung
   sách/ghi chú, viết test host theo chuỗi thực, sửa tối thiểu trong plugin rồi
   test lại cả hai chiều. Không đưa A/C trở lại trạng thái chưa làm chỉ vì B lỗi.
   Ảnh Boox có thể stale: dùng ảnh kèm log và xác nhận mắt, không tin một ảnh.

## 3. Bước 2 — kiểm ngắn phần A/C và các việc còn mở

- **A:** xác nhận hiện chọn Tự động; xem log fallback đã có và hỏi người dùng
  có nghe tiếng sau chuyển không. Không đổi engine/giọng/model đang dùng khi
  chưa được duyệt. Nếu muốn kiểm false-positive: sau khi đồng ý và có engine
  hệ thống hoạt động, test khoảng 5 phút ở Tự động; xác nhận có tiếng, không bị
  cắt/chuyển Piper nhầm, không lặp/bỏ câu. Không có engine hoạt động → BLOCKED,
  không lấy Piper để chứng minh system khỏe.
- Quy tắc timeout dùng thời gian/độ dài **byte** và tốc độ, không đo trực tiếp
  có âm thanh: có nguy cơ cắt nhầm engine đọc chậm/đang nói. Nếu tái hiện, thu
  bằng chứng và viết test trước khi sửa; không tự chỉnh ngưỡng hay tuyên bố
  “không có tiếng” chỉ từ `isSpeaking()`.
- **C:** giữ kết quả PASS đã báo; kiểm lại ngắn note view/editor trên mẫu nếu
  có thay đổi liên quan, text đang nhập không mất, chọn đúng bản vẽ. Nếu người
  dùng muốn “chỉ xem” thật hoặc muốn chỉnh vẽ tại đây, hỏi rõ trước khi đổi.
- T9/T11: đánh dấu PASS/FAIL/BLOCKED đúng theo những gì kiểm được; AI thiếu key
  là BLOCKED, không yêu cầu gửi key. Không tự cài giọng hay thay voice bank.
- Vị trí sách đã đổi 73→85 khi test A: hỏi người dùng có muốn về 73 không; chỉ
  đổi qua UI khi được đồng ý. Không tự ghi đè setting/metadata của sách.

## 4. Bước 3 — verify và chuẩn bị bản phát hành

Gom các thay đổi cần thiết, chạy **một lần** gate `AGENTS.md` có pipefail; ghi
nguyên output + exit. Test thực tế tương ứng với phần đã sửa, không dựa riêng
vào host. Kiểm debug/verbose; sau đo, ưu tiên tắt qua UI và thoát bình thường,
không `sed` hay khôi phục settings cũ đè lên máy; nếu chưa tắt được ghi rõ.

**Build/chuyển APK là bước riêng, sau khi người dùng đồng ý:**

1. Kiểm thư mục `koreader/platform/android/deploy-bundle/` trước khi stage vì
   script xóa stage. Bump VERSION mới trong `deploy/stage-apk.sh`, rồi stage.
2. Build theo `AGENTS.md`, kiểm `BUILD_EXIT`, lỗi Kotlin; ký bằng
   `deploy/sign-apk.sh`, kiểm `CN=Kho Sach`. V-PACK đọc marker và bundle: 9 file
   writenote, 6 file TTS đúng hash, đủ model Piper vi/en/zh + espeak, không chứa
   notes hay user settings/key. Không khẳng định APK hoạt động chỉ vì file-list.
3. Test cài mới **không push** trên môi trường được đồng ý, test nâng cấp giữ
   ghi chú/settings và khởi chạy A/B/C; không tự gỡ app, xóa dữ liệu hoặc ghi đè
   dữ liệu người dùng. Ghi rõ thiếu máy/thiếu test = BLOCKED.
4. APK + checksum tại `deploy/apk/` và `sftp:/home/admin/backup/koreader/`, so
   checksum. Ảnh/log trong `/tmp/opencode/v35-device/` có thể chứa nội dung sách
   hoặc dữ liệu riêng tư: chỉ backup SFTP khi chủ dữ liệu đồng ý.

## 5. Báo cáo kết thúc

Cập nhật `STATE.md` + một dòng nhật ký và `ADB-TEST.md [V3.5]` nếu có kết quả
máy mới. Nêu B số lần đạt/thử, A là fallback **auto** hay system thực sự hoạt
động, C theo phạm vi đã test, test còn BLOCKED, debug, kết quả gate/exit và APK
đã hay chưa build. Không lặp lại điều tra cũ, không báo PASS khi chưa test.
