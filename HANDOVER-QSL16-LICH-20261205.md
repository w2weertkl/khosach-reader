# HANDOVER — F2 LỊCH (QSL16) — mô-đun thay được

> Ngày 05/12/2026. Pha F2 tách khỏi F1 (lọc thật QSL15 đã PASS máy).
> **Ràng buộc chủ dự án (05/12):** Lịch là **mô-đun trong `panels/lich/`**, chỉ dùng
> `ctx` API của nền tảng ô (`2-10-qsl-panels.lua`); gỡ/thay bằng mô-đun khác phải
> không sửa lõi QSL/FileManager. Nền tảng chỉ được thêm API **chung**, không nhét
> logic lịch vào lõi.

## 0. Hiện trạng (bằng chứng)

- `deploy/panels/lich/main.lua:19` — banner là **placeholder xám** (`M.BANNER_H=190`,
  `bb:paintRect(... th.faint)`), ghi rõ "SVG vẽ ở P5".
- `main.lua:11` — tự ghi "Chữ tháng/năm + nhập ghi chú: hẹn bước sau".
- Lưới ngày 64×64 vẽ khung nhưng **không có số ngày**, không có hàng thứ.
- `main.lua` chỉ đọc `store` (`sel/moff/notes`) — **chưa có đường nhập ghi chú**
  (gõ/pen/voice đều chưa).
- Nền tảng `2-10` mới có `ctx.text/icon/store/files/invalidate/net`; **chưa có API
  ảnh trong bundle** cho banner; `ctx.pen`/`ctx.audio` còn stub "chưa triển khai"
  (`2-10:373-400`).
- Icon modern sẵn: `prev/next/pen/mic/note/cal` (32/38/40/44 × light/inv) ở
  `proto-giaodien/icons-modern/`.

## 1. Phạm vi F2 (chốt theo yêu cầu)

1. **Banner 7 kỳ quan** thay ô xám: 7 ảnh line-art trắng-đen (PLAN §3.3/§4), mỗi
   tháng hiện 1 kỳ quan (xoay vòng 7), co theo bề rộng ô (dọc 400→169px, ngang
   ~540→190px), không animation.
2. **Tháng/năm + hàng thứ + số ngày**: hàng nav "Tháng M/YYYY" + nút ◀ ▶ (icon
   `prev/next`), hàng T2..CN, số 1..30 trong ô (ctx.text), giữ chấm ghi chú.
3. **Ghi chú ngày 3 đường** (PLAN §7.3 — tái dùng engine, không viết lại):
   - **Gõ chữ**: `ctx.text_input` (nền tảng mở InputDialog chuẩn).
   - **Giọng nói**: cùng InputDialog — plugin `voiceinput` đã patch `InputDialog.show`
     thêm nút **Nói** (record + ASR offline) → chữ vào ô → lưu như gõ.
   - **Viết tay (pen)**: `ctx.pen.open(file, cb)` mở lại `CanvasDialog` của plugin
     `writenote` (standalone, không cần highlight), lưu JSON sidecar trong
     `panels/lich/notes/<ngày>.json`; chạm ghi chú lần nữa để xem/sửa.
4. Giữ nguyên: lưới 30 ngày cố định, tap ngày phát `date:selected`, `moff` lưu tháng,
   mọi lời gọi pcall (1 lỗi không giết app; 3 lỗi liền → tự tắt như DACTAC §2e).

**Ngoài phạm vi:** cuộn vô hạn theo tháng, nhắc việc/Sắp tới, 7 SVG màu, A54.

## 2. Thay đổi nền tảng (API chung, không logic lịch)

- `ctx.image(bb, x, y, name, w, h)` → vẽ PNG trong `panels/<id>/assets/img/<name>.png`
  (ImageWidget, scale_factor=0, cache widget theo name+w+h). Trả true/false.
- `ctx.text_input(opts, cb)` → InputDialog chuẩn (title/input/hint) → `cb(text|nil)`.
  Không tự vẽ bàn phím; voiceinput tự gắn nút "Nói".
- `ctx.pen.open(opts, cb)` → mở `CanvasDialog` (require plugin `writenote`), với
  `drawing` đọc từ file JSON, `on_save` ghi file, `cb(ok, path)`.
  Không có plugin → `cb(nil, lý do)` (mô-đun hiện thông báo, không sập).
- DACTAC cập nhật §2c/§2d (3 API trên). `manifest.needs` thêm `pen=true` cho lich
  (chỉ khi dùng pen; audio không cần vì đi qua InputDialog của voiceinput).

## 3. Asset (7 kỳ quan, line-art)

- Nguồn SVG: `deploy/tools/svg-lich/wonder-{1..7}.svg` (không stage).
- PNG bundle: `deploy/panels/lich/assets/img/wonder-{1..7}.png` — 450×190, gray8,
  nền trắng, nét đen 3px (e-ink). Sinh bằng `python3 + cairosvg` (script
  `deploy/tools/gen-lich-wonders.py`), có `SHA256.txt`.
- Thứ tự: 1 Giza · 2 Vườn treo Babylon · 3 Zeus · 4 Artemis · 5 Mausoleum ·
  6 Rhodes · 7 Hải đăng Alexandria; tháng M hiện kỳ quan `((M-1) % 7) + 1`.

## 4. Các bước

- **B1**: sinh 7 SVG + PNG, xem trước trên máy (ảnh gửi SFTP để duyệt).
- **B2**: nền tảng `ctx.image` + sửa `panels/lich/main.lua`: banner co giãn, nav
  tháng/năm + icon, hàng thứ, số ngày, chấm ghi chú, ghi chú text dưới lưới.
- **B3**: `ctx.text_input` + `ctx.pen.open`; module thêm vùng ghi chú + menu 3 nút
  (Gõ chữ / Viết tay / Ghi âm) → lưu store/JSON.
- **B4**: verify: mở rộng `verify-qsl-panels.lua` (banner ảnh, tháng/năm, số ngày,
  3 đường nhập, thiếu plugin pen → không sập), bump marker 3 nhánh + verify-lite
  (số file tăng theo số PNG), `verify --full` ×3, build ELITE, test Tab8C
  (`Patching failed`=0), snapshot + SFTP.

## 5. Rủi ro / bẫy

- `TextWidget` 30 ô/lần vẽ: cache face trong nền tảng đã có; đo thời gian paint
  (<100ms). Nếu chậm → vẽ số ngày bằng `ctx.text` 1 lần/ô vẫn chấp nhận.
- `CanvasDialog` là `is_doc_only` → mở từ FileManager (QSL) phải bỏ cờ hoặc dùng
  dialog riêng; kiểm trên Tab8C trước khi chốt.
- Nút ◀ ▶ 64px: giữ hit-test cũ; icon `prev/next` vẽ bằng ImageWidget (có thể
  không đổi màu theo theme) — nếu xấu dùng `paintRect` mũi tên.
- Ảnh 450×190 ở ô dọc rộng 400 → scale 0.89 (không mờ trên e-ink); không dùng
  scale_factor mặc định (thu-vừa-khung) để tránh bẫy mosaic.
- Thêm file vào bundle ⇒ **bump marker cả 3 nhánh + sửa verify-lite cùng lúc**.

## 6. KẾT QUẢ (phiên 05/12 — code + gate + build + TEST MÁY PASS)

- Verify QSL **148/0** (+18 case QSL16: layout/banner PNG thật/sai thứ tự ảnh/tháng-năm/
  hàng thứ/số ngày/menu 3 đường/mở hộp ngay/gõ chữ/hiện chữ/viết tay/xoá + file/
  nền tảng/đổi mô-đun/choice 0.5s/icon staged). Gate `verify --full` **exit 0 ×3 nhánh**
  (FULL 513 · LITE 498 · ELITE 501 file · V-PROTOTYPE 370 · CHECK_DOCS_OK).
- Marker FULL `V1.3.114-qsl16-lich-20261205` · LITE `V2.0.89-lite-qsl16-lich-20261205` ·
  ELITE `V3.0.47-elite-qsl16-lich-20261205` (stage-apk.sh + verify-lite + STATE §1).
- Build ELITE PASS 0 `^e: `: `KhoSachElite-V3.0.47-elite-qsl16-lich-debug-20261205.apk`
  (180.090.315 B, sha256 `d228a4cc67f2…`), `install -r` giữ SAF + re-extract
  (`copied=500 skipped=1`).
- **Test Tab8C PASS**: boot→trang chủ (banner Mausoleum T12) · Tháng T11→Artemis→T12 ·
  chọn ngày 20/28/29 đúng · ghi chú chữ lưu + hiện dưới lưới + chấm · viết tay canvas →
  JSON 1,7KB (`panels/lich/notes/2026-12-28.json`) · Xoá hết (store + file, không mồ côi) ·
  menu "Đổi mô-đun ô lớn" chuyển Lịch↔Đồng hồ (nhớ qua `panels/assign.lua`) · hộp "Ghi chú
  bằng giọng nói" + nút "Nói" (voiceinput) + đã cấp quyền mic · mở sách 2 luồng overlay
  tự đóng, thoát sạch (exit 0) · `adb logcat -d | grep -c 'Patching failed'` = **0**.
- Chưa đo: phiên âm giọng nói thành chữ (cần người đọc thật trên máy).
- Bẫy máy ghi nhận (§5 đã liệt kê): tham số ctx.image · defer treo · tap-ma dialog ·
  `mkdir notes/` · logger chunk-nil · đo nhầm hàng ô (tưởng tap hỏng, hoá ra đúng).

## 7. ẢNH TEST (SFTP `giao-dien/qsl16-20261205/`)
- `01-banner-mausoleum.png` (banner + Tháng 12/2026 + hàng thứ) · `02-ghichu-menu.png`
  (menu Ghi chú ngày + nút Viết tay) · `03-canvas-but.png` (canvas viết tay) ·
  `04-voiceinput.png` (hộp Giọng nói + nút Nói + quyền mic) · `05-clear-xong.png`
  (sau Xoá: hết chấm + "Chạm để thêm ghi chú").
