# KẾ HOẠCH — TTS SYSTEM + PIPER ĐỌC TRƠN TRUYỆT (2026-11-19)

> **Nguồn:** `HANDOVER-TTS-AUDIT.md` (audit 2026-11-19) + khảo sát lại code + mô phỏng
> host. **Phạm vi đợt này:** sửa code + verify host — **KHÔNG build/sign APK**.
> **Quyết định của chủ dự án:** (1) system fail liên tiếp → **TỰ CHUYỂN PIPER LUÔN**
> (kể cả khi đang chọn "Hệ thống máy"); Piper cũng hỏng → dừng + báo rõ.
> (2) Đổi âm lượng/tốc độ khi đang đọc: **CHẤP NHẬN TRỄ** (áp dần khi queue cạn),
> không cắt/đọc lại câu đang phát.

---

## 1. Kết quả kiểm tra audit (đối chiếu code thật)

| Mã | Kết luận | Bằng chứng |
|---|---|---|
| **H1** | ✅ ĐÚNG — job fail bị drop rồi resubmit **vô hạn** | `tts_sm.lua:204-206,247-251` không đếm fail |
| **H2** | ✅ ĐÚNG — không có circuit breaker; `should_fallback` chỉ đúng khi `backend=="auto"` | `main.lua:319` |
| **N1** | ✅ ĐÚNG — volume/speed chỉ áp cho speak KẾ TIẾP; câu đã queue giữ setting cũ | `tts_android.lua:540-565` |
| **N4** | ❌ Audit suy luận sai — câu hiện tại luôn là câu kế trong queue engine (queue-wait ≈ 0), công thức `stuck_limit` ổn | code + mô phỏng |
| **N5** | ✅ ĐÚNG và **RỘNG HƠN** audit — prequeue ban đầu + rolling đều hụt | mô phỏng dưới |
| **N6** | ✅ AN TOÀN — Piper xoá `job_*.wav` khi open; SM resubmit cùng chunk | `tts_piper.lua:196` |
| N7–N10 | ⏸ HOÃN — low priority / hành vi cố ý (session) | — |
| **§4.1** | ✅ ĐÚNG — default `tts_text.chunk` = 220 nhưng production luôn truyền `CHUNK_CHARS=440` | `main.lua:124`, `tts_text.lua:22` |

## 2. Lỗi MỚI phát hiện (ngoài audit) — có bằng chứng mô phỏng

1. **`_prequeue_after` dừng ở câu ĐÃ spoken** (`tts_android.lua:420-433`):
   cứ ~6 câu lại hụt 1 câu không prequeue → đúng chu kỳ gap.
   Mô phỏng `/tmp/opencode/sim_prequeue20.lua`: `ahead at play: 0,0,3,2,1,0,0,3,2,1,0…`
   Bản sửa (skip spoken, chỉ break khi thiếu job/lỗi): `ahead` ổn định **3**.
2. **Submit ban đầu chỉ 1 câu** (`SM:start`, `user_goto`, resubmit, page+ keep rỗng):
   `_submit_range(chunk, chunk)` → gap đầu trang.
3. **Utterance error trên câu đã pre-queue → đọc LỆCH THỨ TỰ**:
   SM drop câu lỗi rồi resubmit ra CUỐI queue (sau các câu đã speak sẵn).
   Mô phỏng `/tmp/opencode/sim_asyncerr.lua`: `… p1-c5 p1-c6 p1-c7 p1-c8 p1-c5 p1-c9 …`
   → Fix: khi gặp lỗi thật (không phải stale) phải `cancel_all` + resubmit đúng câu.
4. **`sync_page` coi `doc_page == nil` là "cùng trang"** → xoá auto/pending → có thể
   đọc lại trang cũ khi màn hình chưa đọc được trang.
5. **`Sys:close` leak global ref `volume_bundle`**; `cancel_all/set_volume/set_speed`
   không guard backend đã đóng.
6. **`open_backend` tái dùng backend system đã chết** dù `prefer_piper=true`;
   `prefer_piper` không được reset khi người dùng chọn lại backend.
7. **Piper `jobs` tăng vô hạn** khi đọc sách dài (pump quét O(n)/tick).

## 3. Thay đổi cụ thể

### 3.1 `deploy/plugins/tts.koplugin/tts_sm.lua`
- Thêm `fail_streak`, `fail_limit` (mặc định **5**), `tripped`.
- `_note_fail()`: tăng streak; đủ ngưỡng → `tripped=true` và tick trả event **`"trip"`**.
- `reset_fail()`: xoá streak/tripped (main gọi sau fallback thành công).
- Lỗi thật (status `failed`/`skipped`, `play` trả `"error"`) → `_invalidate()` (dọn
  queue lệch thứ tự) + đếm fail. Stale (`false`) vẫn chỉ drop như cũ.
- `play` thành công → reset streak.
- `start` / `user_goto` / resubmit / page+ keep rỗng → submit **cả cửa sổ prefetch**.
- `_invalidate` pcall `cancel_all` (backend đã đóng không làm chết tick).
- Reset streak ở `start`/`resume`/`user_goto`/`stop`.

### 3.2 `deploy/plugins/tts.koplugin/tts_android.lua`
- `_prequeue_after`: **skip câu đã spoken, tiếp tục**; break khi thiếu job / job lỗi;
  speak fail → đánh dấu `err` + break (SM sẽ invalidate thay vì bỏ sót câu).
- `prefetch_queue`: speak fail → đánh dấu `err`.
- `play`: `j.err` → `"error"`; speak fail → `j.err=true` + `"error"`;
  cooldown **0.2s** sau `cancel_all` → `"wait"`.
- `cancel_all`: guard `self.tts`; reset `err`; ghi mốc cooldown.
- `status`/`_speak_one`/`set_volume`/`set_speed`: guard backend đã đóng.
- `close`: `DeleteGlobalRef(volume_bundle)` + nil (hết leak).

### 3.3 `deploy/plugins/tts.koplugin/tts_piper.lua`
- `play`: worker fail (`st==2`) → `"error"`; player create/play fail → `"error"`.
- Dọn job đã phát xong trong `play` (path nil + không player + không phải current)
  → `jobs` không tăng vô hạn.
- `cancel_all`: guard `worker` nil (close trước cancel không crash).
- Ghi chú hành vi trễ setting (volume áp player ngay; speed áp submit kế tiếp).

### 3.4 `deploy/plugins/tts.koplugin/main.lua`
- `should_fallback`: **bỏ điều kiện `backend=="auto"`** — system hỏng là tự chuyển Piper.
- Tick: xử lý `ev=="trip"` / `sm.tripped` → fallback Piper (giữ event `page+` nếu có);
  fallback fail → dừng + báo rõ. Piper trip → dừng + báo model.
- `sync_page`: `doc_page == nil` → `return` (không xoá auto/pending).
- `open_backend`: `prefer_piper` + backend system đang mở → đóng, mở Piper;
  pcall `set_volume`/`set_speed`; setting `system` + `prefer_piper` → thử Piper trước.
- `showBackendMenu`: chọn backend tường minh → `prefer_piper=false` (người dùng chủ động
  đổi thì tôn trọng, thử lại từ đầu).

### 3.5 `deploy/plugins/tts.koplugin/tts_text.lua`
- Default `max_chars` **220 → 440** (khớp `CHUNK_CHARS` production; hết dead-default).

## 4. Test plan (verify-tts.lua)
- **T1**: default 440 + source-check khớp `CHUNK_CHARS=440`.
- **T3**: start submit đủ cửa sổ; breaker 3 lỗi → `trip`; `reset_fail`; async error
  trên câu pre-queue → invalidate + phát lại đúng thứ tự.
- **T4**: prequeue skip spoken (speak tới câu 8); speak fail → `"error"` + `err`;
  cooldown 0.2s; `close` giải phóng `volume_bundle` (DeleteGlobalRef).
- **T5**: worker fail → `"error"`.
- **T8**: `doc_page=nil` giữ auto/pending.
- **T12/T13**: cập nhật kỳ vọng — chọn "Hệ thống máy" **vẫn** tự chuyển Piper.

## 5. Gate (bắt buộc chạy trước khi báo xong)
```bash
docker run --rm -v "$PWD":/repo -v "$PWD/deploy":/w -v /tmp/opencode:/t -w /w \
  -e KO_STAGE=/repo/koreader/platform/android/deploy-bundle alpine:latest sh -c \
  'set -o pipefail; apk add --no-cache lua5.1 lua5.1-lpeg >/dev/null && luac5.1 -p patches/*.lua settings.reader.lua settings/*.lua plugins/my_ai.koplugin/*.lua plugins/my_ai.koplugin/settings.lua.example plugins/vlcplayer.koplugin/*.lua plugins/ambientsound.koplugin/*.lua plugins/tts.koplugin/*.lua plugins/writenote.koplugin/*.lua && echo V1_SYNTAX_OK \
   && lua5.1 /w/verify/verify-my-ai.lua | tail -1 \
   && lua5.1 /w/verify/verify-vlcplayer.lua | tail -1 \
   && lua5.1 /w/verify/verify-v1defaults.lua | tail -1 \
   && lua5.1 /w/verify/verify-ambientsound.lua | tail -1 \
   && lua5.1 /w/verify/verify-tts.lua | tail -1 \
   && lua5.1 /w/verify/verify-writenote.lua | tail -1 \
   && lua5.1 /w/verify/verify-lite.lua | tail -3'
echo "exit=$?"
```
Kỳ vọng: `V1_SYNTAX_OK` + 6 × `*_VERIFY_OK` + `exit=0`; TTS tăng từ 286 lên ≥ 305 check.

## 6. Không làm trong đợt này
- Không build/sign APK (bản bàn giao hiện hành vẫn là `KhoSach-V3.3.23-screenon-20261119.apk`).
- Không đổi model/voice/tham số synth.
- Không sửa `.env`, secret, `data/`.
