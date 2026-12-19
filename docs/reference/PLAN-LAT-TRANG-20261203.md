# Kế hoạch SƠ BỘ — Hiệu ứng lật trang kiểu sách thật (toggle Play > Thêm > Lật trang, mặc định TẮT)

> Ngày: 2026-12-03 · Khảo sát khả thi + kế hoạch sơ bộ, chưa code.
> Đọc cùng: `deploy/plugins/tts.koplugin/main.lua` (panel Play, tick `GotoPage`) ·
> `koreader/frontend/apps/reader/modules/readerpaging.lua` (flipping = chế độ lướt, KHÔNG phải animation) ·
> `koreader/frontend/ui/uimanager.lua:222` (kiểu refresh `"fast"`, `"a2"`).

## 1. Mục tiêu

- Khi sang trang (trước mắt: TTS tự lật trang lúc đọc), thay cú nhảy trang tức thì bằng
  **hiệu ứng lật sách thật**: mép phải cuốn sang trái, lộ trang mới + bóng gáy + mặt sau trang.
- Công tắc: panel Play (TTS) → hàng **"Thêm…"** (mới, vì panel hiện chưa có) → **"Lật trang: Tắt/Bật"**.
  Mặc định **TẮT**. Setting `tts_pageflip` (false).

## 2. Kết quả khảo sát khả thi (bằng chứng code)

- **KOReader KHÔNG có sẵn animation lật trang.** `readerflipping.lua` + `page_flipping_mode`
  (`readerpaging.lua:38,215-234`) là chế độ *giữ nút để lướt nhanh qua nhiều trang* (chỉ hiện icon
  `book.opened`), không vẽ frame trung gian nào.
- **Hạ tầng refresh đủ để spike:** `UIManager:setDirty` hỗ trợ `"fast"`, `"a2"`, `"partial"`, `"ui"`,
  `"flashui"` (`uimanager.lua:222,285`). E-ink Android (`android.isEink()`,
  `device/android/device.lua:82`) do hệ thống điều waveform — hint `fast/a2` là best-effort,
  phải đo thật trên Tab8C.
- **Điểm móc TTS đã rõ:** tick đọc hết trang → `GotoPage` (`main.lua:694-706`), grace đồng bộ
  `AUTO_WINDOW_S=10s` — animation ~1s nằm gọn trong grace, không phá `sync_page`.
- **Panel Play hiện không có hàng "Thêm…"** (rows: đọc/ngôn ngữ/âm lượng/giọng/tốc độ/backend/đóng,
  `main.lua:1040-1093`) → phải thêm hàng mới + submenu `ButtonDialog` (chừa chỗ cho mục sau).

## 3. Thiết kế (sơ bộ, chốt sau spike P0)

1. Chụp trang cũ: copy `Screen.bb` vùng view.
2. Render trang mới offscreen: `BlitBuffer` tạm + `view:paintTo(newBB)` (spike xác nhận signature).
3. Vẽ N frame trung gian (8–12): mép cuốn quét phải→trái, lát cắt trang mới + mặt sau xám + bóng gáy;
   mỗi frame `setDirty(nil, "fast"/"a2", region)` nối tiếp bằng `scheduleIn` (không block tick TTS).
4. Chốt: render thường + 1 refresh `"partial"`/`"ui"` xóa bóng ma.
- **Phân luồng thiết bị:** LCD (A54) full frame mượt · e-ink nhanh (Tab8C/Boox) giảm frame + A2 ·
  e-ink chậm/yếu (Moaan) fallback nhảy tức thì (giữ toggle nhưng no-op + log).
- **EPUB rolling:** tài liệu cuộn liên tục, curl không có nghĩa → fallback instant (ghi rõ trong UI nếu cần).

## 4. Bước làm

- P0 spike: `paintTo` offscreen + 1 frame curl tĩnh + refresh `fast` trên Tab8C → screenshot,
  đo thời gian frame, mức bóng ma. Không đạt → dừng, giữ nhảy tức thì.
- P1: trình phát frame (chuỗi `scheduleIn`), bóng/mặt sau, refresh chốt xóa ghosting.
- P2: móc vào lượt sang trang của TTS sau setting `tts_pageflip`; thêm hàng "Thêm…" + submenu.
- P3: gating thiết bị + fallback rolling; quyết có mở cho lật trang tay không (đề xuất: có,
  chung 1 hook, vì code vẽ frame dùng lại được).
- P4: gate + test máy (A54 mượt / Tab8C chấp nhận được / Moaan fallback đúng).

## 5. Rủi ro

- PDF render trang mới chậm → trễ frame đầu (cân nhắc prefetch; không render trong lúc animation).
- Vượt ngân sách ~1.5s/animation trên máy yếu → ANR/cảm giác treo → device gate là bắt buộc.
- Ghosting e-ink, night mode/dither, RTL mirror — kiểm bằng screenshot, không đoán.
- Đụng grace đồng bộ trang TTS: animation chạy async, không được để `doc_page` kẹt ngoài grace 10s.
- Sửa panel Play = file trong bundle → bump marker cả 2 nhánh + `verify-lite` cùng lúc.

## 6. Verify dự kiến

- Host: toán geometry curl (không phụ thuộc máy), parser setting default false, fallback rolling.
- Máy: bật/tắt đúng, TTS đọc sang trang có flip, tắt = hành vi cũ 100%, logcat `Patching failed=0`.
