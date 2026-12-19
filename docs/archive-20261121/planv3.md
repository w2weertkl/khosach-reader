# PLAN V3 — TTS kết hợp Âm thanh trí tuệ (KOReader)

> Viết 2026-11-11, kế thừa V2 (xong, test máy PASS). Đọc file này + `AGENTS.md` + `STATE.md`
> là ĐỦ — không cần đọc lại `planv2.md` (chỉ xem khi cần chi tiết chứng minh/bảng test).

## MỤC TIÊU
- TTS đọc sách (đoạn/trang được chọn) chạy **đồng thời** với Âm thanh trí tuệ
  (vd: giọng đọc + nền mưa), điều khiển từ tab "Chức năng".
- Giữ nguyên triết lý V2: offline-first, tái sử dụng hạ tầng, **không phá V1/V2**,
  mọi lỗi phải pcall → thông báo, KHÔNG crash app.

## NỀN TẢNG KẾ THỪA (đừng xây lại)
- Plugin: `deploy/plugins/ambientsound.koplugin/` — `jniplayer.lua` (JNI MediaPlayer),
  `main.lua` (state/mixer/timer/preset/credits/discovery + hook `pluginshare` khi VLC mở
  video + hook `UIManager:quit` dừng audio).
- Âm thanh: `deploy/data/ambient/*.ogg` (5 bản thu thật CC0/CC-BY Commons, loop crossfade,
  loudnorm -16) + `CREDITS.md` (stage vào APK). Đổi bản thu = bỏ file cùng tên, không sửa code.
- Tools: `fetch-ambient.py` (tải Commons, lọc licence) · `process-ambient.sh/py` (pipeline
  gia công + gate đo) · `gen-ambient.py` (fallback procedural).
- Flow: Verify/build/V-PACK theo `AGENTS.md` (build PHẢI từ `koreader/`); verify-ambientsound
  98 case (fake JNIEnv 2 tầng — xem AGENTS pitfalls).

## ĐIỂM CHẠT CHO V3 (kết luận khảo sát sẽ là file này, cập nhật tại chỗ)
1. **Khảo sát trước**: KOReader core đã có TTS chưa? (grep `frontend` TTS/speak) — nếu có
   → tái sử dụng, cắm hook cùng luồng với ambient. Plan V1 từng ghi "xung đột TTS" → có thể
   sẵn feature, kiểm kỹ trước khi viết mới.
2. Nếu chưa có: `android.speech.tts.TextToSpeech` tạo/lifecycle **từ Lua qua JNI** (mô-tuýp
   như `jniplayer.lua` — nhớ pattern `env[0].Field(env,…)`, globalref, ExceptionCheck).
   Chỉ dùng đến Kotlin/Service khi chứng minh JNI không đủ (cần build lại APK → tránh).
3. Quido audio: TTS (stream khác) + ambient (STREAM_MUSIC) chạy song song được → kiểm
   `dumpsys audio` giống V2; volume riêng cho TTS; hook: TTS start/stop ↔ panel hiển thị.
4. UI: nút TTS trong panel Âm thanh hoặc menu riêng + trạng thái đọc (đang đọc/dừng) —
   giữ giao diện e-ink, tối giản (mô-tả panel V2 làm mẫu).
5. Verify V3 mới TRƯỚC khi bàn giao (pattern: stub gọi mọi hàm UI + đọc lại file vừa ghi).

## LỖI V2 — ĐỌC TRƯỚC KHI SỬA (chi tiết: AGENTS.md mục pitfalls)
| # | Lỗi | Ngành |
|---|---|---|
| 1 | `lfs.dir` trả **(iterator, dir_obj)** — generic for cần cả 2 | Lua/lfs |
| 2 | JNI member phải `env[0].Field(env,…)` (2 deref) — fake verify 2 tầng | JNI |
| 3 | `for _, x` cùng scope `_()` → shadow gettext → dùng `_i` | Lua |
| 4 | Serializer `},,` → verify phải **dofile file vừa ghi** | preset/file |
| 5 | `crashReport()` tự `logcat -c` → lỗi thật bắt bằng nền `logcat -f /sdcard/keep.log` | debug |
| 6 | Build PHẢI từ `koreader/` (sai → `No rule to make target 'update'`) | build |
| 7 | Lua 5.1: `"str":format()` phải `("str"):format()` · patterns không có `\|` · verify host ≠ máy thật (bug1-4 đều host lọt) | Lua |

## BÀN GIAO V2 (đã làm)
- APK: `deploy/apk/koreader-android-arm64-V1.3.4-real-20261111.apk` (md5 e1271472…) =
  `sftp:/home/admin/backup/koreader/` · marker `V1.3.4-real-20261111` · cài chạy sạch
  SM-A546E · battery PASS (bảng: planv2.md GĐ3B).
- Còn nợ V2 (chờ user): nghe tai người5 file · hẹn giờ15' chờ thật · màn hình tắt
  (mất audio → **V3b: foreground service/keep-awake**, ghi luôn vào phạm vi này).
  → **ĐÓNG 2026-11-11:** user nghiệm thu PASS — **tắt màn hình vẫn phát** (SM-A546E,
  không cần service trên máy này — máy khác có thể khác, nếu fail → V3b service),
  hẹn giờ tắt OK, nghe5 file OK.

## GIAI ĐOẠN V3 (đề xuất)
1. Khảo sát TTS sẵn (core KOReader) + JNI TextToSpeech khả thi → cập nhật mục "Điểm chốt".
2. Prototype: TTS đọc1 đoạn ngắn + ambient nền (2 nguồn cùng lúc) — test `dumpsys audio`.
3. Tích hợp UI (panel/menu) + hook start/stop + state hiển thị.
4. Verify V3 + test máy theo battery V2 (mô-tả: planv2 GĐ3B) → APK V1.4/V2.0.
