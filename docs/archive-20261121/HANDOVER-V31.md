# HANDOVER V3 → V3.1 — TTS đa ngôn ngữ cho KOReader (2026-11-11)

> File này để **chuyển phiên/sang session mới** (section cũ quá dài).
> Đọc kèm: `AGENTS.md` (Verify/build/pitfalls), `ADB-TEST.md` (test máy), `plandv3.md` (plan gốc).
> Nguồn ý tưởng: `plandv3.md` của chủ dự án · Máy test: Samsung SM-A546E (Android 16) — KHÔNG phải máy đích.

---

## 1. MỤC TIÊU V3.1 (yêu cầu mới nhất của chủ dự án — CHƯA LÀM)

1. **Piper đọc full trang rồi tự qua trang** — BUG CHÍNH đang kẹt:
   - a) Đọc từ đầu đến **giữa trang → tự nhảy lại đọc từ đầu trang**;
   - b) Bấm **Tạm dừng → Tiếp tục → đọc lại từ đầu** (thay vì tiếp tục);
   - c) Đôi khi **không tự chuyển trang** ở cuối trang.
2. **Thanh tăng/giảm tốc độ NGAY TRÊN PANEL** cho **CẢ 2 backend** (Hệ thống máy + Piper).
   - Tốc độ hiện tại Piper `length_scale=1.8` ≈ 192 tpm → **muốn tăng nhẹ, mục tiêu ≈ 205 tpm → `length_scale=1.65`** (đo host, xem §4).
3. (hoãn v4) Giọng đọc mới: audition vivos65/en/zh sid · `giongnam2` **đã loại** (RVC chỉ chạy host+network — không ổn định máy đọc).

## 2. ĐÃ XONG + ĐÃ KIỂM CHỨNG (tin được)

| Hạng mục | Bằng chứng |
|---|---|
| **GĐ1 toàn bộ** | phonemize vi/en (espeak) + zh (lexicon+fst) host · license audit (Apache/GPL-3.0/MIT · vi `vais1000` CC-BY-4.0 · en `libritts_r` CC-BY-4.0 · zh `chaowen` **CC0**) · jniplayer 2 player **17/17** · state machine I1–I6 **14/14** · shim host PASS + build arm64 PASS · ABI/API: **onnxruntime min API 27 = Android 8.1+**, sherpa c-api API21 |
| **Spike-B (Android TTS)** | `TtsHelper.kt` (null listener **crash Android16** — IncompatibleClassChangeError) · initStatus=0/1s · **3 ngôn ngữ ret=1** · speak ret=0, isSpeaking=true |
| **Spike-C (Piper device)** | dlopen 3 `.so` OK · RTF **0.21–0.38** (Samsung) · init 1.0s · **RAM HWM 544MB** (máy đích <3GB phải chú ý) |
| **Verify host** | `verify-tts.lua` **85/85** + toàn bộ AGENTS (**5 script**) **exit=0** — chạy được ở thời điểm bàn giao |
| **APK** | build xong + **đã cài máy**: `TtsHelper` + 3 `.so` trong APK (V_PACK OK) · file ký = **root** `koreader/koreader-android-arm64-v2026.07.2-316-..._2026-11-07.apk` (uber-apk-signer, cert khớp máy) — KHÔNG phải `NativeActivity.apk` (unsigned) |
| **Bug PDF** | `page_text` MuPDF trả **TABLE** (không phải string) → `lines_to_text()` — **user xác nhận "pdf đọc ok"** |
| **Đọc to (loud failure)** | trang rỗng → InfoMessage *"Trang này không có văn bản…"*, không treo — đã push |
| **System TTS đọc** | **user xác nhận OK** · Âm lượng chỉnh tay + Âm thanh trí tuệ (ambient) **hoạt động tốt** (user xác nhận) · tab menu ▶ "Đọc văn bản (TTS)" OK |

## 3. ĐÃ LÀM — CHƯA ĐƯỢC XÁC NHẬN / CHỈ HOST

- **Panel tự mở lại** sau ▶/⏸/■ + InfoMessage *"Đang chuẩn bị giọng đọc…"* (fix lỗi "nút Dừng không hiện ngay") — **đã push, user chưa xác nhận riêng**.
- `length_scale = 1.8` (đã push — nhưng user muốn nhanh hơn → 1.65, CHƯA sửa).
- Log chẩn đoán `page poll mismatch doc=.. sm=.. auto=.. elapsed=..` (đã push) — **CHƯA BẮT ĐƯỢC LOG NÀO** vì writer logcat chết trước khi user test (xem §6).
- Quy tắc colon (`backend:play/status/submit/cancel_all`) trong `tts_sm.lua` — fix sau crash máy `tts_android.lua:349 attempt to index local 'self'` (dotted-call) — verify host PASS sau fix.

## 4. KIẾN TRÚC + SỐ ĐO CẦN CHO V3.1

### File plugin (`deploy/plugins/tts.koplugin/` — push lên `/sdcard/koreader/plugins/tts.koplugin/`)
| File | Vai trò |
|---|---|
| `main.lua` | UI panel (ButtonDialog) · menu tab ▶ · `reading` state module-level · tick 0.3s (poll `doc_page` vs `sm.page` → resync) · quit hook + `PS.tts` hook · `_startWithFeedback` (deferred start) |
| `tts_sm.lua` | State machine: advance CHỈ khi job done · gen++ (pause/goto) invalidate · hợp đồng `play()` = **true / "wait" / false** |
| `tts_text.lua` | `chunk()` (câu, ≤900 ký tự, không mất text) · `page_text()` (cre xpointers → MuPDF **table→lines_to_text** → getPageTextBoxes fallback) · `selected_text` |
| `tts_android.lua` | backend system: JNI + TtsHelper + Bundle `KEY_PARAM_VOLUME` · colon methods |
| `tts_piper.lua` | backend piper: FFI sherpa + shim worker + JNIPlayer phát wav · **`length_scale=1.8`** · status phân biệt worker/player |

### Shim (`/tmp/opencode/tts-spike/ttsworker.c` → build vào `deploy/native/arm64-v8a/libttsworker.so`)
- pthread worker, ring64 job, `clear()` drop pending.
- **⚠️ ABI HIỆN TẠI: `tts_worker_submit(text, out_path)` (2-arg, speed=1.0 hardcoded).**
- **Các edit thêm `speed`/`sid` (4-arg) trong plan-mode ĐÃ FAIL → CHƯA ÁP DỤNG** — V3.1 phải làm lại.

### Số đo tốc độ (host, vais1000-medium, 39 từ/đoạn) — dùng cho nút ±
| length_scale | tpm |
|---|---|
|1.0|272|
|1.5|217|
|**1.65**|**~205 (mục tiêu)**|
|1.8|192 (hiện tại)|
|2.0|179|

**Semantics sherpa (đã tra source v1.13.8, `offline-tts-vits-model.cc:90`):**
- `length_scale` (config lúc `CreateOfflineTts`) — **đọc lúc TẠO engine, không đổi runtime**;
- `Generate(tts, text, sid, speed)`: **`speed != 1 && speed > 0 → length_scale_eff = 1/speed`** (speed=2 → nhanh 2×, **override config**).
- ⇒ Hot-adjust speed trên máy = sửa shim nhận `speed` per-job + rebuild `.so` + **build APK**. Backend system = `setSpeechRate()` (chưa thêm SIGS).

## 5. BUG PIPER (chưa sửa — cần log trước)

**Triệu chứng** (user test "Lạc Hồng Ký", epub/mobi): đọc giữa trang → nhảy lại từ đầu; pause→resume → từ đầu; đôi khi không qua trang.

**Nghi phạm #1 (mạnh nhất — logic trong `main.lua` tick):**
```lua
local in_auto = r.auto_goto and r.auto_goto.page == doc_page and (now_s() - r.auto_goto.t) < 3
```
Cửa sổ auto_goto **3 giây**: nếu render trang trễ (e-ink) quá 3s HOẶC `GotoPage` không nhảy được → `doc_page` vẫn TRANG CŨ ≠ `sm.page` (đã = trang mới) → `in_auto=false` → **`user_goto(trang cũ)` → chunk=1 → đọc lại từ đầu trang cũ** → khớp triệu chứng (a)+(c). → Fix ý tưởng: trong cửa sổ grace **bỏ qua MỌI mismatch** (chỉ clear khi `doc==auto.page`), + retry GotoPage, + yêu cầu mismatch "ổn định 2 lần poll" trước khi resync.

**Nghi phạm #2:** cần log `page poll mismatch` từ máy thật để xác nhận (chưa có — writer chết).

**Pause→resume đọc từ đầu:** `pause()` → `_invalidate()` (giữ page/chunk, GIỮ design I3 = phát lại chunk đang dở) — nếu mismatch trước đó đã reset chunk=1 thì resume cũng từ đầu. Ngoài ra cần user-chốt: resume mong muốn "phát lại câu đang dở" hay "câu kế tiếp".

## 6. TRẠNG THÁI MÔI TRƯỜNG (tại lúc bàn giao)

- **Máy**: `adb connect` qua **`adb mdns services`** (port Wireless debugging **đổi mỗi lần bật** — lần cuối `192.168.1.17:40467`; **IP máy = .17, user từng gõ nhầm .16**). pid KOReader=6495 (chạy bản đã push).
- **Writer logcat: CHẾT** (`ps` không thấy). Trước đó `keep.log` bị **xoay vòng quá nhanh** do system log ồn (rotation ~3 phút → mất log test). **Bắt buộc chạy lại với filter tag:**
  ```bash
  ADB=~/bin/platform-tools/adb
  $ADB shell "nohup logcat -v time -s KOReader:V AndroidRuntime:E -f /sdcard/keep.log -r 2048 -n 3 >/dev/null 2>&1 &"
  $ADB shell "ps -A | grep '[l]ogcat'"   # XÁC NHẬN sống trước khi test
  # đọc: $ADB shell "grep 'tts:' /sdcard/keep.log | grep -v adbd"   # LOẠI adbd (false positive)
  ```
- **Model trên máy**: `data/tts/vi/` (vais1000) + `espeak-ng-data/` ĐÃ push. **en/zh CHƯA push** (fetch qua `tools/fetch-tts.py` nếu cần).
- Files device đã push:6 file plugin +2 menu order (bản hiện tại = verify85/85).

## 7. LỆNH CHUẨN (copy từ AGENTS — chạy từ `/home/ad/reader`)

```bash
# VERIFY host (bắt buộc trước khi báo xong) — kỳ vọng *_VERIFY_OK ×5 + SYNTAX_OK, exit=0
docker run --rm -v "$PWD/deploy":/w -v /tmp/opencode:/t -w /w alpine:latest sh -c \
  'apk add --no-cache lua5.1 >/dev/null && luac5.1 -p patches/*.lua settings.reader.lua settings/*.lua plugins/my_ai.koplugin/*.lua plugins/my_ai.koplugin/settings.lua.example plugins/vlcplayer.koplugin/*.lua plugins/ambientsound.koplugin/*.lua plugins/tts.koplugin/*.lua && echo V1_SYNTAX_OK \
   && lua5.1 /w/verify/verify-my-ai.lua | tail -1 && lua5.1 /w/verify/verify-vlcplayer.lua | tail -1 \
   && lua5.1 /w/verify/verify-v1defaults.lua | tail -1 && lua5.1 /w/verify/verify-ambientsound.lua | tail -1 \
   && lua5.1 /w/verify/verify-tts.lua | tail -1'

# BUILD APK — PHẢI cd koreader/ TRƯỚC, và mount deploy vào /deploy (KHÔNG phải /src/deploy)
cd /home/ad/reader/koreader
docker run --rm --user $(id -u):$(id -g) -v "$PWD":/src -v "$PWD/../deploy":/deploy -v /tmp/opencode/ko-home:/home/kobuild -w /src \
  -e HOME=/home/kobuild -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 -e ANDROID_NDK_HOME=/opt/android-ndk-r23c \
  -e ANDROID_HOME=/opt/android-sdk-linux -e ANDROID_SDK_ROOT=/opt/android-sdk-linux koreader/koandroid:0.9.1-22.04 \
  bash -c 'export PATH=$ANDROID_HOME/build-tools/34.0.0:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_NDK_HOME:$PATH \
   && git config --global --add safe.directory "*" && make TARGET=android ANDROID_ARCH=arm64 OUTPUT_DIR=build INSTALL_DIR=install update'
# CÀI: file root đã ký (KHÔNG phải NativeActivity.apk): $ADB install -r koreader-android-arm64-v2026.07.2-316-g904011670_2026-11-07.apk
```
- `.so` shim: nguồn `/tmp/opencode/tts-spike/ttsworker.c` → build arm64 bằng NDK trong image → copy vào **`deploy/native/arm64-v8a/`** (make/android.mk tự copy vào APK qua `TTS_NATIVE_DIR` — đã hoạt động). **Mọi sửa shim = rebuild `.so` + build APK** (Lua không tự thay được).
- Push plugin: `deploy/push.sh` (đã có bước11 tts) hoặc push tay6 file.

## 8. BÀI HỌC KINH NGHIỆM PHIÊN NÀY (đọc trước khi sửa)

1. **MuPDF `page:getPageText()` trả TABLE** (mảng dòng→mảng `{word=..}`), không string — bug từng làm PDF "không phản hồi" im lặng. DJVU cũng kiểu này.
2. **Null `OnInitListener` CRASH Android16** (`IncompatibleClassChangeError` ở `dispatchOnInit`) — không tạo được interface Java từ Lua → phải có helper Kotlin (`TtsHelper.kt`) + poll `initStatus`.
3. **JNI `FindClass` từ native thread chỉ thấy boot classloader** → app class phải qua `ClassLoader.loadClass` của Activity (`find_app_class` trong `tts_android.lua`).
4. **Dotted vs colon**: `backend:play()` vs `backend.play()` — host verify fake (closure, không nhận self) **PASS nhưng máy THẬT crash** (`attempt to index local 'self'`). → Fake test PHẢI bắt đúng cách gọi thật (colon), không thì verify lừa mình.
5. **Plan mode chặn edit file ngoài plan dir** —3 edit vào `ttsworker.c` **fail im lặng** → trước khi tin "đã sửa", luôn `grep` lại file.
6. **Tap menu**: dải menu = y≈150 native (top1/8) — **y=250 khi menu đang mở = trúng item trong list** (từng bấm nhầm mở LIVE stream). Bảng tọa độ đầy đủ → `ADB-TEST.md`.
7. **Log**: `crashReport()` tự `logcat -c` → phải bật writer TRƯỚC; `grep 'tts:'` sẽ match **chính lệnh grep của adbd** (false positive) → luôn `grep -v adbd`; system log ồn → filter `-s KOReader:V` nếu không rotation nuốt mất log.
8. **Cài APK**: file ký là file root do uber-apk-signer ghi đè; `NativeActivity.apk` trong outputs = **unsigned** (install fail NO_CERTIFICATES).
9. **Container**: docker phải mount `-v .../../deploy:/deploy` (path resolve `/src/make/../../deploy` = `/deploy` trong container) — sai thì `.so` lặng lẽ KHÔNG vào APK.
10. Piper `length_scale` đọc lúc tạo engine (không đổi runtime); `speed` param = `1/speed` override — hot speed = sửa shim per-job.

## 9. THỨ TỰ ĐỀ XUẤT V3.1

1. Bật lại writer logcat (§6) → **user reproduce lỗi piper mid-page + pause** → đọc `page poll mismatch` → chốt nghi phạm.
2. Fix tick sync (grace window + retry GotoPage + stable-mismatch) → verify host → push → user test "đọc full trang + qua trang".
3. Speed panel: shim4-arg (`speed`,`sid`) + `tts_android` `setSpeechRate` + UI ± (step5% tpm) + `length_scale` base→1.65 → **rebuild `.so` + APK** → verify → test.
4. Resume semantics: chốt với user (phát lại câu đang dở hay câu kế).
5. (v4) Audition giọng · giữ CREDITS/license discipline.
