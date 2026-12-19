# HANDOVER V3.1 → V3.2 — TTS KOReader (2026-11-12)

> File này để **bắt đầu phiên V3.2** (tinh chỉnh nhỏ). Đọc kèm: `AGENTS.md` (Verify/build/
> pitfalls + mục "Kinh nghiệm V3 TTS") · `STATE.md` · `ADB-TEST.md` · `KEHOACH-V31-TTS.md`
> (lịch sử khảo sát) · `HANDOVER-V31.md` (trạng thái ĐẦU V3.1 — lịch sử, bug listed đó đã fix hết).
> Máy test: Samsung SM-A546E (Android16) + **Hisense A5 HLTE202N (Android9) = máy đích**.

---

## 1. V3.1 HOÀN THÀNH (mục tiêu cũ — tất cả PASS)

| Phase | Nội dung | Bằng chứng |
|---|---|---|
| 1a | **Fix loop**: `jniplayer create(path, opts)` opts.loop default true; TTS truyền false | A5/Samsung: hết "đọc lại đầu trang"; log **`page+`** lần đầu tiên xuất hiện với Piper |
| 1b | **True pause** Piper (`supports_pause` + pause_current/resume_current) · chunk **900→220** · boundary zh `。！？；…` · **prefetch trang kế** (hết gap 3–4s sau khi chuyển trang) · giữ job prefetch qua `page+` | test: ⏸→▶ tiếp đúng vị trí; chunk=2+ trong log |
| 1c | **Page-sync rev.4**: `now_s()` fts/1e6 (giây THẬT) · grace **10s** + retry GotoPage 1.5s · **hết grace KHÔNG bao giờ `user_goto(trang cũ)`** (chốt (b)) · user jump cần ổn định 2s · selected mode không sync · tách `sync_page()` test được | verify T8 (13 test clock giả) |
| 2 | **Speed**: row `Tốc độ: X% [−][+]` · bậc **50→100 (5%) rồi 112/125/135** · preset menu · shim `tts_worker_submit_ex(text,out,speed,sid)` + wrapper 2-arg · base **length_scale 1.65 ≈205 tpm** · system `setSpeechRate` | verify T4/T5/T9; bench host tpm thật |
| 2.5 | **Gap fix v1**: kick cùng tick · `pump()` prewarm player · đo `gap=`/`synth wait` · wav dọn sau khi phát (không tích tụ) | verify 131/131 (bắt bug `played=true`) |
| 2.6 | **Gap fix v2 = fix cuối**: **prefetch 5** + ONNX **num_threads 1→2** | **A5: hết dừng 2.7–3.5s** (user xác nhận) |

Verify host cuối: **131 passed, 0 failed, exit=0** (5 script: SYNTAX + MY_AI + VLCPLAYER +
V1DEFAULTS + AMBIENT + TTS). Tiến trình: 85 → 131 qua các phase.

## 2. BẢN XUẤT

- **`KhoSach-V3.1.1-full-20261112.apk`** — 274,654,523 B (261.9 MB)
- sha256 `02fb1277796e3b3d104a2f9f38ace68b23d8ac5e74abbeadbb80ab2d5f92ebb7`
- Marker **`V1.3.7-gapfix-20261112`** · bundle 203.8MB **đóng gói ĐẦY ĐỦ**: 3 model
  (`data/tts/{vi,en,zh}`) + `espeak-ng-data` + lexicon/fst · 0 file wav (SAFETY check).
- Nơi: `deploy/apk/` + `sftp:/home/admin/backup/koreader/` (+ `.sha256`).
- **Quy tắc (user chốt):** push chỉ để TEST — **bản xuất PHẢI chạy được trên máy mới
  cài mà KHÔNG push gì**. File `KhoSach-V3.1-20261112.apk` (75MB, không model) = bản test cũ, lỗi thời.

## 3. CÁCH BUILD (copy-paste — chạy từ `/home/ad/reader`)

```bash
# (0) Sửa gì trong deploy/ → chạy stage TRƯỚC khi build (luôn luôn)
bash deploy/stage-apk.sh        # SAFETY ×3 phải OK; VERSION= phải đổi nếu nội dung đổi

# (1) VERIFY host — bắt buộc trước khi báo xong (kỳ vọng *_VERIFY_OK + 131/131, exit=0)
docker run --rm -v "$PWD/deploy":/w -v /tmp/opencode:/t -w /w alpine:latest sh -c \
  'apk add --no-cache lua5.1 >/dev/null && luac5.1 -p patches/*.lua settings.reader.lua settings/*.lua plugins/my_ai.koplugin/*.lua plugins/my_ai.koplugin/settings.lua.example plugins/vlcplayer.koplugin/*.lua plugins/ambientsound.koplugin/*.lua plugins/tts.koplugin/*.lua && echo V1_SYNTAX_OK \
   && lua5.1 /w/verify/verify-my-ai.lua | tail -1 && lua5.1 /w/verify/verify-vlcplayer.lua | tail -1 \
   && lua5.1 /w/verify/verify-v1defaults.lua | tail -1 && lua5.1 /w/verify/verify-ambientsound.lua | tail -1 \
   && lua5.1 /w/verify/verify-tts.lua | tail -1'; echo "exit=$?"

# (2) BUILD APK — PHẢI cd koreader/ TRƯỚC · mount ../deploy → /deploy (sai chỗ = .so lặng lẽ thiếu)
cd /home/ad/reader/koreader
docker run --rm --user $(id -u):$(id -g) -v "$PWD":/src -v "$PWD/../deploy":/deploy -v /tmp/opencode/ko-home:/home/kobuild -w /src \
  -e HOME=/home/kobuild -e JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 -e ANDROID_NDK_HOME=/opt/android-ndk-r23c \
  -e ANDROID_HOME=/opt/android-sdk-linux -e ANDROID_SDK_ROOT=/opt/android-sdk-linux koreader/koandroid:0.9.1-22.04 \
  bash -c 'export PATH=$ANDROID_HOME/build-tools/34.0.0:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_NDK_HOME:$PATH \
   && git config --global --add safe.directory "*" && make TARGET=android ANDROID_ARCH=arm64 OUTPUT_DIR=build INSTALL_DIR=install update'
# → đọc BUILD_EXIT=0 + grep -c '^e: ' (phải 0)

# (3) V-PACK (python zipfile): deploy-version.txt = VERSION vừa stage · koreader-deploy.7z ~204MB
#     · lib/arm64-v8a/libttsworker.so có 'tts_worker_submit_ex' · có libsherpa-onnx-c-api.so

# (4) ĐỔI SHIM (.so) = phải build APK; chỉ sửa Lua = push được (để test) — nhưng XUẤT vẫn phải build
# Nguồn shim: /tmp/opencode/tts-spike/ttsworker.c
#   docker run --rm --user $(id -u):$(id -g) -v /tmp/opencode/tts-spike:/spike -v /home/ad/reader/deploy/native:/native \
#     koreader/koandroid:0.9.1-22.04 bash -c '<NDK>/aarch64-linux-android21-clang -shared -fPIC -O2 -Wall \
#     -o /native/arm64-v8a/libttsworker.so /spike/ttsworker.c -I/spike -L/spike/jniLibs/arm64-v8a -lsherpa-onnx-c-api'
#   (NDK r23c chỉ có crt API 21 cho aarch64 — dùng android21 KHÔNG phải 27)

# (5) CÀI: file root đã ký (KHÔNG phải NativeActivity.apk — unsigned)
~/bin/platform-tools/adb install -r koreader-android-arm64-v2026.07.2-316-g904011670_2026-11-07.apk

# (6) Xuất: cp → deploy/apk/<ten>.apk + sha256sum > <ten>.apk.sha256 + docker cp sang sftp:/home/admin/backup/koreader/
```

## 4. VẤN ĐỀ ĐÃ GẶP + NGUYÊN NHÂN (đọc để khỏi tốn thời gian đào lại)

### 4.1 ⭐ "Piper bị giật 2.7–3.5s giữa chừng" — CÂU CHUYỆN ĐẦY ĐỦ
1. **Mô tả:** thỉnh thoảng ngừng đọc 1–2s (sau đó nặng hơn 2–3.5s) rồi đọc tiếp.
2. **Đo, đừng đoán:** thêm instrumentation `synth wait #N` (mỗi tick `play()` trả "wait")
   + `gap=Xs` (cách lúc chunk trước phát xong ≥0.5s) → **mọi gap đều kèm `synth wait`** →
   thủ phạm duy nhất = **worker synth chưa xong chunk kế** (không phải tick, không phải prepare).
3. **Tại sao synth chậm:** job đầu synth **≥13.3s** cho ~11s audio → **RTF ≈ 1.0–1.3 trên A5**
   (Snapdragon yếu, ONNX `num_threads=1`). Samsung RTF 0.21–0.38, host benchmark cũng nhanh —
   **số đo máy khác KHÔNG đại diện máy đích**. RTF≈1 → synth chậm bằng/thêm thời lượng phát →
   prefetch 2-3 câu không bao giờ bắt kịp hoàn toàn → đợi synth = im lặng.
4. **Dấu hiệu nhận biết "thiếu ở mức vi mô, không phải cấu trúc":** gap **bị chặn** (1.5–5.4s,
   dao động, KHÔNG tăng vô hạn) = RTF trung bình ≈1, thiếu do biến thiên → **buffer sâu +
   synth nhanh hơn** đúng hướng (không phải giảm chunk — chunk ngắn không cải thiện tỉ lệ RTF).
5. **Fix PASS (2 dòng Lua):** `prefetch 5` (biên hấp thụ biến thiên) + `num_threads 1→2`
   (ONNX 2 luồng trên CPU 8 nhân → RTF ↓~30–40%). **`num_threads` chỉ hiệu lực khi engine
   tạo lại → bắt buộc TẮT HẲN KOReader khi test.**
6. **Dự phòng nếu tái phát:** A/B tắt `pump()` (prewarm có thể cạnh tranh CPU với worker)
   → **model int8** 21.6MB (RTF ↓~2× + APK 262→~170MB — Phase 4 `KEHOACH-V31-TTS.md`,
   A/B nghe giọng trước, giữ fp32 để rollback).

### 4.2 Các bug khác đã chốt nguyên nhân (đừng nghi ngờ lại)
| Bug | Root cause | Fix |
|---|---|---|
| "Đọc đầu trang → giữa trang → lại từ đầu" + Piper **không bao giờ** `page+` | `jniplayer` luôn `setLooping(true)` (đúng cho ambient) → `isPlaying()` luôn true → SM kẹt chunk1 vĩnh viễn. Bằng chứng: log piper `page+`=0, system có `auto=54/58` | `create(path, {loop=false})` cho TTS; ambient default true GIỮ NGUYÊN |
| Grace window "3s" không hoạt động (rev.2/3) | 2 lớp: (a) logic dead-code (`in_auto` chỉ đúng khi `doc==auto.page` mà nhánh if trước đã nuốt); (b) `now_s()` trả **fts (µs×1e6)** dùng nguyên làm giây → 3s=3µs. Bằng chứng log: `stable 300996.0s` = 0.301s, `elapsed=73891207.0` = 73.9s | `now_s()=fts/1e6` + `sync_page()` tách riêng (grace 10s, retry 1.5s, **hết grace không user_goto trang cũ**) |
| Pause→resume đọc lại cả trang | `cancel_all` release player + chunk 900 ≈ cả trang | true pause (`supports_pause`) Piper giữ player+vị trí; chunk 220 |
| Đọc đoạn chọn bị restart | selected mode vẫn chạy page-sync (sm.page=1 ≠ trang thật) | `sync_page` bỏ qua mode `selected` |
| Gap 3–4s sau chuyển trang | không prefetch trang kế | prefetch khi kick câu cuối trang + GIỮ job qua `page+` |
| Wav tích tụ (2MB/chunk) | không nơi nào xóa | `status` done → xóa · `cancel_all` xóa · `open()` sweep `job_*.wav` · SAFETY chặn wav trong bundle |
| Verify bị lừa (nhiều lần) | fake không khớp gọi thật (colon/dotted), test nè lỏng | contract test chặt — ví dụ prewarm thiếu `played=true` → SM coi "done" → **bỏ sót chunk**, host bắt kịp |
| `cfg_get("tts_speed")` → key `tts_tts_speed` | `cfg_get` tự thêm prefix `tts_` | gọi `cfg_get("speed")` (tham chiếu `tts_lang`/`tts_volume`) |

### 4.3 Môi trường/ADB
- **Hisense A5 USB**: `no permissions` → udev rule `idVendor=109b` (đã áp — còn `unauthorized`
  = bấm popup trên máy); Samsung wireless **port đổi mỗi lần** → `adb mdns services`.
- **Writer logcat** (bắt buộc bật trước khi test): `nohup logcat -v time -s KOReader:V AndroidRuntime:E -f /sdcard/keep.log -r 2048 -n 3 &`
  · đọc: `grep 'tts' /sdcard/keep.log | grep -v adbd` (**luôn `grep -v adbd`** — false positive).
  Writer file có thể stale sau khi đổi port → kill + bật lại; buffer thật đọc bằng `logcat -d -s KOReader:V`.
- **Push espeak**: `adb push <dir>/ <dest>/` vào đích ĐÃ tồn tại sẽ tạo lồng `dest/dest/` →
  push `<dir>` (không slash) vào parent, rồi `test -f dest/phondata`.
- **Model layout**: `/sdcard/koreader/data/tts/{vi,en,zh}/` (tên file như `model_paths()` trong
  `tts_piper.lua`) + `espeak-ng-data/` (cần `phondata` + `en_dict`) · fetch: `deploy/tools/fetch-tts.py`.

## 5. GHI CHÚ KỸ THUẬT CHO V3.2 (tránh lỗi không đáng có)

1. **Luôn verify trước + sau** mọi sửa (baseline `131/131 exit=0`); sửa gì trong `deploy/` →
   `stage-apk.sh` trước khi build; đọc `BUILD_EXIT` + `grep -c '^e: '` (phải 0).
2. **Thời gian:** mọi chỗ dùng `UIManager:getElapsedTimeSinceBoot()` phải `/1e6` (fts→giây).
3. **Lua pitfalls cũ vẫn sống:** không có `|` trong pattern · `local _ = require("gettext")` ·
   tránh `for _,` cùng scope với `_()` · `lfs.dir` 2 giá trị · JNI `env[0]` deref 2 tầng.
4. **jniplayer:** `loop` mặc định `true` (ambient) — KHÔNG đổi default; TTS luôn truyền
   `{loop=false}`. Sửa file này = đụng V2 → chạy `verify-ambientsound` (98) + test ambient máy.
5. **Shim vs Lua:** sửa `ttsworker.c` → rebuild `.so` (android21) + **build APK**; sửa Lua →
   push để test nhanh, nhưng **bản xuất vẫn phải stage+build** (quy tắc §2).
6. **Hợp đồng backend `tts_sm`:** `submit/play/status/cancel_all` + optional
   `supports_pause/pause_current/resume_current` · `pump()` · **`played` flag là sống còn**
   (thiếu = bỏ sót chunk) · `gen++` invalidates mọi job cũ.
7. **Speed:** `speed_shim = (UI%/100)/1.65`; sherpa `eff_LS = 1/speed` (override config khi ≠1);
   `speed=1` → dùng config. `setSpeechRate` system áp cho lần speak KẾ TIẾP.
8. **`num_threads=2`** ở config lúc tạo engine — đổi phải tắt hẳn app khi test.
9. **File user-data KHÔNG BAO GIỜ stage:** `settings.lua` (chỉ `.example`); SAFETY check
   tự chặn. **Bẫy V3.2 prompt AI:** prompt mặc định sửa trong **`ai_prompts.lua`**
   (được stage + force-extract); `ai_user_prompts.lua` cũng nằm trong stage list → **thay đổi
   người dùng trên máy sẽ bị ghi đè khi upgrade marker** — cân nhắc chuyển file này sang
   dạng "skip nếu đã có" như `settings.reader.lua` nếu V3.2 đụng tới.
10. **RNG:** APK 262MB do onnx nén kém (~84%) — nếu cần nhẹ → int8 (§4.1.6).

## 6. VIỆC CÒN DANG DỞ (chưa xong của V3.1)

1. **Chứng minh "cài mới không push" trên A5** (chưa chạy): cài `KhoSach-V3.1.1-full-20261112.apk`
   → `mv /sdcard/koreader/data/tts /sdcard/koreader/data/tts_pushed` → mở app (marker mới
   force extract) → piper vi phải chạy từ model trong APK.
2. **R3 full checklist 18 mục trên Samsung** (V1×8 · V2×1 · V3/V3.1×9): bật Wireless debugging
   → báo port → push 3 file fix gap (`main.lua`, `tts_sm.lua`, `tts_piper.lua`) → test →
   đọc log đối chiếu. Samsung CHƯA có fix gap (chỉ có tới Phase 2).
3. **Test Boox/MeBook** (máy đích thứ 2).
4. Optional: **int8** (§4.1.6) · **FTP** `khosach.duckdns.org:2123` chờ admin · V1 acceptance tay
   (splash/dict/AI/live/controls).

## 7. V3.2 — TINH CHỈNH NHỎ (scope mẫu do chủ dự án nêu)

- **Sửa prompt AI của V1/V2** (ví dụ cụ thể đầu tiên) → xem bẫy §5.9: mặc định = `ai_prompts.lua`;
  kiểm `verify-my-ai` + test máy (gửi thật 1 prompt) trước/sau.
- Mỗi việc nhỏ V3.2: **1 việc = 1 commit-scope** → sửa → verify host → push → test máy →
  ghi `STATE.md` nhật ký. Không gộp nhiều việc vào 1 lần sửa để dễ quy trách nhiệm.
- Ghi ý tưởng mới vào mục Việc kế tiếp của `STATE.md` khi phát hiện (đừng để quên).

## 8. LỆNH NHANH

```bash
# Verify (§3.1) · Build (§3.2) · Writer + đọc log (§4.3)
# Test máy: ADB-TEST.md (tọa độ, bẫy menu, dumpsys) · KHÔNG launch khi màn hình tắt
# Kết luận crash cần ảnh màn + log thật trong keep.log (đừng tin correlation A/B)
```

---
*Viết 2026-11-12 khi đóng V3.1. Các test còn mở ở §6 phải PASS trước khi coi V3.2 "bắt đầu sạch".*
