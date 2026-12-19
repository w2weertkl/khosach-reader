# HANDOVER — DEBUG TTS GIỌNG NAM/NỮ (ANR khi đổi giọng) — ✅ ĐÃ ĐÓNG

> 2026-11-17 · Phiên 32 · **TRẠNG THÁI: ĐÓNG TRỌN** — test máy xong (admin: "đã test ok"),
> 3 giọng (Minh Anh/Quang Huy/Thu Hà — giảm 5→3 duyệt), gate `GATE_EXIT=0`,
> **APK `KhoSach-V3.3.9-voice3-ai-20261117.apk` đã xuất** (V-PACK PASS, SFTP khớp,
> CHƯA cài — chờ admin). Đọc ghi chú cuối file (§9) trước khi đụng lại TTS.
> Tài liệu đầy đủ: `STATE.md` header **(32)** · `ADB-TEST.md` **`## [V3.11]`** ·
> plan `/home/ad/.opencode/plan/koreader-tts-giong-nam.md` + `koreader-tts-giong-nu.md`
> (cần AMENDMENT live-sid + 3 giọng — xem §9).

## 1. TÓM TẮT TÌNH TRẠNG

- **Giọng nam TTS: CHỦ DỰ ÁN ĐÃ TEST OK** (Piper csa sid=2 "Quang Huy", đọc/trang bình thường).
- **Menu chọn 5 giọng trong panel TTS: ĐÃ CODE + PUSH** (hàng "Giọng:" dưới Ngôn ngữ, chỉ khi lang=vi).
- **BUG admin báo: "bấm menu TTS → mở Piper giọng nam chạy → chuyển giọng nữ gây lỗi" +
  "2-3 lần không phản hồi, máy báo close app/wait" = ANR thật** — root cause ĐÃ CHỐT (§2).
- **FIX ANTI-ANR ĐÃ PUSH + XÁC NHẬN TRÊN MÁY (11:33–11:34, log thật):**
  - `tts: backend ready in 0s kind=piper` — **reopen = 0s** (trước: 5–6s) → backend GIỮ SỐNG, reuse.
  - `tts: voice → sid=3 (live, không reload)` — **đổi giọng LIVE chạy thật**, không `ffi.load` lại,
    không ANR · audio MediaPlayer=1 (có tiếng) · `reading start backend=piper` page=30 ·
    **0 ANR từ 11:03** · PID 7449 alive.
- **CÒN LẠI:** test đầy đủ K1–K3 (chọn đủ 5 giọng, ẩn hàng Giọng khi lang=en, đóng sách →
  `CloseDocument`) · gate cuối · tài liệu (STATE 32 · ADB-TEST V3.11 · HANDOVER-TTS §3a) · SFTP ·
  APK chờ duyệt.

## 2. ROOT CAUSE (đã chốt bằng bằng chứng, KHÔNG cần điều tra lại)

**`SherpaOnnxCreateOfflineTts` (model Piper 77MB) block main thread 5–6s. Tap trong lúc chờ =
ANR `Input dispatching timed out … Waited 5001ms`.**

Bằng chứng (keep.log — đã xoay, còn trong `/sdcard/keep.log.3` lúc viết file này):
- ANR #1 `09:57:09` PID 29804: `09:57:02.510 tts: voice → sid=3` (code CŨ: đổi giọng =
  `close_backend()` + reopen) → `04.114 ffi.load` → **`09.57:09.884 tts_piper: ready … sid=3`
  = block 5.7s** → `am_anr @09:57:09.217` đúng cửa sổ. CPU chỉ 5.3% = blocked (không phải compute).
- ANR #2 `09:57:51` PID 30221 (app restart): `backend ready in 6s` (mở backend lần đầu sau restart)
  + KOReader im lặng 43→51s → event không xử lý → timeout.
- **3 ANR `10:53–10:54` PID 6870 = test của admin trên BẢN CŨ** (trước khi push fix).
- **Từ 11:03 (PID 7449, code fix) → 0 ANR** (kiểm bằng `awk '$2>="11:03"'`).

Cũng trong nguồn: code cũ `stop_reading()` LUÔN `close_backend()` → **mỗi lần bấm Đọc = reopen
6s** · `reading end` cũng close. Đó là lý do bug lặp "2-3 lần".

## 3. FIX ĐÃ CODE + PUSH (backup `.bak-20261117` cho cả 3 file)

| File | Thay đổi anti-ANR |
|---|---|
| `deploy/plugins/tts.koplugin/main.lua` | ① `showVoiceMenu`: **đổi giọng LIVE** — `be.sid = sid` (sid per-job qua `submit_ex`), **KHÔNG `stop_reading`/`close_backend`** → log `tts: voice → sid=N (live, không reload)`. ② `stop_reading`: **KHÔNG close backend** (reuse). ③ `reading end`: **KHÔNG close backend**. ④ **MỚI** `TtsPlugin:onCloseDocument()` → `close_backend()` khi đóng sách (event `CloseDocument` propagate từ ReaderUI — `registerModule` = `table.insert(self, plugin)`). |
| `deploy/plugins/tts.koplugin/tts_piper.lua` | `self.speakers = paths.speakers` (main phân biệt đa/đơn giọng) · clamp `cfg.sid` 0..4 chỉ khi `paths.speakers` (model csa `speakers=5`, fallback vai1000/en/zh sid=0). |
| `deploy/verify/verify-tts.lua` | +11 check (T5b/T5c/T5d) → **245 PASS, 0 fail**. Regex anti-ANR: đọc vùng hàm `stop_reading`/`if ev == "end"` ra check không chứa `close_backend()` — **bẫy: `\nelseif` phải là `\n%s*elseif`** (dòng indent). |

**Gate host đã chạy thật (exit thật):** `V1_SYNTAX_OK` + 6 verify `*_OK` · **`GATE_EXIT=0`** ·
verify-tts **245/0**. Baseline diff = file sửa + `.bak` (giải thích được).

**Push:** md5 host==máy `main=83a4faab…` · `tts_piper=ff8f2b72…` (đã verify sau push).

## 4. FILE ĐÃ SỬA TRONG PHIÊN (tất cả có backup)

- `tts_piper.lua` · `main.lua` · `verify-tts.lua` — backup `.bak-20261117`.
- Model `deploy/data/tts/vi/vi_VN-csa-voice-piper-v3-medium.onnx` (77MB, **ĐÃ NHÚNG METADATA
  SHERPA** — xem §6) + `.onnx.json` + `tokens-csa.txt` (161 dòng).
- `CREDITS.md` (attribution MIT CakeByVPBank) · `fetch-tts.py` (idempotent, tự sinh tokens).
- Plan: `/home/ad/.opencode/plan/koreader-tts-giong-nam.md` · `koreader-tts-giong-nu.md`.

## 5. VỊ TRÍ DỪNG — TEST MÁY CHƯA XONG (làm tiếp đây)

**Đã xác nhận trên máy (PID 7449, code fix) — CẬP NHẬT 11:34 (log thật):**
- Boot sạch `PatchingFailed=0` · **0 ANR từ 11:03** · app respond.
- Menu TTS mở được (`tts: menu callback fired` + `showPanel enter` — (300,785)).
- **Panel MỚI có hàng "Giọng: Quang Huy (nam)"** (OCR xác nhận — layout dịch tọa độ!).
- Đọc chạy: `reading start page=28 backend=system` (11:29) → **đã fallback/ chuyển sang Piper**:
  - `11:33:53 backend ready in 0s kind=piper` — **REUSE 0s (trước 5–6s) = fix "giữ backend" PASS**;
  - `11:34:06 tts: voice → sid=3 (live, không reload)` — **fix "đổi giọng live" PASS** (không
    `ffi.load` lại, không ANR);
  - `11:34:08 backend ready in 0s` + `reading start page=30 backend=piper` · audio=1 MediaPlayer
    (có tiếng thật) · job synth 80→87 liên tục.

**VIỆC CÒN LÀI (thứ tự):**
1. ~~Kiểm fallback~~ **XONG** — piper đang chạy (xem trên).
2. **Test đủ 5 giọng:** hàng "Giọng:" → lần lượt sid 0..4 → mỗi lần mong đợi log
   `tts: voice → sid=N (live, không reload)` + KHÔNG `ffi.load` + KHÔNG ANR + câu tiếp đổi giọng
   (nghe thật = admin). Kiểm cả: **đang đọc mà đổi giọng → vẫn chạy** (sid áp cho câu submit kế).
3. Test đọc trang tiếp (backend GIỮ SỐNG — `backend ready in 0s`).
4. Đóng sách → mong đợi log `tts: CloseDocument — đóng backend`.
5. lang=en → hàng "Giọng:" phải **ẨN** (screenshot/OCR 1 lần, không làm bằng chứng chính).

**Tọa độ panel MỚI (Tab8C 1404×1872, từ OCR ảnh aw6 — TỌA ĐỘ CŨ TRONG ADB-TEST ĐÃ HẾT HẠN):**
- title status 2 dòng y≈606/681 · **▶ Đọc trang hiện tại: (300,827)** ·
  Ngôn ngữ/Âm lượng y≈903 · **Giọng: (490,1042)** · Tốc độ y≈1125 · Backend/Đóng y≈1235.
- Mở menu: tap giữa (702,936) → ☰ (1130,65) → mục TTS **(300,785)** (`menu callback fired`).

**Bẫy đã gặp phiên này (ngoài bài học ADB-TEST):**
- **(150,900) KHÔNG còn là nút Đọc** — giờ trúng hàng "Ngôn ngữ" → mở dialog ngôn ngữ (đã lạc
  2 lần — tưởng `start_reading` fail, thực ra CHƯA bấm Đọc). Panel thêm hàng → layout dịch.
- `am start` "Error type 3" + `pidof` rỗng = **package disable (`enabled=3`)** →
  `pm enable org.koreader.launcher` (gặp lần thứ 3 trong ngày — xem ADB-TEST V3.5 mục7).
- keep.log xoay nhanh → ANR 09:57 từ `/sdcard/keep.log.3`; grep PHẢI thử cả 4 file.
- Ảnh Tab8C stale liên tục (aw6 = dialog cũ còn hiển thị dù đã keyevent 4) → **tin log**.
- InfoMessage lỗi của `start_reading` **KHÔNG log** → nếu thấy "không có dòng tts" mà app
  respond → nghi fail sớm (make_source/first_text) HOẶC (như lần này) **tap sai nút**.

## 6. BUG METADATA SHERPA (ĐÃ FIX — đừng tái phạm)

Model Piper xuất từ piper chuẩn (CakeByVPBank) **KHÔNG có embedded metadata sherpa**
(`sample_rate/n_speakers/language/comment…`) → macro `SHERPA_ONNX_READ_META_DATA` (**bắt buộc,
không default**) → `SHERPA_ONNX_EXIT(-1)` = **`exit(-1)` giết app (255, KHÔNG tombstone,
log chỉ có 1 dòng warning `'sample_rate' does not exist in the metadata`)**.
- **Fix:** nhúng 7 key bằng onnx lib (venv `/tmp/opencode/onnxenv` — tmp có thể bị xoá, cài lại
  `python3 -m venv … && pip install onnx`): `model_type=vits · comment=piper · language=Vietnamese
  · voice=vi · has_espeak=1 · n_speakers=5 · sample_rate=22050`.
  `comment` **PHẢI chứa "piper"** → sherpa đi `RunVitsPiperOrCoqui` (xử lý input `sid` #3).
- Model cũ `vais1000` có đủ key này (so sánh bằng chứng) — đừng "fix" nó.
- Bổ sung CREDITS/fetch-tts: nếu tải lại model từ HF phải nhúng metadata lại.

## 7. CÒN LẠI SAU KHI TEST XONG (chưa làm)

1. **Gate cuối:** 6 verify pipefail (kỳ vọng 245/0 + `GATE_EXIT=0`) + baseline diff.
2. **Tài liệu:** `STATE.md` header **phiên 32** · `ADB-TEST.md` **`## [V3.11]`** (metadata sherpa
   → exit(-1) · **ANR đổi giọng — block 5-6s, symptom "close app/wait", chống bằng live-sid +
   giữ backend** · **tọa độ panel TTS mới (hàng Giọng)** · package disable lần 3 ·
   `stop_reading` regex `\n%s*elseif`) · `HANDOVER-TTS-BOOX.md` §3a (Phương án B đã làm —
   5 giọng Cake, nam OK; C NeoReader vẫn treo) · nhật ký dự án 1 dòng.
3. **SFTP backup:** `docker cp … sftp:/home/admin/backup/koreader/` + sha256 host↔sftp:
   model csa 77MB · 3 file sửa · 2 plan · 3 tài liệu.
4. **APK: CHỜ admin duyệt** (Q1 đã chốt (c) = chưa build). Khi build: model csa +77MB →
   APK ~350MB (giữ cả 2 model) — `stage-apk.sh` → build → `sign-apk.sh CN=Kho Sach` → V-PACK.
   Version bump bằng **gạch nối** (ADB-TEST V3.9 mục4 — `_q3` crash regex platform).

## 8. QUY TẮC PHIÊN NÀY

- Đọc `ADB-TEST.md` TRƯỚC khi test · tin LOG + OCR, không tin ảnh Tab8C.
- Ranh giới: >2 vòng điều hướng sai → dừng hỏi admin. 1 nghi phạm → 1 fix → 1 file → gate → push.
- Không đụng `.so`/shim (**source `ttsworker.c` MẤT** — `/tmp/opencode/tts-spike/` đã bị xoá;
  sid đã có sẵn trong ABI `tts_worker_submit_ex`) · không build APK khi chưa duyệt.
- Model cũ `vai1000` GIỮ LÀM FALLBACK (rule: không xóa dữ liệu model).

## 9. GHI CHÚ ĐÓNG PHIÊN (2026-11-17 — gì đã thay đổi so với §5)

- **Test máy ĐỦ (§5 làm tiếp):** 3 giọng menu (ảnh) · đổi giọng GIỮA lúc đọc =
  `voice → sid=N (live)` không `reading start` mới + job wav liên tục (job_24→29) ·
  `page+ 27→28→29` · lang=en ẩn hàng Giọng + `ready lang=en sid=0` · về vi giữ giọng ·
  đóng sách `CloseDocument — đóng backend` (event propagate: user plugin đăng ký TRƯỚC
  builtin) · cold open ~5–6s · 0 ANR. Admin chốt: *"đã hỏi ngoài sách ok, about ok"*.
- **Giới hạn admin CHẤP NHẬN (2026-11-17):** cold open block ~5–6s (không tap lúc mở lần
  đầu) · chế độ "Tự động" KHÔNG fallback sang Piper khi system im lặng.
- **Giảm 5→3 giọng (duyệt):** `VI_VOICE_SIDS = {1,2,3}` + `voice_sid()` chuẩn hóa setting
  cũ (0/4→2 ghi lại). Model csa giữ nguyên 5 speaker. Gate: TTS **254/0**.
- **2 plan cần AMENDMENT trước khi làm lại:** `koreader-tts-giong-nam.md` (§"showVoiceMenu
  → stop_reading + close_backend" = **LỖI THỜI**, giờ live-sid) · `koreader-tts-giong-nu.md`
  (§"cả 5 giọng" = **LỖI THỜI**, giờ 3).
- **APK:** `KhoSach-V3.3.9-voice3-ai-20261117.apk` — marker `V1.3.18-voice3-ai-20261117`,
  sha256 `13baa87e…95c84` (host=deploy/apk=sftp), **CHƯA CÀI** (cần admin).
- **Sổ tay ai-notes** (admin hỏi): `/sdcard/koreader/ai-notes/` chỉ tạo khi bấm
  "Thêm… → Sổ tay AI"; ✎ Ghi chú = highlight sách (.sdr) — 2 chỗ khác nhau.
