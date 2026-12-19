# HƯỚNG DẪN TEST — đợt "Viết" (M3) trên BOOX Tab 8C · 2026-11-14

> **Trạng thái máy hiện tại:** APK `KhoSach-V3.3.5-noflashcard-20261113` đã cài · push đủ
> (writenote 8 file · 14 patch · 7 font · 8 dict · 5 OGG âm thanh · TTS vi/en/zh + espeak ·
> logo · FTP config) · marker `V1.3.14-noflashcard-20261113` · boot **0 lỗi**
> (`Patching failed=0`, `FATAL=0`) · log nền `keep.log` đang chạy.
> **Máy:** Tab8C · Android 11 · màn **1404×1872** (tọa độ A54 trong ADB-TEST KHÔNG áp dụng).
>
> ⚠️ **Cờ canvas mặc định BẬT từ 2026-11-15** (nilOrTrue — cài mới là vẽ được ngay,
> không cần kích hoạt). Mục menu còn lại để **tắt** khi cần; T2 giờ là test optional.

---

## 0. CÁCH BÁO LỖI (quan trọng)

- Mỗi case **LỆCH kỳ vọng** → báo mình NGAY, kèm: **số case + mô tả đúng thấy gì**
  (ví dụ: "T4 — bấm Lưu không hiện notification").
- **Đừng tự sửa** file/code/trên máy — mình sẽ screenshot + đọc `keep.log` + chẩn đoán.
- Case **PASS** → ghi lại số, cuối ngày báo gộp 1 lần cũng được.
- Mình sẽ hỏi/thực hiện phần cần adb (T5/T8/T10/T12 — đã ghi rõ dưới).

---

## 1. CHUẨN BỊ (1 lần trước khi test)

1. **Nhập API key AI** (máy mới chưa có):
   ☰ menu → tab **Chức năng** (icon ▶) → **Công cụ khác ▸** → *AI Gemini: cài đặt API Key*.
2. Mở **1 sách có nhiều chữ** (epub/pdf) từ FileManager.
3. Báo mình — mình bật lại log nền + xác nhận app sống trước khi bạn bắt đầu.

---

## 2. CÁC CASE TEST

### T1 — M1 chữ (đường gõ luôn có, kể cả khi canvas bật)
1. Trong sách: **bôi đen** 1 đoạn (chạm giữ → vuốt).
2. Bấm **"Viết"** trong popup hiện ra → chọn **"Gõ chữ"**.
3. Dialog gõ chữ hiện → gõ vài chữ bằng bàn phím ảo KOReader → **Lưu**.
- **Kỳ vọng:** note vào Sổ tay/Bookmark của sách; thoát vào lại thấy text đã ghi.
- **Cancel:** lặp lại → bấm **Hủy** → note **giữ nguyên** (không đổi).

### T2 — Tắt/mở cờ canvas (optional — mặc định đã BẬT)
1. ☰ menu → tab **Chức năng** → **Công cụ khác ▸**.
2. Bấm **"Viết: cho phép vẽ canvas"**.
- **Kỳ vọng:** checkmark đổi trạng thái; tắt → "Viết" vào thẳng dialog gõ chữ (không chooser).

### T3 — Hiện chooser
1. Bôi đen 1 đoạn → bấm **"Viết"**.
- **Kỳ vọng:** hiện bảng chọn **[Gõ chữ | Vẽ] + [Hủy]**.
- Bấm **Gõ chữ** → phải **y hệt T1**.

### T4 — Canvas, vẽ NGÓN TAY
1. (T3) chọn **Vẽ** → vẽ 1 nét bằng ngón tay.
- **Kỳ vọng:**
  - Toolbar có: **Màu · Nét · Tẩy · Hoàn tác · Trở lại · Lưu · Hủy**.
  - Nét vẽ hiện đúng theo ngón.
  - **Hoàn tác/Trở lại/Tẩy** hoạt động đúng.
  - Bấm **Lưu** → notification **"Đã lưu bản vẽ."**

### T5 — JSON + mở lại (⚠️ phần file mình kiểm bằng adb)
1. Sau khi Lưu ở T4 → **báo mình "T5 đã lưu"** → mình kiểm file JSON + marker trong `.sdr`.
2. Bạn: **đóng sách → mở lại** → bôi đen đúng đoạn đó → Viết → Vẽ.
- **Kỳ vọng:** **nét cũ hiện lại** (nếu được, test cả khi xoay màn hình).

### T6 — Hủy
1. Vẽ **thêm 2 nét** → bấm **Hủy** → ConfirmBox "Thoát mà chưa lưu?" → **OK**.
2. Mở lại canvas.
- **Kỳ vọng:** nét cũ (T5) **giữ nguyên**; 2 nét mới **KHÔNG** vào file.

### T7 — Bút stylus (nếu Tab 8C có bút)
1. Trong canvas, chấm/nét bằng **bút**.
- **Kỳ vọng:** nét hiện → stylus OK.
- **Không thấy gì** → báo đúng chữ: *"T7: chưa nhận diện được bút"* —
  **KHÔNG phán đoán thêm**, mình sẽ hỏi lại trước khi đụng code.

### T8 — File hỏng (⚠️ mình chuẩn bị file hỏng bằng adb trước — sẽ báo khi xong)
1. Bạn mở canvas (đã có marker từ T5).
- **Kỳ vọng:** notification *"...không đọc được — giữ nguyên"*; file **không bị ghi đè**.
- Xong → báo mình → mình restore file.

### T9 — Orphan (mất marker)
1. Tap vào đoạn highlight → **Sửa ghi chú** → **xoá dòng** `[KHO-VE:...]` → Lưu.
2. Mở canvas lại.
- **Kỳ vọng:** notification *"N bản vẽ chưa gắn…"*; file JSON **vẫn còn** (mình kiểm).

### T10 — Persistence (⚠️ mình force-stop bằng adb)
1. Sau T5 → **báo mình** → mình force-stop app.
2. Bạn mở lại KOReader → vào sách → mở canvas.
- **Kỳ vọng:** note + marker + nét vẽ **đủ cả3** (file bền sau reload).

### T11 — Regression (mọi thứ khác vẫn vững)
Kiểm lần lượt, mỗi mục **đủ1 lần** là được:
- ▶ **Đọc TTS** (AI → ▶ Đọc) · **AI tóm tắt/Giải thích** · **✎ Ghi chú / Sổ tay** ·
  **Từ điển** bôi đen tra Anh–Việt · **VLC** tab Chức năng → Xem live ·
  **Âm thanh V2** tab Chức năng → Âm thanh (bật1 file, chỉnh âm lượng).
- **Kỳ vọng:** không đổi hành vi so với trước.

### T12 — id_mismatch (⚠️ mình chuẩn bị bằng adb — sẽ báo khi xong)
1. Bạn mở canvas.
- **Kỳ vọng:** notification *"định danh khác"*; **không mở** file; file giữ nguyên.

---

## 3. GHI CHÚ RIÊNG CHO BOOX TAB 8C

- **Bút stylus:** T7 là case quan trọng nhất trên máy này — nếu bút không ăn,
  ghi rõ cảm giác (chấm có phản hồi gì không? nét mảnh/đậm?).
- **E-ink refresh:** chờ 1–2s sau mỗi thao tác trước khi đánh giá (màn e-ink trễ).
- **Nếu app thoát/crash:** báo mình NGAY — mình giữ `keep.log` (log rotate 2MB×4,
  cần đọc sớm trước khi trôi).

## 4. SAU KHI TEST XONG (mình làm)

- Đọc `keep.log` chẩn đoán mọi lỗi bạn báo · ghi mục `## [V3.4]` vào `ADB-TEST.md` ·
  sửa code (nếu có) → chạy gate 6 verify → chỉ sang **M4 build APK** khi bạn đồng ý.
