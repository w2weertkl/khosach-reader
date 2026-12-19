# KẾ HOẠCH V3.1 — TTS: PHƯƠNG ÁN THAY THẾ PIPER

> Ngày 2026-11-11 · Phiên **PLAN — KHÔNG sửa code, không build, không push**.
> Đọc kèm: `HANDOVER-V31.md` · `AGENTS.md` · `planv3.md` · `plandv3.md`.
> Câu "lưu ý là thay để…" trong yêu cầu bị cắt; mình hiểu là "thay để hết lỗi".
> Nếu ý khác, chốt ở mục 8.

---

## 0. TL;DR — KẾT LUẬN TRƯỚC KHI ĐỌC TIẾP

**Không nên thay Piper.** Bug "đọc lại đầu trang / pause→resume đọc lại / không tự qua trang"
**không nằm ở engine Piper**, mà nằm ở 4 chỗ trong tầng phát + đồng bộ trang:

| # | Bug thật | Bằng chứng | Mức độ |
|---|---|---|---|
| 1 | **MediaPlayer bật loop vô hạn** — dùng chung `jniplayer` của ambient | `jniplayer.lua:155-159` luôn `setLooping(true)`; `tts_piper.lua:232` dùng chính player đó; `tts_piper.lua:201-216` chỉ trả `done` khi `is_playing()==false` | **Chí mạng** |
| 2 | **Pause = huỷ + release player**, resume phát lại chunk hiện tại | `tts_sm.lua:75-79` → `_invalidate()` → `tts_piper.lua:253-263` release; chunk = 900 ký tự = cả trang | Cao |
| 3 | **Sai đơn vị thời gian**: `getElapsedTimeSinceBoot()` trả **fts (µs)**, code dùng như **giây** | `main.lua:83-85` + hằng số `3 / 1.5 / 2` ở `main.lua:61-64`; log thật `elapsed=73891207.0` = **73,89 s**, `stable 300996.0s` = **0,301 s** | Cao |
| 4 | **Chunk 900 ký tự** → 1 trang thường = 1 chunk | `main.lua:194` + `tts_text.lua:20-21`; file WAV thật 1,9–2,1 MB = **45–48 s** | Trung bình |

**A/B evidence rất mạnh:** cùng một `tts_sm` + `main.lua`, backend **system TTS tự qua trang**
(log có `auto=54`, `auto=58`), backend **Piper không có một dòng `page+` nào** trong 4 file log.
Khác biệt duy nhất: Piper phát qua `JNIPlayer` (loop=true), system phát qua Android TTS (không loop).
→ Đúng như user báo "system đọc OK".

**Vì vậy:**
- Thay engine khác mà vẫn phát qua `JNIPlayer` cũ → **lặp y hệt**.
- Thay bằng system TTS → hết lặp, nhưng máy TQ không GMS thường **thiếu giọng Việt**.
- eSpeak NG là phương án thay thế duy nhất phủ **vi + en + zh offline**, nhưng giọng robotic;
  chỉ nên làm **fallback**, không nên làm engine chính.
- Đề xuất: **giữ Piper + sửa 4 bug trên + làm thanh tốc độ**. Nếu vẫn muốn thay, xem mục 3.

---

## 1. HIỆN TRẠNG & BẰNG CHỨNG

### 1.1. Đọc code — chuỗi nhân quả

```
tts_sm:tick()  (tts_sm.lua:106-135)
  └─ chỉ advance chunk khi backend:status(playing.job) == "done"
       └─ Piper:status()  (tts_piper.lua:201-216)
            └─ st worker == 1  +  j.played  +  j.player
                 └─ j.player:is_playing() == false  → "done"
                      └─ JNIPlayer.create()  (jniplayer.lua:100-176)
                           └─ setLooping(true)  (jniplayer.lua:155-159)
```

`setLooping(true)` là **đúng cho ambient** (file OGG nền lặp vô hạn), nhưng
`tts_piper.lua:232` tái dùng nguyên module đó cho file WAV của TTS.
Kết quả: file WAV đọc hết → MediaPlayer tự lặp lại từ đầu → `isPlaying()` luôn `true`
→ `status()` không bao giờ `done` → `SM` không bao giờ tăng chunk / qua trang.

**Đây chính là "đọc giữa trang tự nhảy lại đầu trang":** không phải nhảy, mà là file
~45 giây đọc hết rồi **loop lại chính nó**. User nghe như "quay lại đầu trang".

### 1.2. Đọc log máy thật (SM-A546E, `keep.log`)

| Thời điểm | Log | Ý nghĩa |
|---|---|---|
| 21:25:56 → 21:25:58 | `pause page=59 chunk=1` → `resume page=59 chunk=1` | Pause 2 s, resume vẫn chunk 1 = **cả trang** |
| 21:32:31 → 21:35:26 | `reading start page=83 backend=piper` … `doc=84 sm=83 chunk=1 auto=-` | Chạy 3 phút **không có `page+`**, không tự qua trang |
| 21:20:06 / 21:24:30 | `auto=54` / `auto=58` (backend system) | System **có** tự qua trang → A/B |
| nhiều dòng | `elapsed=73891207.0`, `stable 300996.0s` | fts: 73,89 s và 0,301 s — **không phải giây** |

`grep -F 'page+'` trên cả 4 file `keep.log*`: **0 dòng**. Trong khi đó các session
backend system có `auto_goto` → chứng tỏ `SM` + `main` hoạt động, chỉ Piper không bao giờ `done`.

### 1.3. File WAV trên máy

```
/sdcard/koreader/data/tts/job_3.wav   2.009.912 bytes
/sdcard/koreader/data/tts/job_4.wav   1.970.302 bytes
```

WAV 22.050 Hz · 16-bit · mono = 44.100 bytes/s → **44,6–45,6 giây/file**.
Khớp với việc cứ ~45 s user lại nghe lại từ đầu đoạn/page.

### 1.4. Vì sao pause→resume đọc lại từ đầu

- `SM:pause()` gọi `_invalidate()` → `gen++` → `backend:cancel_all()`.
- `Piper:cancel_all()` **release toàn bộ MediaPlayer** (`tts_piper.lua:253-263`).
- `SM:resume()` chỉ đổi state, tick sau resubmit **đúng chunk đang dở**.
- Nhưng chunk đó = 900 ký tự = gần như **cả trang** → resume phát lại cả trang.
- Nếu trước đó page-sync đã reset `chunk=1` thì càng chắc chắn "từ đầu trang".

### 1.5. Vì sao page-sync còn có thể reset oan trên máy đích

`main.lua:61-64` đặt `AUTO_WINDOW_S = 3`, `GOTO_RETRY_S = 1.5`, `JUMP_STABLE_S = 2.0`
nhưng `now_s()` trả **fts** (`1 giây = 1.000.000`). Hệ quả:

- Grace 3 s thực tế = **3 µs** → gần như không có grace.
- Retry 1,5 s thực tế = **1,5 µs** → retry mỗi tick 0,3 s; 8 lần ~2,4 s là bỏ.
- "User jump phải ổn định 2 s" thực tế = **2 µs** → chấp nhận ngay tick sau.
- Khi retry hết → `auto_goto=nil` → `user_goto(doc_page cũ)` → `chunk=1` → **đọc lại đầu trang cũ**.

Trên máy render nhanh (Samsung) có thể không thấy; trên máy e-ink chậm của máy đích
thì đây là bug chắc chắn xảy ra.

---

## 2. VÌ SAO THAY ENGINE KHÔNG SỬA ĐƯỢC LỖI

| Nếu thay bằng | Có hết lặp? | Có tự qua trang? | Có giọng vi? | Ghi chú |
|---|---|---|---|---|
| Piper model khác (int8/vivos/25hours) | **Không** | Không | Có | Vẫn `JNIPlayer` loop=true |
| eSpeak NG qua `JNIPlayer` | **Không** | Không | Có | Phải dùng AudioTrack hoặc `loop=false` |
| eSpeak NG + AudioTrack mới | Có | Có (nếu sync đúng) | Có | Công sức lớn, giọng robotic |
| System TTS | Có | Có | **Tùy máy** | Máy TQ no-GMS thường thiếu vi |
| Kokoro / MeloTTS / Kitten | Có | Có | **Không** | Không phủ tiếng Việt |
| Cloud TTS | Có | Có | Có | Cần mạng + key + tiền |

**Kết luận:** thay engine chỉ đổi "nguồn âm thanh"; nó **không sửa** tầng phát
(`JNIPlayer` loop) và tầng đồng bộ (`main.lua` fts). Trừ khi thay cả tầng phát,
mọi backend WAV sẽ lặp y hệt.

---

## 3. MA TRẬN PHƯƠNG ÁN THAY THẾ

| # | Phương án | vi/en/zh | Offline | Chất lượng | Dung lượng / RAM | Công sức | Sửa bug? | Kết luận |
|---|---|---|---|---|---|---|---|---|
| **A** | **Giữ Piper, sửa loop + pause + fts + chunk** | ✓✓✓ | ✓ | Cao (neural) | 26 MB lib + 67/75/? MB model; HWM 544 MB | **Thấp** | **Có** | **CHỌN** |
| B | System TTS ưu tiên, Piper fallback | Tùy máy (vi hay thiếu) | ✓ | Cao nếu có voice | 0 | Thấp | Không (sync vẫn còn) | Ưu tiên khi máy có voice vi |
| C | **eSpeak NG** thay Piper | ✓✓✓ (vi/en/cmn) | ✓ | Trung bình/thấp (robotic) | ~1,5 MB lib + data 12 MB (đã có) | Trung bình | Không, nếu vẫn `JNIPlayer` | **Fallback**, không làm chính |
| D | Piper **int8 / vivos-x_low / 25hours-low** | ✓✓✓ | ✓ | Cao/trung bình | 14,7–21,6 MB model (giảm 3×) | Thấp | Không | Tối ưu RAM máy đích |
| E | Kokoro multi-lang | Chỉ en+zh | ✓ | Cao | 132–365 MB | Cao | Không | **Loại** (không có vi) |
| F | MeloTTS zh_en | Chỉ zh+en | ✓ | Cao | 163 MB, RTF 2,5–6,7 trên RPi4 | Cao | Không | **Loại** (không vi, chậm) |
| G | KittenTTS | Chỉ en | ✓ | Cao | 27–67 MB | Trung bình | Không | **Loại** |
| H | Coqui XTTS v2 | Không có vi | ✗ | Cao | GB, Python | Rất cao | Không | **Loại** (license/heavy) |
| I | MMS (Meta) | Có thể vi | ✓ | Trung bình | 107 MB/ngôn ngữ | Cao | Không | Loại (chưa có sẵn sherpa vi) |
| J | Cloud TTS (Google/Azure/FPT/Zalo) | ✓✓✓ | ✗ | Rất cao | 0 | Trung bình | Không | Chỉ option online, không mặc định |

### 3.1. Phương án A — Giữ Piper, sửa tầng phát (KHUYẾN NGHỊ)

**Ưu:** không đổi engine/model/voice; không tăng APK; giữ chất lượng neural tốt nhất
cho cả 3 ngôn ngữ; sửa đúng gốc; ít rủi ro nhất.

**Nhược:** vẫn còn 26 MB lib + model ngoài; RAM HWM 544 MB (có thể giảm bằng int8 — mục D).

**Việc phải làm:**
1. `JNIPlayer.create(path, opts)` — `opts.loop` mặc định `true` (ambient giữ nguyên),
   TTS truyền `{loop=false}`.
2. True pause: `Piper:pause()` giữ player + `pause()`; `resume()` `play()` tiếp vị trí cũ.
3. `SM:pause()` **không** `_invalidate()`; chỉ khi stop/goto mới huỷ.
4. `now_s()` dùng `time.to_s(...)` hoặc so sánh fts với `time.s(3)`, `time.s(1.5)`, `time.s(2)`.
5. Chunk ≤ 220 ký tự (câu), thêm dấu câu Trung `。！？；` vào boundary.
6. Page-sync: **không bao giờ** tự `user_goto(trang cũ)` khi auto; retry có giới hạn,
   hết retry → dừng với thông báo rõ (hoặc tiếp tục đọc trang mới, không reset).
7. Thanh ±speed (mục 4.5) — phase riêng.

### 3.2. Phương án B — System TTS ưu tiên

Hiện `auto` đã thử system trước, thiếu voice mới sang Piper (`main.lua:144-150`).
Có thể cải thiện:
- Probe `isLanguageAvailable` **theo từng ngôn ngữ** và cache kết quả.
- UI hiện rõ "Hệ thống (vi)" / "Piper (vi)".
- Nếu máy đích có voice vi → dùng system cho vi/en/zh, giảm RAM/CPU.
- Nếu không có vi → chỉ system cho en/zh, Piper cho vi (hybrid).

**Không giải quyết bug page-sync** — vẫn phải sửa mục A4/A6.

### 3.3. Phương án C — eSpeak NG (phương án thay thế thật)

**Vì sao chọn eSpeak nếu buộc phải thay:**
- Phủ **vi** (3 accent: `vi`, `vi-vn-x-central`, `vi-vn-x-south`), **en**, **cmn** (Mandarin).
- C API nhỏ, chạy tốt arm64; không cần ONNX/model; data ~12 MB (đã có sẵn
  `data/tts/espeak-ng-data` từ Piper).
- Tốc độ chỉnh trực tiếp bằng `espeak_SetParameter(espeakRATE, wpm, 0)` — **không cần shim/rebuild**.
- License **GPL-3.0** — tương thích KOReader GPL-3.0.
- Độ trễ gần như 0; RAM thấp; phù hợp máy yếu.

**Nhược:**
- Giọng **robotic**, không tự nhiên như Piper; tiếng Việt rõ chữ nhưng khô;
  tiếng Trung thanh điệu kém hơn Piper.
- Nếu vẫn phát qua `JNIPlayer` loop=true → **lặp y hệt**; phải dùng `loop=false`
  hoặc viết đường AudioTrack riêng.
- Phải build `libespeak-ng.so` arm64 + thêm data dir riêng (tránh xung đột data
  đang dùng cho Piper phonemize).

**API dự kiến (spike):**
```
espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, data_path, 0)
espeak_SetVoiceByName("vi")
espeak_SetParameter(espeakRATE, 180, 0)
espeak_SetSynthCallback(cb)          -- cb nhận short* + numsamples
espeak_Synth(text, len+1, 0, POS_CHARACTER, 0, espeakCHARS_UTF8, NULL, NULL)
espeak_Synchronize()
```
→ ghi WAV → phát qua `JNIPlayer(loop=false)` hoặc AudioTrack.

**Quyết định:** chỉ làm **sau khi** Phase 1 chứng minh Piper vẫn không đạt;
hoặc nếu user chấp nhận giọng robotic để đổi lấy độ ổn định/tốc độ.

### 3.4. Phương án D — Model Piper nhẹ hơn (tối ưu RAM, không phải thay engine)

Các biến thể có sẵn trên release `tts-models` (đã kiểm):

| Model | Dung lượng | Ghi chú |
|---|---|---|
| `vits-piper-vi_VN-vais1000-medium` (hiện tại) | 67,2 MB | Giọng hiện tại, HWM 544 MB |
| `vits-piper-vi_VN-vais1000-medium-int8` | **21,6 MB** | Cùng giọng, int8 — **thử đầu tiên** |
| `vits-piper-vi_VN-25hours_single-low-int8` | 21,2 MB | Giọng khác, low |
| `vits-piper-vi_VN-vivos-x_low-int8` | **14,7 MB** | Nhẹ nhất, chất lượng thấp hơn |

Việc này **không sửa bug**, nhưng rất đáng làm cho máy đích <3 GB:
- Giảm storage 3×, giảm RAM đáng kể (cần đo HWM thật).
- Không đổi code nếu tên file ONNX giữ nguyên; nếu khác tên → sửa `model_paths()`
  + `fetch-tts.py` (1 file).
- Phải **nghe A/B** trước khi đổi mặc định; giữ bản fp32 để rollback.

### 3.5. Các engine neural khác — vì sao loại

- **Kokoro**: sherpa chỉ có `kokoro-multi-lang` **Chinese + English**, không có tiếng Việt.
- **MeloTTS**: chỉ zh/en; 163 MB; RTF 2,5–6,7 trên RPi4 → quá chậm cho máy đọc.
- **KittenTTS**: chỉ tiếng Anh.
- **Coqui XTTS v2**: 17 ngôn ngữ, **không có vi**; license CPML phi thương mại; rất nặng.
- **MMS**: có tiếng Việt trong Meta MMS, nhưng sherpa chưa có model `vits-mms-vie`;
  tự convert 107 MB/ngôn ngữ — không đáng so với Piper 21 MB int8.
- **Cloud**: chất lượng tốt nhất nhưng cần mạng/key/chi phí/quyền riêng tư; chỉ nên
  là option "Online" ở v4, không phải mặc định offline-first.

---

## 4. KIẾN TRÚC ĐỀ XUẤT SAU KHI SỬA

### 4.1. Backend interface (mở rộng nhẹ)

Giữ nguyên hợp đồng cũ, thêm optional:

```
submit(text) -> job|nil
play(job, gen, cur_gen) -> true | "wait" | false
status(job) -> queued|running|done|failed|skipped
cancel_all()
set_volume(v)
-- MỚI (optional, backend nào không có thì SM fallback):
pause_current() -> true|false
resume_current() -> true|false
set_speed(rate) -> true|false
supports_pause -> true|false
```

`tts_sm` kiểm tra `backend.supports_pause`:
- Có → pause giữ player, resume phát tiếp.
- Không → pause = `cancel_all()`, resume = resubmit **chunk hiện tại** (chỉ 1 câu).

### 4.2. Phát âm thanh

- `JNIPlayer.create(path, { loop = false })` cho TTS.
- Ambient giữ `loop = true` mặc định — **không đổi hành vi V2**.
- Có thể thêm `set_looping(bool)` để test/verify, nhưng không bắt buộc.
- Không tái dùng player ambient; mỗi job TTS 1 player, release khi xong/stop.

### 4.3. Chia câu

- `max_chars = 220` (thay 900). Mục tiêu 8–15 s audio/câu.
- Boundary: `. ! ? …` + tiếng Trung `。 ！ ？ ；`.
- Không mất text; câu quá dài cắt cứng tại space/comma gần nhất.
- Prefetch 2 câu; worker synth song song với phát câu hiện tại (RTF 0.21–0.38 → đủ).

### 4.4. Đồng bộ trang

- Dùng **fts** nhất quán:
  - `AUTO_WINDOW = time.s(10)` (chờ render tối đa 10 s)
  - `GOTO_RETRY = time.s(1.5)` (thử lại 1,5 s/lần, tối đa 3–4 lần)
  - `JUMP_STABLE = time.s(2)` (user jump phải ổn định 2 s)
- Khi `page+`: đặt `auto_goto = { page=np, from=prev, deadline=now+10s }`.
- Trong cửa sổ auto: **bỏ qua mọi mismatch**; chỉ retry `GotoPage`.
- Hết retry mà `doc_page` vẫn trang cũ:
  - **Không** `user_goto(trang cũ)`.
  - Chọn 1 trong 2 (user chốt): (a) dừng đọc + báo "Không chuyển được trang";
    (b) tiếp tục đọc trang mới nhưng không đồng bộ màn hình, log warning.
- User jump thật: chỉ chấp nhận khi `doc_page` **khác cả** `sm.page` và `auto.from`,
  ổn định ≥2 s; lúc đó mới `user_goto` → chunk=1 (đúng ý user).
- Khi pause: **đóng băng** sync; resume mới xử lý.

### 4.5. Thanh tốc độ (cả 2 backend)

- UI panel: hàng `Tốc độ: 100%  [−] [ + ]` (bước 5%), lưu `tts_speed`.
- **Piper:** shim 4-arg `tts_worker_submit_ex(text, out, speed, sid)`; `speed=1.0`
  dùng `length_scale` base = **1.65** (~205 tpm). UI 100% = 1.0; 105% = speed 1.05.
- **System:** `TextToSpeech.setSpeechRate(rate)` trước mỗi `speak`; UI 100% = 1.0.
- Đổi speed khi đang đọc:
  - Piper: áp dụng cho **câu kế tiếp** (không cắt câu đang phát) — mượt.
  - System: áp dụng cho lần `speak` kế tiếp; nếu muốn ngay → `stop` + speak lại câu hiện tại.
- Giữ tương thích `.so` cũ: thêm symbol `_ex`, giữ `tts_worker_submit` 2-arg làm wrapper.

### 4.6. Fallback chain đề xuất

```
auto:
  1. System TTS nếu isLanguageAvailable(lang) >= 0
  2. Piper nếu model lang tồn tại
  3. eSpeak NG (nếu bật) — chỉ khi 1 & 2 fail
  4. Báo lỗi rõ, không crash
```

Máy có voice vi → system (nhẹ). Máy không voice vi → Piper (chất lượng).
Máy yếu/không đủ RAM → int8 hoặc eSpeak (user chọn trong Settings).

---

## 5. KẾ HOẠCH THỰC HIỆN (KHÔNG CODE TRONG PHIÊN NÀY)

> Mỗi phase là một phiên riêng: sửa → verify host → push → test máy → cập nhật STATE.
> Không gộp phase để dễ quy trách nhiệm khi máy thật lỗi (bài học V2: host verify lọt bug).

### Phase 0 — Baseline & chốt bug (0,5 phiên)

- Writer logcat **đang sống** (đã kiểm: pid 27679, `keep.log` 21:38).
- Reproduce đúng 3 kịch bản, lưu log:
  1. Piper, 1 trang >60 s: nghe hết → có lặp lại? có `page+`?
  2. Piper, pause 10 s → resume: bắt đầu từ đâu?
  3. Piper, để tự chạy 2 trang: có tự qua trang?
- Đối chiếu `grep -F 'page+'`, `grep 'tts:'`, kích thước `job_*.wav`.
- **Exit criteria:** xác nhận loop bug + không có `page+` + pause replay chunk.
  (Code + log hiện tại đã đủ; phase này chỉ để có baseline trước/sau.)

### Phase 1a — Fix loop (1 phiên, 3 file)

- `deploy/plugins/ambientsound.koplugin/jniplayer.lua`: `create(path, opts)`,
  `opts.loop` default true; `setLooping(opts.loop ~= false)`.
- `deploy/plugins/tts.koplugin/tts_piper.lua`: `create(j.path, { loop = false })`.
- `deploy/verify/verify-tts.lua`: fake JNI ghi nhận `setLooping`; assert TTS = false,
  ambient default = true; chạy thêm `verify-ambientsound.lua` 98/98.
- **Test máy:** Piper đọc hết trang → **dừng**, không lặp; log có `page+`.
- **Exit criteria:** không còn lặp sau 45 s; `page+` xuất hiện; ambient không đổi.

### Phase 1b — Pause/resume + chunk câu (1 phiên, 4–5 file)

- `tts_sm.lua`: `pause()` không `_invalidate()`; thêm nhánh `backend.supports_pause`.
- `tts_piper.lua`: `pause_current()` / `resume_current()`; `cancel_all()` vẫn release.
- `tts_android.lua`: `supports_pause=false`; pause = stop, resume = speak lại câu hiện tại.
- `tts_text.lua`: `chunk(..., 220)`, boundary tiếng Trung; test không mất text.
- `main.lua`: chunk 220; pause/resume gọi backend; tick guard khi paused.
- **Test máy:** pause 10 s → resume **tiếp đúng câu** (Piper) / lặp 1 câu (system),
  không quay về đầu trang.
- **Exit criteria:** resume không bao giờ nhảy về chunk 1 nếu user không đổi trang.

### Phase 1c — Page-sync fts + không reset oan (1 phiên, 2 file)

- `main.lua`: `now_s()` → `time.to_s(...)` hoặc dùng fts + `time.s(...)`.
- Bỏ nhánh `user_goto(trang cũ)` sau retry; thay bằng dừng/warn (user chốt 8.4).
- `pending_goto` yêu cầu ổn định 2 s thật; reset khi page đổi.
- `verify-tts.lua`: fake clock fts; test 0,3 s / 1,9 s / 2,1 s / 3 s / 10 s.
- **Test máy:** auto page turn trên trang render chậm; user jump 39→40→39;
  không có 2 lần `user_goto` liên tiếp.
- **Exit criteria:** log `goto retry` đúng 1,5 s; hết retry không reset trang cũ.

### Phase 2 — Thanh tốc độ (1 phiên + build APK)

- `ttsworker.c`: thêm `tts_worker_submit_ex(text, out, speed, sid)`; giữ wrapper cũ.
- `tts_piper.lua`: truyền speed; base `length_scale=1.65`.
- `tts_android.lua`: thêm `setSpeechRate` + `set_speed`.
- `main.lua`: UI ±5%, lưu `tts_speed`; áp dụng câu kế tiếp.
- Build `.so` arm64 → `deploy/native/arm64-v8a/` → build APK (đúng lệnh HANDOVER §7).
- **Test máy:** đo 205 ±10 tpm cho Piper; system nghe nhanh/chậm rõ; restart giữ mức.
- **Exit criteria:** verify host PASS; APK cài; 3 ngôn ngữ; speed không crash.

### Phase 3 — eSpeak NG (CHỈ KHI USER CHỌN THAY / CẦN FALLBACK — 1–2 phiên)

- Spike build `libespeak-ng.so` arm64 bằng NDK r23c; host synth 3 câu vi/en/zh.
- Audition chất lượng; nếu user không chấp nhận → **dừng, giữ Piper**.
- Nếu chấp nhận: `tts_espeak.lua` + `push.sh` + `stage-apk.sh` + `verify-tts.lua`.
- Phát qua `JNIPlayer(loop=false)` trước; nếu vẫn lỗi → AudioTrack.
- Data: dùng `data/tts/espeak-ng-data` hiện có; nếu version mismatch → data dir riêng.
- **Exit criteria:** 3 ngôn ngữ nghe được; first audio <1 s; RAM <50 MB; không crash;
  CREDITS GPL-3.0 đầy đủ.

### Phase 4 — Model int8 (tùy chọn, 0,5 phiên)

- Tải `vits-piper-vi_VN-vais1000-medium-int8` (21,6 MB) → push → đo HWM/RTF.
- A/B nghe với fp32; nếu OK → đặt làm mặc định cho máy <3 GB; giữ fp32 rollback.
- Không sửa code nếu tên file giữ nguyên; nếu khác → sửa `model_paths` + `fetch-tts.py`.

### Ước lượng

| Phase | Công sức | File chạm | Build APK? |
|---|---|---|---|
| 0 | 0,5 phiên | 0 | Không |
| 1a | 1 phiên | 3 | Không (Lua) |
| 1b | 1 phiên | 4–5 | Không (Lua) |
| 1c | 1 phiên | 2 | Không (Lua) |
| 2 | 1 phiên | 4 + shim | **Có** |
| 3 | 1–2 phiên | 5 + lib | **Có** |
| 4 | 0,5 phiên | 0–1 | Không |

---

## 6. TEST MATRIX (máy thật)

| # | Kịch bản | Kỳ vọng | Log/marker |
|---|---|---|---|
| T1 | Piper, 1 trang >60 s, không chạm | Đọc hết trang → **dừng**, không lặp; tự qua trang | `page+ N→N+1`, không lặp WAV |
| T2 | Pause ở giữa câu, chờ 10 s, resume | Tiếp tục **đúng câu/vị trí** (Piper) hoặc lặp ≤1 câu (system) | `pause`/`resume` cùng chunk, không reset |
| T3 | Pause → user lật trang → resume | Đọc trang mới từ đầu (đúng ý user) | `user page jump` stable 2 s |
| T4 | Lật 39→40→39 trong 1 s | Chỉ chấp nhận trang cuối sau 2 s; không 2 lần reset | `pending_goto` 1 lần |
| T5 | Auto page turn, render chậm (máy đích) | Audio tiếp tục; không reset trang cũ; retry đúng 1,5 s | `goto retry #`, không `user_goto` cũ |
| T6 | Hết sách | "Đọc xong.", backend đóng | `end` |
| T7 | 3 ngôn ngữ vi/en/zh | Piper + system đọc được; speed giữ | `backend=... lang=...` |
| T8 | Ambient + TTS cùng lúc | Cả 2 phát; volume độc lập | `dumpsys audio` 2 track |
| T9 | Tắt màn hình | Tiếp tục đọc (như V2) | `dumpsys audio` |
| T10 | Speed 50–150% | 205 ±10 tpm ở 100%; không crash; restart giữ | log speed + đo tpm |
| T11 | VLC mở video / thoát app | TTS dừng sạch | `PS.tts` / quit hook |
| T12 | RAM HWM | fp32 <550 MB; int8 <350 MB (đo thật) | `dumpsys meminfo` |

**Quy tắc test máy:** bật writer trước (`logcat -s KOReader:V`), `grep -v adbd`,
không launch khi màn hình tắt; kết luận crash phải có ảnh + log (ADB-TEST.md).

---

## 7. RỦI RO & ROLLBACK

| Rủi ro | Xác suất | Giảm thiểu | Rollback |
|---|---|---|---|
| Sửa `jniplayer` ảnh hưởng ambient V2 | Trung bình | `loop` default true; verify-ambientsound 98/98; test ambient máy | Revert 1 file |
| `MediaPlayer.pause()` không ổn định trên máy đích | Trung bình | Test sớm; fallback `stop` + resume câu | Tắt `supports_pause` |
| Đổi fts làm sync khác đi | Thấp | Fake clock test; log trước/sau | Revert `main.lua` |
| Shim 4-arg làm APK cũ crash | Thấp | Giữ symbol 2-arg wrapper; build APK mới | Dùng `.so` cũ |
| eSpeak giọng không chấp nhận | Cao | Audition trước khi tích hợp | Không làm |
| int8 giảm chất lượng | Trung bình | A/B nghe; giữ fp32 | Đổi lại model |
| Build APK lỗi mount `/deploy` | Đã biết | Đúng lệnh HANDOVER §7; kiểm `.so` trong APK | Build lại |

---

## 8. CẦN USER CHỐT (trước khi code)

1. **Thay hay sửa?** Đề xuất: **sửa** (A). Nếu vẫn muốn thay: chọn **eSpeak NG** (C),
   chấp nhận giọng robotic, hay **system-first** (B) và bỏ Piper?
2. **Pause/resume mong muốn:**
   - (a) Tiếp tục đúng vị trí đang đọc (Piper làm được; system lặp lại câu) — **đề xuất**
   - (b) Phát lại câu đang dở
   - (c) Phát lại cả trang
3. **Auto page turn khi render trễ:** (a) dừng + báo lỗi, (b) tiếp tục đọc trang mới
   không đồng bộ màn hình, (c) khác — **đề xuất (b)**.
4. **Tốc độ:** mặc định 205 tpm (`length_scale=1.65`) đúng chưa? Dải ±? (đề xuất 50–150%).
5. **Model cho máy đích <3 GB:** giữ fp32 67 MB (RAM 544 MB) hay thử int8 21,6 MB?
6. **Có cần eSpeak fallback không**, hay chỉ system + Piper?
7. **Máy đích** là model nào (Boox/MeeBook…)? Có sẵn TTS engine/voice vi không?
   (Quyết định có nên ưu tiên system TTS.)

---

## 9. KHÔNG LÀM TRONG PHIÊN NÀY

- Không sửa `jniplayer.lua`, `tts_*.lua`, `main.lua`, `ttsworker.c`, Kotlin.
- Không build APK, không push, không cài máy.
- Không xoá Piper / model / `data/`.
- Không sửa `.env`, secret, `state.json`, `watermark.json`.
- Không tuyên bố "xong" khi chưa Verify + test máy.

---

## 10. TÀI LIỆU THAM CHIẾU

- `HANDOVER-V31.md` — trạng thái V3/V3.1, bug piper, số đo speed, lệnh build/verify.
- `AGENTS.md` — Verify bắt buộc, pitfalls (JNI `env[0]`, lfs.dir, `_` shadow, build mount).
- `ADB-TEST.md` — tọa độ, log, dumpsys.
- `plandv3.md` — yêu cầu gốc TTS đa ngôn ngữ.
- sherpa-onnx models: https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models
  (có `vits-piper-vi_VN-vais1000-medium-int8`, `vivos-x_low-int8`, `25hours_single-low-int8`).
- eSpeak NG languages: https://github.com/espeak-ng/espeak-ng/blob/master/docs/languages.md
  (vi, vi-vn-x-central, vi-vn-x-south, cmn, en).
- Piper voices: https://huggingface.co/rhasspy/piper-voices
