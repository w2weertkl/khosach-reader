# Kinh nghiệm TTS (koreader) — debug "ngừng 1–2s giữa chừng", RTF, audit

> Tách từ `AGENTS.md` ngày 2026-11-21 (giữ nguyên). Đọc khi: sửa `tts.koplugin`, thêm/bớt backend,
> hoặc nghe thấy TTS ngừng/lệch câu. Gate hiện tại: **TTS 316/0**.

- **Đo bằng log, đừng đoán:** thêm instrumentation TRƯỚC (`synth wait #N` + `gap=Xs`)
  → 1 lần test máy thật chốt ngay thủ phạm. Quy tắc đọc: **gap có `synth wait` = SYNTH TRỄ**
  (wait×0.3s ≈ thời lượng chờ); gap KHÔNG có wait = tick/prepare trễ → xử lý khác nhau.
- **RTF phải đo trên MÁY ĐÍCH:** Samsung≈0.21–0.38 nhưng **Hisense A5 ≈ 1.0–1.3**
  (job đầu synth ≥13.3s cho ~11s audio). Benchmark host/Samsung KHÔNG đại diện máy yếu.
  Dấu hiệu đặc trưng: gap **bị chặn** (1.5–5.4s, không tăng vô hạn) = RTF trung bình ≈1,
  thiếu ở mức vi mô → **buffer sâu + synth nhanh hơn** là 2 đòn đúng.
- **Fix đã PASS (A5 hết dừng):** `prefetch 5` + ONNX `num_threads 1→2` (2 dòng Lua).
  `num_threads` chỉ hiệu lực khi **engine tạo lại → bắt buộc tắt hẳn KOReader** khi test.
- **Dự phòng nếu tái phát:** A/B tắt `pump()` (prewarm có thể cạnh tranh CPU với worker)
  → **model int8** (21.6MB, RTF ↓~2×, APK 262→~170MB — Phase 4 của KEHOACH-V31-TTS cũ, đã archive).
- **Verify cứu nguy:** test contract chặt bắt bug của CHÍNH fix — kick bằng player prewarm
  thiếu `played=true` → `status()` trả "done" ngay → **bỏ sót chunk** (host bắt, suýt lọt máy).
- **AUDIT 2026-11-19 (phiên (39)) — 3 bẫy lớn đã fix, đừng tái phạm:**
  ① **Lỗi engine phải là "error", không phải `false`.** `false` = stale (drop, resubmit);
  nếu speak fail/utterance error cũng trả `false` → SM resubmit **vô hạn** (H1) và engine
  chết không bao giờ trip. Backend mới phải trả `"error"` → SM `_invalidate` + đếm
  `fail_streak` → đủ 5 → `"trip"` → main **tự chuyển Piper kể cả khi user chọn
  "Hệ thống máy"**; Piper cũng lỗi → dừng + báo (không còn backend dự phòng).
  ② **Utterance error trên câu ĐÃ pre-queue → phải `cancel_all` rồi resubmit đúng câu.**
  Chỉ drop 1 job thì các câu đã speak sẵn phía sau vẫn phát → **lệch thứ tự**
  (mô phỏng: `…c7 c8 c5 c9…`). `_prequeue_after` cũng phải **skip câu đã spoken, speak
  tiếp** — dừng ở câu spoken làm cứ ~6 câu hụt 1 câu prequeue.
  ③ **Submit phải đủ CẢ cửa sổ prefetch** ở `start`/`user_goto`/resubmit/page+ rỗng —
  submit 1 câu = gap ngay đầu trang; page+ keep rỗng còn phải `_notify_prefetch_queue`.
  Mô phỏng tích hợp (`/tmp/opencode/sim_newlogic.lua`, bơm lỗi) là gate phụ hữu ích:
  kỳ vọng `missing=0 extra=0 out_of_order=0`.
- **Đo giây:** `UIManager:getElapsedTimeSinceBoot()` trả **fts (µs×1e6)** — luôn `/1e6`;
  dùng nguyên làm giây = grace 3s thành 3µs (đã từng là bug rev.3: `stable 300996.0s` = 0.301s).
- **Quy tắc đóng gói (chốt 2026-11-12):** push chỉ để TEST — **bản xuất PHẢI đóng gói đầy đủ
  model (`data/tts/{vi,en,zh}` + espeak) trong APK**, máy mới cài là chạy, không push.

## Tài liệu liên quan

- `docs/reference/HANDOVER-TTS-AUDIT.md` — audit đầy đủ (H1/H2/N1/N5/N8 đã fix; N7/N9/N10 hoãn).
- `HANDOVER-TTS-BOOX.md` (gốc) — hướng "TTS kiểu NeoReader", **chưa làm**.
- `docs/archive-20261121/KEHOACH-TTS-SMOOTH-20261119.md` — kế hoạch đã thực thi (lịch sử).
