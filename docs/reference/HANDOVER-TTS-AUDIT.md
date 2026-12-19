# AUDIT LOGIC TTS (system + Piper) — 2026-11-19 — CHO AGENT KIỂM TRA THÊM

> **Mục đích:** admin yêu cầu soát kỹ thuật toàn bộ logic TTS trước khi test máy sâu —
> tìm lỗ hổng, điểm gây lỗi. File này = **báo cáo + bằng chứng + câu hỏi cho reviewer**.
> **TRẠNG THÁI 2026-11-19 (phiên (39)): ĐÃ XỬ LÝ** — xem **mục 8 "KẾT QUẢ XỬ LÝ AUDIT"**
> ở cuối file (H1/H2/N1/N5/N8/§4.1 fixed, N4 audit sai, N7/N9/N10 hoãn). Gate mới
> **TTS 311/0**, `GATE_EXIT=0`. Kế hoạch: `KEHOACH-TTS-SMOOTH-20261119.md`.
> **APK hiện hành:** `KhoSach-V3.3.23-screenon-20261119.apk` (marker `V1.3.23-screenon-20261119`)
> — **CHƯA chứa các fix audit** (mới verify host; muốn lên máy phải build APK mới).
> **Gate lúc audit:** `GATE_EXIT=0` (TTS **286/0** · V1DEFAULTS 24/0 · AMBIENT 99/0 ·
> 6 verify) · `V-PROTOTYPE 304/0` · verify-tts = `deploy/verify/verify-tts.lua` (286 check).
>
> **Đọc kèm:** `ADB-TEST.md` [V3.13]–[V3.16] (lịch sử fix gap) · `STATE.md` (33)–(38).
> **Không đụng gì khi audit** — chỉ đọc + chạy verify.

---

## 0. Tóm tắt kiến trúc (cho reviewer nhanh)

```
main.lua (1260 d)      — tick loop (scheduleIn 0.1s), fallback, sync_page, menu, watch
tts_sm.lua   (260 d)   — state machine: 1 job playing, prefetch (adaptive 5→10), gen, page+
tts_android  (600 d)   — backend "system": JNI TextToSpeech + TtsHelper listener
                          pre-queue 6 câu (PREQUEUE_MAX) + prefetch_queue(trang kế)
tts_piper    (500 d)   — backend "piper": worker async synth → wav → JNIPlayer MediaPlayer
                          pump prewarm ALL (cap 3/tick), true pause, gap log
tts_text     (200 d)   — chunk theo câu ≤440 ký tự (CHUNK_CHARS), page_text
TtsHelper.kt (90 d)    — UtteranceProgressListener → isDone/isError/markAllError (static)
```
- **system:** engine Android LÀM CHỦ queue (synth inside) — mình speak + poll onDone.
- **piper:** worker synth TRƯỚC (async) → mình start player chủ động.

---

## 1. LỖ HỔNG XÁC NHẬN (cần fix — xếp theo mức)

### H1 — Vòng lặp resubmit VÔ HẠN khi engine system từ chối speak + backend="system" tường minh · **MỨC: TRUNG BÌNH-CAO**

**Flow (bằng chứng code):**
1. `tts_android.lua` `_speak_one()` → `speak()` trả ≠0 (engine từ chối: lỗi binder,
   engine đang shutdown…) → `play()` trả **false**.
2. `tts_sm.lua` tick: `ok == false` → nhánh stale (dòng ~248): `submitted[k] = nil`,
   `stats.stale_blocked++` → **không dừng, không giới hạn**.
3. Tick kế: `e == nil` → `_submit_at` **resubmit → backend tạo ID MỚI** (`next_id++`).
4. `play(id_mới)` → fail lại → lặp **vô hạn** mỗi 0.1s.
5. **Bẫy kép:** silent-watch có đếm `fail_t` → sau `PLAY_FAIL_S=10s` → `w.stuck=true`,
   NHƯNG `should_fallback()` (main.lua:319) **chỉ trả true khi
   `cfg_get("backend")=="auto"`** → user chọn **"Hệ thống máy"** → **KHÔNG fallback,
   KHÔNG dừng, KHÔNG log warning nào** (watch chỉ log 1 lần khi set stuck — cần kiểm
   lại: `logger.warn "system speak() fail liên tục"` CÓ log 1 lần → reviewer xác nhận).
   → Hệ quả: CPU loop 0.1s, `jobs` map phình (mỗi vòng +1 id), đọc đứng yên.

**Test gap:** verify-tts KHÔNG có case `speak_ret ≠ 0` → `play` fail → vòng lặp.

**Gợi ý fix:** SM đếm `consecutive play-fail` cho CÙNG chunk — quá N (vd 5) →
`sm:stop()` + InfoMessage "TTS hệ thống không đọc được" (hoặc ép fallback Piper kể cả
khi backend="system" tường minh — HỎI admin chính sách). Thêm verify: speak fail →
không resubmit vô hạn.

---

### H2 — SM không có bất kỳ "circuit breaker" nào cho mọi path fail · **MỨC: TRUNG BÌNH**

- `tts_sm` mọi nhánh `failed`/`skipped`/`ok==false` → drop + resubmit — **không có
  counter, không cap** (`stats.stale_blocked` chỉ đếm, không chặn).
- Kết hợp H1 = mất an toàn khi backend lặp lỗi. Kể cả piper: `status=="failed"`
  (player `is_playing()` trả nil — released) → resubmit → synth lại → lặp nếu lỗi cấu
  trúc (ít xảy ra nhưng không có cap).
- **Đề xuất:** 1 counter duy nhất trong SM: quá N lần fail liên tiếp cho cùng page/chunk
  → stop + báo (dùng `stats` sẵn có).

---

## 2. ĐIỂM CHÚ Ý — ĐÃ TRACE, KẾT LUẬN AN TOÀN (reviewer KHÔNG cần điều tra lại, chỉ đọc)

| # | Đúng nghi? | Kết luận trace |
|---|---|---|
| E1 | Resubmit cùng gen tạo id mới song song job cũ → có thể lặp utterance? | **AN TOÀN:** drop cùng gen chỉ xảy ra khi `play` fail → job đó **chưa spoken** (không có utterance cũ trong queue); drop khác gen LUÔN đi kèm `gen++` + `cancel_all()` (stop engine + reset spoken + markAllError) |
| E2 | `prefetch_queue` (A3) speak utterance trước khi SM "biết" → mất/lặp chunk? | **AN TOÀN:** status = poll `onDone` thật của utterance đó — SM advance đúng audio thật. (`played[k]`/stats có thể "nói dối" 1 nhịp — chỉ thống kê, không hành vi) |
| E3 | `resume_reading()` sau pause có reschedule tick? | **CÓ** — `main.lua:825` `schedule_tick()` sau `sm:resume()` ✓ (tick bị return khi state≠reading là chủ đích) |
| E4 | Piper `play()` lại job đã `played` → phát lại từ đầu file? | **KHÔNG THỂ:** SM chỉ play job khi `playing==nil` và job chưa advance; status done → advance sang job mới; stale → id mới. `play()` lại chỉ xảy ra khi `playing` giữ job đó (poll chưa xong) — đã `played=true` → chỉ `start()` (player đang phát → no-op) |
| E5 | `markAllError` đổi mọi id → job done cũ bị "failed" oan? | **AN TOÀN:** sau `cancel_all` luôn có `gen++` → mọi job cũ bị SM drop theo gen, không poll lại |

---

## 3. ĐIỂM CHÚ Ý — CẦN REVIEWER SOI THÊM (chưa chắc bug, có lý do)

| # | Mức | Điểm | Bằng chứng |
|---|---|---|---|
| **N1** | **CAO (mới — do chunk 440 + pre-queue 6)** | **Đổi Âm lượng/Tốc độ giữa lúc queue dài → hiệu ứng TRỄ ~6 utterance:** `set_volume` bundle mới chỉ áp cho `speak()` KẾ TIẾP — 6 câu đã queue giữ volume/speed cũ. `setSpeechRate` Android cũng "áp cho utterance kế" (đã ghi comment) — với queue6 → trễ ~6 câu. Trước (queue4, chunk220) đã trễ, giờ **dài gấp ~3**. UX: admin đổi âm lượng → phải chờ ~1-2 phút mới nghe đổi. **Câu hỏi:** có chấp nhận? hay cần `stop()`+re-queue khi đổi settings (mất position)? |
| **N2** | CAO | **H1** (xem trên) — reviewer xác nhận lại `should_fallback` dòng319 + có log nào khi backend="system" fail không. |
| **N3** | TRUNG | **`jni_context` = Attach+Detach thread JVM MỖI CALL** — tick 0.1s × (system:1 call status +偶尔 speak) ≈ 10-30 attach/detach/giây. Mỗi cái ~0.1-1ms → jitter possible trên máy yếu. **Reviewer:** đo/ước lượng — nếu thật sự đáng kể → giữ thread attached (cache env, detach ở `close()`). (`tts_android.lua:44-64`, `jniplayer` cùng pattern) |
| **N4** | TRUNG | **stuck_limit với queue chờ:** `watch_system_backend` đo `dur = now − play_t` — job chính có thể phải CHỜ utterance trước trong queue (~20-30s với chunk440). `stuck_limit = max(25s, nominal×3)` — nominal(440 ký tự/17cps) ≈26s → lim≈78s. Chờ ≤1 utterance (~30s) < 78s → **sát nhưng OK**. Nếu pre-queue sâu hơn / câu dài → **false positive "system stuck" → fallback Piper oan**. Reviewer tính lại biên an toàn (nên lấy `nominal×3 + ước lượng queue chờ`). |
| **N5** | TRUNG | **Nhánh `keep` rỗng khi page+:** `tts_sm` page+ → `keep` job trang kế (prefetch trước đó) — nếu `keep` rỗng → `_submit_range(1,1)` **KHÔNG `_notify_prefetch_queue`** → system không pre-speak chunk1 trang mới → **delay 1 utterance đầu trang** (edge hiếm: chỉ khi prefetch trang kế không kịp submit). Reviewer: có nên notify cả nhánh này? |
| **N6** | TRUNG | **Chunk 440 × pre-queue 6 ≈ 2640 ký tự (~100-200s audio) trong engine queue** — `stop()` hủy được ✓ nhưng: utterance dài → nếu engine chết giữa utterance → mất nhiều text hơn (440 vs 220). `stuck_limit` nominal cũng lớn hơn (N4). Piper: wav ~2-4MB/chunk — disk `/sdcard/koreader/data/tts/` tạm — `os.remove` khi done ✓ nhưng nếu crash → wav tồn (dọn ở `cancel_all` + lần mở sau?). Reviewer: kiểm cleanup khi `open()` (wav cũ từ session trước có dọn không — `wav_dir` định nghĩa). |
| **N7** | THẤP | **`TtsHelper.progress` map chỉ `clear()` khi `create()`** — tích theo phiên (~1 key/utterance, ~50 byte) — không rò rỉ đáng kể nhưng `markAllError` không xóa key. Reviewer: có nên dọn key done sau poll? |
| **N8** | THẤP | **Piper `self.jobs[id]` entry không xóa** (chỉ `cancel_all` xóa) — sách5000 chunk ≈ 1MB. Thấp. |
| **N9** | THẤP | **`prefer_piper` = phiên (không persist)** — sau fallback1 lần, mọi lần "Đọc" sau ưu tiên piper cho đến khi thoát app. Chủ đích (comment) — reviewer xác nhận UX. |
| **N10** | THẤP | **Android `tts.stop()` không đồng bộ hẳn** — utterance speak ngay sau `cancel_all` (resume nhanh) có thể queue vào engine đang shutdown → mất utterance đầu. Pcall che phần JNI. Reviewer: có cần delay nhỏ sau stop? |

---

## 4. PHẦN CHƯA AUDIT ĐẦY ĐỦ (reviewer nên đọc nếu có thời gian)

1. **`tts_text.lua` — `safe_cut`/`chunk` edge**: đã có test T14 (14 check: UTF-8, zh
   boundary, fallback không space) nhưng **review logic nhánh fallback** (`max+80` cắt
   không mất text) — đặc biệt với `CHUNK_CHARS=440` (test vẫn truyền 220 → **test không
   cover default 440 mới!** — `T1` test `default max_chars = 220` của `tts_text.chunk`
   (module default) — **main truyền 440 tường minh → module default vẫn 220 → T1 KHÔNG
   phản ánh giá trị thật đang chạy** — reviewer: có nên đổi default theo hay test riêng
   440?).
2. **Menu/selector handlers** (`main.lua:960-1260`): đổi giọng live (sid), đổi backend
   khi ĐANG đọc (close/reopen?), `PS.tts` hooks, quit hook — chưa audit kỹ lần này.
3. **JNI layer chi tiết** (`jniplayer.lua` + `tts_android`): global ref lifecycle
   (tts.ref, helper.cls, volume_bundle — close đã release đủ?), `jvalue[2]` còn chỗ nào
   1-tham số đọc a[1] không (audit B1 đã kết luận an toàn — reviewer kiểm lại nếu nghi).
4. **`sync_page` 5 nhánh** (main:511-590): logic grace/retry/timeout phức tạp — có test
   Phase1c với clock giả nhưng reviewer nên đọc lại với tình huống **chunk to hơn (page+
   ít lần hơn)**.
5. **Cross-thread:** Piper worker (pthread) → Lua main poll `tts_worker_status` — ABI
   `tts_worker_submit_ex` (source shim MẤT — chỉ có binary). Không audit được source.

---

## 5. CÂU HỎI CỤ THỂ CHO REVIEWER

1. **H1/H2:** đề xuất circuit breaker — N bao nhiêu? Stop + báo hay ép fallback Piper
   kể cả khi user chọn "system" tường minh? (Hỏi admin chính sách.)
2. **N1:** đổi volume/speed với queue dài — chấp nhận trễ, hay `stop()`+re-queue (mất
   ~1 câu)?
3. **N4:** tính lại ngưỡng `stuck_limit` với queue-chờ (công thức đề xuất?).
4. **N3:** đo JNI attach/detach 10-30/s — có đáng kể không? (Cần máy — hoặc trace số.)
5. **§4.1:** `tts_text` default 220 vs `CHUNK_CHARS` 440 — đổi default hay test riêng?
6. Còn lỗ hổng nào trong §1-§3 bạn tìm thêm không? (Mục tiêu = list đầy đủ trước khi
   test máy sâu.)

---

## 6. CÁCH CHẠY VERIFY KHI AUDIT

```bash
# TTS (286 check — gồm fake JNI mô phỏng pre-queue/per-utterance/adaptive):
docker run --rm -v "$PWD/deploy":/w -v /tmp/opencode:/t -w /w alpine:latest sh -c \
  'apk add --no-cache lua5.1 lua5.1-lpeg >/dev/null && lua5.1 /w/verify/verify-tts.lua'
# Gate gộp 6 verify (xem AGENTS.md mục Verify) + V-PROTOTYPE:
docker run --rm -v "$PWD":/w -v /tmp/opencode:/t -w /w alpine:latest sh -c \
  'apk add --no-cache lua5.1 lua5.1-lpeg >/dev/null && lua5.1 proto-viettrang/verify-viettrang.lua'
```
- Fake JNI verify-tts: `JVM.speak_log` / `JVM.done_ids` / `JVM.err_ids` — mô phỏng được
  mọi tình huống system (speak fail = `speak_ret ≠0`, onDone,utterance error…).
- **Mọi sửa đổi TTS → chạy verify + gate trước khi build APK** (quy trình AGENTS).

---

## 7. LỊCH SỬ FIX GAP LIÊN QUAN (đọc ADB-TEST [V3.13]–[V3.16] cho chi tiết)

| Ver | Fix | File |
|---|---|---|
| V3.3.20 | pre-queue (UtteranceProgressListener + speak sẵn 4 câu) · pump ALL · adaptive prefetch · log gap | TtsHelper.kt, tts_android, tts_piper, tts_sm, main |
| V3.3.21 | chống lặp (job spoken không speak lại) · stereo `jvalue[2]` · `prefetch_queue` trang kế | tts_android, tts_sm, jniplayer |
| V3.3.22 | tick 0.3→0.1s · log gap ngưỡng 0.3 | main, tts_piper |
| V3.3.23 | chunk 220→440 · pre-queue 4→6 · "Giữ màn hình bật" mặc định (pat_val fix) | main, tts_android, 1-00-v1-defaults |

**Bẫy đã gặp (đừng lặp):** `jboolean` 0=truthy Lua · `jni_context` trả `(res,err)` gán
nhầm · colon-def `(_, ids)`+pcall → ids=nil âm thầm · `snap()` verify chụp `args[0]` ·
backup trong `patches/` bị stage vào APK · toybox grep không có `\|`.

---

## 8. KẾT QUẢ XỬ LÝ AUDIT (2026-11-19, phiên (39))

> Kế hoạch đầy đủ: `KEHOACH-TTS-SMOOTH-20261119.md`. **Phạm vi:** sửa code + verify host,
> **KHÔNG build APK** — bản bàn giao vẫn là `KhoSach-V3.3.23-screenon-20261119.apk`
> (sha256 `07596dbb…`), bundle stage giữ nguyên 462 file.
> **Chính sách admin chốt:** ① system fail liên tiếp → **tự chuyển Piper kể cả khi đang
> chọn "Hệ thống máy"**; Piper cũng hỏng → dừng + báo rõ. ② đổi volume/speed khi đang đọc
> → **chấp nhận trễ** (áp dần khi queue cạn), không cắt/đọc lại câu đang phát.

### 8.1 Đối chiếu từng mục

| Mã | Kết luận kiểm tra | Xử lý | Bằng chứng (verify-tts) |
|---|---|---|---|
| **H1** resubmit vô hạn | ✅ ĐÚNG | Lỗi THẬT → `"error"` (backend) → SM `_invalidate` + `fail_streak`; đủ **5** → `"trip"`; tick khi đã trip **không resubmit** | T3/breaker: trip đúng lần 3 (fail_limit=3), giữ trip; T4E speak fail → `"error"`; T5 worker fail → `"error"` |
| **H2** không circuit breaker | ✅ ĐÚNG | `FAIL_LIMIT=5` + `reset_fail()`; main xử lý `"trip"` → fallback Piper, Piper trip → dừng + báo | T3/breaker ×4; T12/T13 chính sách mới |
| **N1** volume/speed trễ | ✅ ĐÚNG | **Giữ nguyên + ghi chú** (admin chốt chấp nhận trễ); Piper `set_volume` pcall player đang mở, speed áp submit kế | T5 set_volume; comment `tts_piper:set_speed` |
| **N4** `stuck_limit` với queue | ❌ Audit suy luận SAI | Không sửa — câu hiện tại luôn ở ĐẦU queue engine (pre-queue nằm sau), queue-wait ≈ 0; công thức 3× nominal (sàn 25s) vẫn đúng | T13 giữ nguyên toàn bộ |
| **N5** prequeue hụt | ✅ ĐÚNG, **rộng hơn audit** | ① `_prequeue_after` **skip câu spoken, speak tiếp** ② `start`/`user_goto`/resubmit/page+ rỗng submit **cả cửa sổ** ③ page+ keep rỗng → `_notify_prefetch_queue` ④ `sync_page` nil-page **không** xoá auto/pending | T3/prefetch ×3 (start 3 câu, user_goto 3 câu, keep-rỗng notify); T4P prequeue tới câu 8; T8.7 nil-page |
| **N6** wav cũ | ✅ AN TOÀN | Không sửa (Piper xoá `job_*.wav` khi open; SM resubmit cùng chunk) | — |
| **N7** stop/cooldown | ✅ ĐÚNG (một phần) | `STOP_COOLDOWN_S=0.2` sau `cancel_all` → `play` trả `"wait"`; `cancel_all` guard backend đã đóng | T4C: ngay sau cancel → `"wait"`, +0.3s → `true` |
| **N8** gref/setting backend chết | ✅ ĐÚNG | `close` → `DeleteGlobalRef(volume_bundle)` + nil; guard `self.tts` ở `status`/`_speak_one`/`set_volume`/`set_speed`; `open_backend` tôn trọng `prefer_piper` (đóng system đã chết) + pcall setting; chọn backend thủ công reset `prefer_piper` | T4B: bundle nil + `DeleteGlobalRef` được gọi |
| **N9/N10** | ⏸ HOÃN | Hành vi cố ý/ưu tiên thấp (session, log) — không sửa đợt này | — |
| **§4.1** default 220 ≠ 440 | ✅ ĐÚNG | `tts_text.chunk` default **440** + verify source-check khớp `CHUNK_CHARS = 440` | T1 default-440 + source check |
| §4 còn lại (menu/JNI/sync_page/cross-thread) | — | Chỉ bổ sung guard nil-page + pcall; phần sâu (handler menu, JNI lifecycle đầy đủ, ABI worker) **vẫn chưa audit hết** | — |

### 8.2 Lỗi MỚI phát hiện ngoài audit (đã fix)

1. **`_prequeue_after` dừng ở câu ĐÃ spoken** → cứ ~6 câu hụt 1 câu prequeue
   (mô phỏng `ahead: 0,0,3,2,1,0,0,3,2,1,0…`; sau fix ổn định **3**).
2. **Submit ban đầu chỉ 1 câu** (`start`/`user_goto`/resubmit) → gap ngay đầu trang.
3. **Utterance error trên câu đã pre-queue → đọc LỆCH THỨ TỰ**
   (`… p1-c7 p1-c8 p1-c5 p1-c9 …`) → fix: lỗi thật phải `cancel_all` + resubmit đúng câu.
4. **`sync_page` coi `doc_page == nil` là "cùng trang"** → xoá auto/pending → có thể đọc
   lại trang cũ.
5. **`Sys:close` leak global ref `volume_bundle`**; backend đã đóng không guard.
6. **`open_backend` tái dùng backend system đã chết** dù `prefer_piper=true`; Piper
   `jobs` tăng vô hạn khi đọc sách dài (pump quét O(n)/tick).

### 8.3 Gate & mô phỏng (output thật)

```
V1_SYNTAX_OK
MY_AI_VERIFY_OK
VLCPLAYER_VERIFY_OK
V1DEFAULTS_VERIFY_OK
AMBIENT_VERIFY_OK
RESULT: 311 passed, 0 failed          ← verify-tts (286 → 311)
WRITENOTE_VERIFY_OK (357 passed, 0 failed)
VERIFY_LITE: nhánh=FULL passed=39 failed=0
FULL_VERIFY_OK
exit=0
```

Mô phỏng tích hợp `/tmp/opencode/sim_newlogic.lua` (tts_sm THẬT + backend đúng hợp đồng
mới, 6 trang × 20 câu, **bơm** 1 async utterance error + 1 speak fail):

```
played unique=120/120
missing=0 extra=0 out_of_order=0
cancel_all=3 speak_fail_hit=true async_hit=true
SIM_OK
```

### 8.4 Việc còn lại

- **Build/sign APK mới** rồi cài/test 2 máy: prequeue không hụt câu · system fail tự
  sang Piper (kể cả chọn "Hệ thống máy") · volume/speed trễ như đã chốt · log
  `tts_sm: … lỗi liên tiếp → trip` khi engine chết.
- `verify-lite.lua` đã cập nhật marker FULL `V1.3.23-screenon-20261119` (trước còn
  `V1.3.19-fullwrite` → gate đỏ oan khi bundle đã lên V3.3.23).
- Chưa audit hết: handler menu đổi giọng/backend live, JNI lifecycle đầy đủ, ABI worker
  Piper (mất source shim) — xem §4.
