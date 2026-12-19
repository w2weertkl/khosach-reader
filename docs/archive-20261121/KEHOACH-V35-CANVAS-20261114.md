# Kế hoạch hoàn thiện canvas “Viết” — ít việc, ưu tiên hiệu quả

2026-11-14 · **CHỈ LẬP KẾ HOẠCH, CHƯA SỬA APP**. Nguồn mới nhất:
`HANDOVER-V35-M3-TIEP.md`, kèm `AGENTS.md`, `STATE.md`, `ADB-TEST.md` và
`/home/ad/.opencode/plan/koreader-v35-m3-debug.md`. Handover cũ về T3/T4 có
phần đã lỗi thời: theo báo cáo mới, fix #4 đã test máy; T3 B/C, T4, T5 đạt;
T7 bút vẽ được theo chủ dự án, **chưa chứng minh phân loại tool/palm rejection**.
T6 đang dở; T9/T10/T11 chưa xong; T8/T12 mới có host. Gate tại lúc rà soát:
209/209. Hash `canvas.lua` host `8eb938920d20d59dc10c268a17e697dd`, khớp
handover; chưa đối chiếu lại file máy trong phiên lập plan.

## 1. Nguyên tắc nhanh và an toàn

- Làm P0–P2 trước: tránh mất nét, sửa 2 lỗi UI nhỏ, giảm thao tác. P3 thêm
  **tối đa 2 độ dày + 3 màu**, không làm bộ công cụ đồ họa lớn. Nếu phương án
  màu gặp vướng tương thích/thiết bị, tách màu ra, không chặn các fix còn lại.
- Không thay đổi code core/native, plugin khác, sách thật, `.sdr`, notes,
  secrets hay settings; thay đổi core/native phải xin duyệt. Không xóa, ghi đè,
  chuyển hoặc dùng bản vẽ 13 nét của chủ dự án làm fixture phá hỏng. T9/T8/T12
  dùng sách **fixture riêng** và ID riêng; ngay cả “sách thử” ở handover cũng
  chứa dữ liệu thật. Không chạy toàn bộ `push.sh` (có ghi đè/xóa file khác).
- Repo không có commit, nhiều file untracked: trước sửa copy baseline đúng các
  file liên quan có ngày vào `/tmp/opencode/`, lưu checksum; không reset/clean.
  Dùng đúng serial ADB, chỉ push code cần test/restart/force-stop sau đồng ý.
  Kiểm bản code thực sự đang chạy, không chỉ hash `/sdcard`.
- M3 chưa hoàn tất; M4 build/sign/phát hành cần chủ dự án đồng ý. Không thay
  `settings.reader.lua` bằng backup cũ, không `sed` khi app chạy. Tắt debug qua
  menu KOReader, thoát bình thường và kiểm lại cả `debug`/`debug_verbose`.

## 2. P0 — chốt việc còn dở trước khi đổi hành vi

1. **T6 Hủy:** xác nhận canvas có thay đổi và có/không có nét chưa lưu với
   người dùng trước. Hủy qua hộp xác nhận → so hash sidecar và mở lại: nét đã
   lưu giữ nguyên, nét mới chưa lưu không còn. Nếu trạng thái đã thay đổi so
   với handover thì dùng fixture mới, không tự hủy nét đang vẽ của người dùng.
2. **T10 + T3-D:** sau khi người dùng đồng ý force-stop và xác nhận không còn
   nét chưa lưu, kiểm note + marker + nội dung nét sau mở lại và checkmark.
   T2/T3 C đã qua thoát bình thường; không kết luận lực dừng cũng giữ cờ nếu
   chưa đo. T9 và T8/T12 chỉ trên fixture riêng, không sửa file thật.
3. **B-1 xem hình:** test tap dòng marker bằng dữ liệu fixture: ghi chính xác
   hành vi, không mặc định link mở bản vẽ. Đường đã được báo PASS là
   highlight → Menu Highlight → `…` → Viết → Vẽ; note view native hiển thị
   text, không có preview bản vẽ. Đây là **vấn đề khám phá/tiện dụng** chứ
   không khẳng định lưu mất hình.

## 3. P1 — lỗi nhỏ, làm cùng một lượt

| Việc | Sửa tối thiểu và tiêu chí |
|---|---|
| B-2 | `canvas.lua:_build_toolbar` và `_toolbar_changed`: dùng **một** map nhãn màu VI; lúc mở đã là “Màu: đen”, sau đổi vẫn đúng. Test callback `text_func` + UI thật/stub đúng contract. |
| B-3 | Khởi tạo trạng thái Undo **và Redo** theo stack ngay khi dialog mới/mở lại, không `setDirty` trước khi widget được show. Vẽ → undo bật; undo hết → tắt, redo bật; hành động mới xóa redo. Test cả lưu/mở lại. |
| B-4 | Không sửa app: log xoay nhanh, screenshot Boox có prefix/ảnh cũ. Thu theo thời điểm thao tác, ảnh liên tiếp + log + state; không dựa vào 1 ảnh. Không suy luận notification chỉ từ 2 giây refresh. |

Mỗi lỗi có test tái hiện FAIL→PASS trong `deploy/verify/verify-writenote.lua`
section J, dùng `canvas.lua` thật; không thay test bằng grep. Giữ regression
bug #4 `Geom` và flash_ui pending. Nhãn “Trở lại” hiện là **redo**, cân nhắc
đổi thành “Làm lại” trong cùng lượt nếu phù hợp và không gây nhầm nút Back.

## 4. P2 — dễ tìm lại bản vẽ, không sửa note core

**Khuyến nghị B thay vì chỉ viết hướng dẫn:** spike ngắn tìm hook plugin hiện
có. `readerhighlight.lua` tạo dialog note native trực tiếp; “thêm nút ngay
trong dialog note” **chưa chứng minh làm được** mà không sửa core/monkey-patch.
Không gọi thay đổi chooser hiện có là nút nằm trong note view.

- Phương án nhanh nếu hook hỗ trợ: trong **menu highlight hiện có** thêm nút
  “Xem bản vẽ” chỉ khi annotation có marker, gọi cùng luồng mở lại canvas theo
  index; giữ “Viết” → [Gõ chữ | Vẽ], không thay đổi luồng người dùng đang quen.
  Kiểm tên nút/vị trí, chọn đúng drawing, không tạo mới khi ID thiếu, không thay
  hay nối note cũ. Việc này giúp bớt bước nhưng vẫn phải vào menu highlight;
  **không phải preview tự động trong cửa sổ Ghi chú**.
- Nếu hook không an toàn hoặc mất nhiều thời gian: giữ nguyên luồng đã hoạt động
  và thêm hướng dẫn ngắn trong menu tài liệu; báo giới hạn rõ. Không tự monkey-
  patch core hay đổi marker/nội dung note. Preview ảnh ngay trong note là công
  việc riêng cần chủ dự án duyệt. Cả hai phương án test note chữ, note AI,
  highlight không marker, marker sai/mất, trở về đọc sách và reopen đúng nét.

## 5. P3 — cải tiến vẽ vừa đủ

### 3a. Độ dày: ưu tiên trước, rủi ro thấp

Thêm 2 mức xen giữa: đề xuất **2, 3, 5, 7, 9** px tham chiếu (thử thực tế trên
Tab 8C rồi chốt), hiển thị rõ bằng số hoặc 5 tên Việt; nút bấm tuần tự, không
thêm dialog phức tạp. Giữ nguyên nét 2/5/9 của JSON cũ. **Quan trọng:** mặc định
hiện là `Strokes.WIDTHS[2] = 5`; sau chèn mức mới phải giữ mặc định **5**, không
để đổi sang 3. Đồng bộ label trong `_build_toolbar` và `_toolbar_changed`.
Schema validate hiện chấp nhận width 1–64, nên width mới có thể được bản cũ
đọc; vẫn test round-trip bản cũ/mới, render/mở lại trên tỉ lệ khác và giới hạn.

### 3b. Màu: làm sau độ dày, chỉ khi spike hiển thị đạt

Khác đơn sắc, Tab 8C có màn màu. `strokes.lua` hiện chỉ có black/dark/light;
`canvas.lua` ánh xạ sang hằng xám; KOReader có `Blitbuffer.ColorRGB24/32`, nhưng
**chưa chứng minh framebuffer, cài đặt color rendering và refresh trên Tab8C
hiển thị màu thật**. Trước hết test bằng một fixture: vẽ ô/nét **đỏ, xanh dương,
xanh lá** qua API màu KOReader, xác nhận bằng mắt + ảnh/log cùng phiên, kiểm tra
`Device:hasColorScreen()` và `Screen:isColorEnabled()`/thực tế. Không tự thay
setting màn hình. Nếu không hiện màu hoặc quá chậm: dừng nhánh này, giữ xám và
báo lý do; không hứa “màu thật”.

Nếu đạt: palette tối đa 6 ID: `black`, `dark`, `light` + `red`, `blue`, `green`;
hiển thị nhãn VI; không bỏ/đổi nghĩa ID cũ. Máy đơn sắc phải vẫn **đọc được**
file có màu và render fallback xám dễ phân biệt; không cần bắt máy đơn sắc hiển
thị bảng màu mới. Mặc định vẫn đen. Test save/reopen cả sáu màu trên fixture,
ảnh màu thật trên Tab8C, máy đơn sắc/fallback, màu xám cũ, undo/redo/tẩy, debug
và không crash. Tránh chồng nhiều nút hoặc thêm thư viện.

**Cổng tương thích quan trọng:** `Strokes.validate` bản hiện tại kiểm ID màu
theo danh sách cố định → APK/plugin cũ sẽ báo dữ liệu chứa ID màu mới là hỏng,
dù cùng schema version 1. Không tự ghi nét màu mới vào data thật khi còn có thể
chạy code cũ (push test, downgrade, duplicate plugin). Thử trên fixture tách biệt,
test nâng cấp/downgrade đọc không ghi đè; tài liệu phải ghi rõ giới hạn. Muốn
phát hành màu: chốt với chủ dự án chính sách tương thích (ví dụ xuất bản/plugin
mới bắt buộc, downgrade chỉ đọc/báo không hỗ trợ và giữ file, hoặc thiết kế
schema/migration được duyệt). Không âm thầm chuyển nét màu sang xám hay ghi đè
JSON khi bản cũ không hiểu. Nếu không giải quyết gọn, hoãn 3b.

## 6. Rà logic canvas — các kiểm tra cụ thể theo ưu tiên

Đây là **phát hiện đọc code/giả thuyết cần test**, không phải kết luận lỗi máy:

1. **P0 lưu/hủy:** `save_actions.lua:57–85` ghi JSON trước marker/flush;
   nếu lưu lại bản cũ rồi bước sau thất bại, JSON có thể đã đổi. Viết test
   failure injection `ensure_index`, marker, flush, verify, kể cả đóng app và
   Hủy sau lỗi; so **toàn bộ nét**, không chỉ ID/tồn tại. Thiết kế giữ snapshot
   cũ/phục hồi hoặc báo kết quả chính xác trước phát hành; không tuyên bố atomic
   hai nơi. `draw_store.lua` đang bỏ qua kết quả `fsync`/`close`: kiểm lỗi, khả
   năng filesystem Android và báo fail phù hợp; không hứa chống mất điện.
2. **P0 marker mất:** `main.lua` khi có marker nhưng drawing không tồn tại hiện
   có nhánh cho tạo canvas mới cùng ID; khi JSON thiếu cũng phải kiểm. Test
   cảnh báo/dừng, giữ nguyên dữ liệu, tránh lưu đè khi chưa biết lý do. Test
   annotation text/AI, EPUB/PDF event và ID ổn định sau di chuyển sách.
3. **P1 thao tác:** `strokes.lua` undo/redo theo nét, tẩy quét xóa **cả nét**,
   không phải xóa một đoạn; ghi rõ trên UI/hướng dẫn. Kiểm nhiều nét giao nhau,
   tẩy nhanh, undo/redo, ngắt nét/ra ngoài vùng và Back/Hủy. Giới hạn hiện tại
   500 nét, 5000 điểm/nét, file 5 MB; test khi đạt ngưỡng và thông báo rõ nếu
   không nhận thêm, không để người dùng tưởng đã vẽ đầy đủ.
4. **P1 input:** `stylus.lua` thay callback cũ trong lúc canvas mở rồi restore
   khi đóng, không phải không bao giờ đụng callback cũ. Kiểm xung đột chủ sở hữu,
   đóng khi có lỗi; `canvas:onShow` return sớm khi thiếu API bút làm adapter
   ngón không được tạo. Test fallback, bút/ngón đồng thời, down/move/up/cancel,
   toolbar và lật trang sau đóng. Không hứa palm rejection từ T7 hiện tại.
5. **P2 hiệu năng & xoay:** `paintTo` duyệt và vẽ lại toàn bộ strokes bằng
   nhiều `paintRect`, dù refresh vùng nhỏ. Đo với fixture ít nét và nhiều nét
   trên Tab8C, độ trễ/ghosting trước tối ưu; kiểm tọa độ canvas/letterbox khi
   xoay và màn khác. Chỉ tối ưu khi có số liệu hoặc user thấy khó chịu, không
   viết lại renderer theo phỏng đoán.
6. **P2 dữ liệu:** ID hiện sinh từ thời gian + địa chỉ + counter, không có
   chứng minh ngẫu nhiên/duy nhất tuyệt đối; kiểm trùng và bản sao `.sdr` không
   tự gộp. Test JSON cũ, version lạ, corruption/id mismatch, retry, không log
   nội dung riêng tư. Hạn chế phạm vi, nếu giải pháp lớn → báo để duyệt riêng.

## 7. Thứ tự thực thi / kiểm thử / bàn giao

1. Bảo toàn trạng thái thiết bị → P0 T6/T10; lập fixture riêng trước các test
   phá hỏng. P0 logic lưu/marker phải được tái hiện và xử lý hoặc nêu blocker,
   không trì hoãn rủi ro mất nét chỉ để hoàn thiện màu.
2. Fix B-2/B-3 + P2 nếu chủ dự án chốt; test UI FAIL→PASS. Làm độ dày 3a và
   test tương thích; sau đó spike màu 3b, chỉ thực hiện nếu gate màu/tương thích
   đạt. Thay đổi ít nhất số file có thể; không chạy 2 agent sửa cùng file.
3. Gate trong `AGENTS.md`: syntax + 6 verify, LuaJSON runtime parity, pipefail,
   output thật + exit. Test `canvas.lua` thật theo Widget lifecycle, Geom refresh,
   input và callbacks; thử color với framebuffer thật, không chỉ mock/grep.
4. Chỉ push file sửa lên đúng serial sau đồng ý, xác minh code chạy một lần;
   test lại T3/T4/T5/T6/T7 + bảng màu/độ dày, Hủy/undo/redo/tẩy, quay lại trang,
   T9/T10, các lỗi fixture T8/T12, T11 chức năng cũ. Thiếu AI key = BLOCKED,
   không yêu cầu user gửi key. Chụp log/ảnh riêng tư có kiểm soát.
5. Ghi `ADB-TEST.md` mục `[V3.4]`, `STATE.md` header + nhật ký, giữ rõ
   PASS/FAIL/BLOCKED. Xác minh debug và tắt qua UI khi xong, không ghi đè
   settings hay khôi phục backup cũ. Nếu chưa làm được thì báo còn bật.
6. Sau khi host và máy đạt phạm vi đã chốt: hỏi trước M4, xử lý những BLOCKED;
   kiểm stage trước vì script xóa stage, VERSION mới → build → ký release →
   V-PACK + đủ model TTS → cài mới không push và nâng cấp bảo toàn dữ liệu
   sau đồng ý → APK/checksum SFTP đối chiếu. Không phát hành trong phiên plan.

## 8. Cần chủ dự án quyết định

1. Đường xem hình: **khuyến nghị** thêm “Xem bản vẽ” trong menu highlight nếu
   hook an toàn; hay chỉ hướng dẫn hiện tại? Nút đó không phải preview trực tiếp
   trong dialog note; preview cần công việc riêng.
2. Đồng ý bộ 5 độ dày + tối đa 3 màu mới như §5, với điều kiện màn hiển thị
   thật và chính sách không hỏng dữ liệu khi về bản cũ? Nếu không, giữ màu xám.
3. Trước phát hành: có xuất note `.md` hay chỉ Sổ tay KOReader; cách xử lý bản
   sao sách/orphan; các test chưa có máy/AI key có được trì hoãn không.
