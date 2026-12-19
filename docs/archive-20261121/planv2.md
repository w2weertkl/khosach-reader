# PROJECT V2 — KOReader: ÂM THANH TRÍ TUỆ

## MỤC TIÊU

Phát triển tính năng ÂM THANH TRÍ TUỆ bên trong icon PLAY hiện có của dự án KOReader.

V1 đã có:
- AI dịch, tóm tắt, giải thích văn bản.
- Video Player và Live Stream.
- FTP thư viện sách.
- Từ điển Anh–Việt.

V2 kế thừa toàn bộ hạ tầng hiện tại, không xây dựng lại những thành phần đã có.

## 1. CHỨC NĂNG CẦN PHÁT TRIỂN

Tích hợp vào icon PLAY:

1. Ambient Sound: mưa, rừng, biển, suối, lò sưởi và âm thanh tự nhiên.
2. Audio Player: Play, Pause, Resume, Stop.
3. Loop: phát liên tục.
4. Volume: điều chỉnh âm lượng.
5. Sleep Timer: tự động dừng sau thời gian thiết lập.
6. Sound Mixer: phối hợp nhiều âm thanh.
7. Presets: lưu cấu hình âm thanh.
8. Background Audio: tiếp tục phát khi người dùng chuyển trang hoặc đóng menu.

Ưu tiên hoàn thiện chức năng 1–5 trước. Các chức năng 6–8 triển khai theo khả năng thực tế của hạ tầng.

## 2. QUYỀN CHỦ ĐỘNG CỦA OPENCODE

OpenCode được quyền:

- Khảo sát toàn bộ source code liên quan.
- Tự tìm kiếm thư viện và API phù hợp.
- Tái sử dụng audio backend hiện có.
- Lựa chọn kiến trúc và cách tổ chức module.
- Thiết kế giao diện phù hợp KOReader và màn hình e-ink.
- Tự triển khai, chạy thử và sửa lỗi.
- Tối ưu hiệu năng và tài nguyên.

Không bắt buộc sử dụng kiến trúc hoặc thư viện của Noice. Noice chỉ là nguồn tham khảo ý tưởng.

Ưu tiên giải pháp đơn giản, ổn định, offline-first và ít phụ thuộc.

## 3. RÀNG BUỘC

- Không làm hỏng chức năng V1.
- Không tạo icon PLAY mới.
- Không viết lại Video Player nếu không cần thiết.
- Không tạo audio backend thứ hai khi có thể tái sử dụng backend hiện tại.
- Không phụ thuộc Internet để phát âm thanh.
- Không để lỗi audio làm treo hoặc thoát KOReader.
- Không triển khai tính năng vượt ngoài mục tiêu V2 nếu chưa cần thiết.

## 4. QUY TRÌNH THỰC HIỆN

Giai đoạn 1: Khảo sát hạ tầng hiện tại và xác định phương án triển khai.

Giai đoạn 2: Phát triển trực tiếp trên code hiện tại.

Giai đoạn 3: Kiểm thử, sửa lỗi và tích hợp hoàn chỉnh.

Không dừng lại chỉ vì đã hoàn thành báo cáo khảo sát. Sau khi xác định được phương án khả thi, chủ động tiếp tục triển khai.

Nếu gặp trở ngại kỹ thuật, tìm phương án thay thế phù hợp trước khi kết luận không khả thi.

Chỉ yêu cầu chủ dự án quyết định khi có xung đột kiến trúc, rủi ro ảnh hưởng V1 hoặc cần thay đổi phạm vi.

## 5. KIỂM THỬ VÀ NGHIỆM THU

Kiểm tra:

- Phát âm thanh offline.
- Loop liên tục.
- Điều chỉnh âm lượng.
- Pause và Resume.
- Sleep Timer.
- Chuyển trang trong khi phát.
- Đóng/mở menu PLAY.
- Đóng/mở sách.
- Xung đột với Video, Live Stream và TTS.
- Kiểm tra CPU, RAM và tài nguyên.
- Kiểm thử hồi quy các chức năng V1.

Không tuyên bố PASS nếu chưa thực sự chạy thử.

## 6. BÀN GIAO

Cập nhật tài liệu dự án hiện có, chỉ ghi nhận:

- Kiến trúc và giải pháp đã chọn.
- Các module đã phát triển.
- Các chức năng hoàn thành.
- Kết quả kiểm thử.
- Các giới hạn còn tồn tại.

Ưu tiên cập nhật trạng thái hiện tại thay vì tạo nhiều biên bản lịch sử.

## 7. ĐIỀU KIỆN HOÀN THÀNH

V2 được nghiệm thu khi:

- Tính năng Âm thanh trí tuệ hoạt động bên trong PLAY.
- Người dùng có thể vừa đọc vừa nghe âm thanh.
- Các chức năng cốt lõi hoạt động ổn định.
- Không ảnh hưởng V1.
- Không có lỗi nghiêm trọng hoặc rò rỉ tài nguyên đã biết.
- Có kết quả kiểm thử thực tế.

Hãy chủ động thực hiện từ khảo sát đến triển khai và nghiệm thu trong phạm vi quyền truy cập hiện tại.

---

## GIAI ĐOẠN 1 — KHẢO SÁT & PHƯƠNG ÁN (2026-11-10)

### Kết quả khảo sát hạ tầng

- **Icon PLAY** = tab "Chức năng" do plugin `deploy/plugins/vlcplayer.koplugin/` đăng ký
  (`menu_items.vlcplayer`, icon `"play"`), thứ tự trong `deploy/settings/*_menu_order.lua`.
- **Audio backend hiện có** = libvlc nhúng trong APK, chỉ gọi được qua `android.playMedia(path)`
  → mở `VideoPlayerActivity` **toàn màn hình** (FLAG_KEEP_SCREEN_ON, không trả control về Lua).
  → KHÔNG thể tái sử dụng trực tiếp cho âm thanh nền (vừa đọc vừa nghe, mixer nhiều kênh).
- **Bridge JNI** trong `assets/android.lua` đủ hàm cho mục đích này: `FindClass`, `NewObjectA`,
  `CallXxxMethodA`, `NewGlobalRef`, `ExceptionCheck`, union `jvalue` — cdef đặt top-level
  (= toàn cục, plugin khác dùng được). Lua có thể tạo `android.media.MediaPlayer` thẳng qua JNI.
- **Asset offline**: host có python3 (sinh WAV), docker alpine có ffmpeg 8.1.3 (encode OGG).
- `pluginshare.lua` = bảng chia sẻ chính thức giữa các plugin KOReader.
- Thiết bị đang KHÔNG kết nối (`adb devices` trống) → test trên máy phải chờ cáp.

### Phương án đã chọn — "Ambient-Lua" (KHÔNG build lại APK)

1. **Plugin mới** `deploy/plugins/ambientsound.koplugin/` (3 file):
   - `jniplayer.lua` — wrapper `android.media.MediaPlayer` qua JNI:
     biến thể `*A` + `jvalue` (tránh lỗi varargs float), `NewGlobalRef` cho vòng đời,
     `ExceptionCheck` sau mọi lệnh Java (lỗi → trả về info thân thiện, KHÔNG crash app).
   - `main.lua` — state module: mixer (nhiều âm cùng phát), volume chung, loop
     (`setLooping(true)`), sleep timer (`UIManager:scheduleIn`), preset lưu/tải;
     menu trong tab "Chức năng".
   - `_meta.lua`.
2. **Âm thanh offline**: `deploy/data/ambient/*.ogg` — 5 âm (mưa, rừng, biển, suối, lò sưởi)
   sinh bằng `deploy/tools/gen-ambient.py` (tổng hợp thủ thuật, loop crossfade seamless)
   → ffmpeg encode OGG (~200KB/âmkhông cần Internet lúc phát).
3. **Tích hợp không phá V1**:
   - `vlcplayer:play()` → dừng ambient (ghép qua `require("pluginshare")`, pcall-guard).
   - Thêm 2 dòng (`ambient_main`, `ambient_timer`) vào 2 file menu order.
   - `stage-apk.sh` + `push.sh` đưa plugin + data/ambient vào bundle (giữ tiêu chí "cài APK là chạy đủ").
4. **Verify host**: `deploy/verify/verify-ambientsound.lua` (stub `ffi`/`android` = fake JVM ghi
   lệnh) → cộng vào lệnh Verify trong `AGENTS.md`.

### Tại sao KHÔNG chọn phương án khác

- **Tái dùng libvlc Activity** → phải viết controller Kotlin mới + build lại APK: rủi ro V1,
  chậm, trùng phạm vi "không tạo backend thứ hai khi chưa cần".
- **Synth realtime bằng AudioTrack (Kotlin)** → backend thứ hai + build lại APK.

### Rủi ro / giới hạn đã nhận biết

- JNI MediaPlayer từ Lua chưa từng chạy trong dự án này → nếu fail trên máy (log),
  fallback = viết `AmbientAudio.kt` (controller libvlc headless) + build APK.
- Phát khi **màn hình tắt**: KHÔNG đảm bảo (cần foreground service) — giới hạn, ghi ở Bàn giao.
- Chất lượng âm = tổng hợp thủ tục ("đủ nghe"), không bằng bản thu thật.
- Chưa có kết quả test trên máy (adb trống) — chỉ verify host + chờ cáp.

---

## GIAI ĐOẠN 2 — TRIỂN KHAI (2026-11-10)

### Module đã phát triển

| Module | Vai trò |
|---|---|
| `deploy/plugins/ambientsound.koplugin/jniplayer.lua` | Wrapper `android.media.MediaPlayer` qua JNI: `create` (setDataSource → setAudioStreamType(STREAM_MUSIC) → prepare → **setLooping(true)** → NewGlobalRef), `play/pause/set_volume/is_playing/release`. Dùng biến thể `*A` + `jvalue` (tránh varargs float rác), `ExceptionCheck → ExceptionClear` sau mọi lệnh Java (lỗi trả về Lua, không crash), release idempotent. |
| `deploy/plugins/ambientsound.koplugin/main.lua` | State module (channels, master, timer, preset) — chia sẻ FileManager/Reader; panel ButtonDialog 9 dòng; mixer5 âm; volume chung; sleep timer (`UIManager:scheduleIn` + tự giữ action reference vì scheduleIn không trả handle); preset (`data/ambient_presets.lua`, max 8, backup theo ngày, ghi `on` dạng set); hook `pluginshare` + patch `UIManager:quit` (dừng audio khi thoát). |
| `deploy/plugins/ambientsound.koplugin/_meta.lua` | Metadata plugin. |
| `deploy/data/ambient/*.ogg` (5 file, ~1.6MB) | Mưa/Rừng/Biển/Suối/Lò sưởi — sinh bằng `tools/gen-ambient.py` (stdlib, seed cố định, crossfade equal-power 1.5s → loop seamless), encode `tools/encode-ambient.sh` (ffmpeg trong container). |
| `deploy/verify/verify-ambientsound.lua` | 83 case host (fake JVM ghi nhận lệnh JNI). |

### Tích hợp V1 (không phá vỡ)

- `vlcplayer:play()` gọi `pluginshare.ambientsound.stopAll()` trước khi mở video/live
  (ngược lại: khi phát ambient không đụng vlcplay).
- Menu order (2 file): thêm `ambient_main` "Âm thanh" + `ambient_timer` "Hẹn giờ ngủ"
  vào tab "Chức năng", giữ nguyên các mục V1.
- `push.sh` → bước 9/10 (plugin + OGG); `stage-apk.sh` → bundle APK (chỉ OGG, cấm WAV/user-data),
  version marker `V1.2-ambient-20261110`.

### Chức năng hoàn thành (theo mục 1 của kế hoạch)

1. Ambient Sound (5 âm, offline) ✓ · 2. Play/Pause/Resume/Stop (toggle từng âm + Dừng tất cả) ✓
3. Loop (`setLooping(true)` ngay trong MediaPlayer) ✓ · 4. Volume (chung 0–100%, bù gain từng âm) ✓
5. Sleep Timer (15/30/45/60/90 phút + tắt, có thông báo) ✓ · 6. Mixer (nhiều âm cùng phát, đã test 3 kênh) ✓
7. Presets (lưu/tải/xoá, max 8, backup theo ngày) ✓ · 8. Background Audio (không Activity can dự,
   state chia sẻ 2 instance, dừng sạch khi thoát app) ✓ — *cần xác nhận bằng mắt trên máy*.

---

## GIAI ĐOẠN 2B — THAY ÂM TỔNG HỢP BẰNG BẢN THU THẬT (2026-11-10, user duyệt "C")

### Đánh giá 5 OGG procedural (đo trước khi thay)

- Đạt **kỹ thuật**: loop seam mượt (0.81–1.09, không kêu), không clip thật.
- **Không đạt chuẩn nghe** (chỉ số phổ khách quan): sea 33% năng lượng <300 Hz, mid/hi ≈ 3%
  (nghe là ù, không phải sóng); fire centroid 180 Hz (crackle quá yếu); forest 58% >3 kHz
  (nhiễu xanh); rain/stream mỏng; peak decode vượt 0 dBFS (forest +2.6 dB, vorbis q3 strain).
- Kết luận: "demo kỹ thuật", không đủ bàn giao → thay bằng bản thu thật.

### Nguồn & licence (đã tra cứu, KHÔNG dùng YouTube)

- **YouTube Audio Library**: Google ghi rõ dùng "trong video"; ngoài nền tảng không có
  guarantee → **không đủ cơ sở để nhét vào app**. Video kênh "CC0" tùy tiện → không kiểm chứng được.
- Chọn: **Wikimedia Commons** (per-file licence, tải trực tiếp, không cần account) — chỉ nhận
  **CC0 / CC-BY / Public domain**, loại SA/NC/ND. Freesound/Pixabay để dành (cần account /
  cấm phân phối lại). Tool: `tools/fetch-ambient.py` (tự lọc licence + ghi `CREDITS-src.md`).

### Pipeline gia công (`tools/process-ambient.sh` → `process-ambient.py`)

decode mono 44.1k → chọn cửa sổ 60s (RMS gần median + khớp đầu/đuôi, tránh nổ lách) →
crossfade equal-power 1.5s → loudnorm -16 LUFS (2-pass tuyến tính → dynamic → volume+alimiter)
→ encode OGG q5 → **peak-loop** (decode > -0.5 dB → hạ gain, encode lại — chống vorbis
overshoot) → **gate trên file TẠM, ĐẠT mới move vào data/ambient/** (trượt → thử ứng viên kế
→ khôi phục bản cũ → sinh lại procedural fallback).

Gate: `seam_step ≤1.6` (click test thật) · seam_rms 0.10–2.0 (join yên OK, chặn join ồn) ·
lufs -18…-14.5 · peak ≤0 dB · phổ theo nhóm (sea mid≥18%, stream midhi≥50%, rain mid≥25%,
forest mid≥8%, fire mid≥5% + crest≥10 dB).

### Kết quả — 5/5 file thật ĐẠT (proc_exit=0, không cần fallback)

```text
rain    60.0s  lufs=-16.3  peak=-0.9  step=0.52  lo/mid/hi=50.0/36.6/11.8  ← "Rain on leaves" (CC BY 4.0, Gravity Sound)
sea     60.0s  lufs=-16.8  peak=-0.8  step=0.74  lo/mid/hi=11.8/68.5/18.4  ← "Oceanwavescrushing" (CC BY 3.0, Luftrum)
forest  60.0s  lufs=-16.7  peak=-0.9  step=0.23  lo/mid/hi= 3.0/57.0/38.9  ← "Royal Natal dawn chorus" (CC BY 4.0, British Library)
stream  60.0s  lufs=-16.1  peak=-1.0  step=0.13  lo/mid/hi= 4.3/41.9/47.2  ← "Water flowing pouring trickling" (PD, stephan)
fire    50.4s  lufs=-16.4  peak=-1.0  step=0.33  lo/mid/hi=33.6/62.8/ 3.4  ← "WWS Bonfireburning" (CC BY 4.0, Work With Sounds)
tổng 3.30 MB · chênh loudness 0.7 LU · không file nào vượt -0.8 dBFS
```

### App: thay file + credits (code thêm)

- `scan_extras()` quét `data/ambient/*.ogg` mỗi lần mở panel: file **cùng tên catalog** →
  thay bản mặc định; file lạ → hiện thêm dòng ở panel (nhãn = tên file).
- Dòng **"Nguồn âm thanh…"** → TextViewer đọc `data/ambient/CREDITS.md`
  (bảng attribution CC-BY — **stage vào APK**, bắt buộc khi phân phối).
- Verify mở rộng: **92/92 PASS** (dir stub, discovery, extra play, credits).

### Build lại

`V1.3-real-20261110` (marker mới → thiết bị extract lại bundle): BUILD_EXIT=0,0 lỗi Kotlin,
V-PACK PASS, 7z chứa 5 OGG thật + CREDITS.md, không WAV.
APK: `deploy/apk/koreader-android-arm64-V1.3-real-20261110.apk` (md5 e9f47d76…)
— APK V1.2-ambient trước đó (procedural) đã lỗi thời.
**Pending:** test trên máy (adb vẫn trống) — đặc biệt nghe thật5 file, tai người chấp nhận chất lượng.
## GIAI ĐOẠN 3 — KIỂM THỬ (2026-11-10)

### Verify host — output thật

```text
V1_SYNTAX_OK (patches + settings + my_ai + vlcplayer + ambientsound)
MY_AI_VERIFY_OK        exit=0
VLCPLAYER_VERIFY_OK    exit=0
V1DEFAULTS_VERIFY_OK   exit=0
AMBIENT_VERIFY_OK      passed=83 failed=0
tổng: exit=0
```

Nhóm case chính của AMBIENT (83): JNI create/loop/setVolume clamp/release idempotent ·
exception Java → clear (không treo JNI) · thiếu method/path rỗng · guard Android ·
panel đủ 9 dòng + cập nhật ▶/○ · mixer 3 kênh · setMaster áp mọi kênh ·
scheduleIn 1800s/hết giờ→dừng+thông báo/unschedule · preset round-trip + set-on đúng + max 8 +
backup ngày · state chia sẻ 2 instance · vlcplay play() gọi stop ambient · UIManager:quit→dừng audio.

### Build APK

```text
BUILD_EXIT=0, grep '^e: ' = 0, BUILD SUCCESSFUL in 38s
APK: koreader/koreader-android-arm64-v2026.07.2-316-g904011670_2026-11-07.apk (63.95 MiB,
     sha256 923ed9dd…, signature v1v2v3 verified)
V-PACK: deploy-version.txt = V1.2-ambient-20261110 · koreader-deploy.7z = CÓ → PASS
7z trong APK chứa: plugins/ambientsound.koplugin (3 file) + data/ambient/*.ogg (5) ·
     KHÔNG có .wav / settings.lua / prompts_user.lua
LỖI BUILD GẶP & FIX: lệnh make phải chạy từ `koreader/` (không phải `reader/`) →
     sai chỗ báo "No rule to make target 'update'" (đã ghi vào AGENTS.md).
```

### CHƯA CHẠY (chờ cáp — adb devices trống)

- Toàn bộ kiểm thử §5 trên máy Samsung: phát thật, loop, volume, pause/resume, sleep timer,
  chuyển trang khi phát, đóng/mở menu PLAY, đóng/mở sách, xung đột video/TTS, CPU/RAM,
  hồi quy V1 (V-PACK device, patch không lỗi `Patching failed`).
- APK V1.2-ambient này **chưa cài đặt/đánh giá trên thiết bị** — chỉ build + verify host.

---

## GIAI ĐOẠN 3B — TEST TRÊN MÁY THẬT (2026-11-11, WiFi adb SM-A546E)

Kết nối: `adb connect 192.168.1.17:36411` · nền ghi lỗi:
`adb shell nohup logcat -v time -f /sdcard/keep.log -r 2048 -n 3 &` (bắt buộc — crashReport
tự `logcat -c` sau khi dump).

### Battery — output thật (PASS)

| Case | Kết quả |
|---|---|
| Cài + boot | `V1.3.4-real-20261111` extract ✓ · `Patching failed=0` ·0 FATAL |
| Menu tab Chức năng | đúng thứ tự: live/chọn file/stream/**Âm thanh/Hẹn giờ ngủ**/hướng dẫn |
| Panel | đủ10 dòng, glyphs ○/▶/■, tiếng Việt đúng |
| Bật Mưa | logcat `ambientsound: playing rain` · **`dumpsys audio`: `MediaPlayer state:started` u/pid app, mono44100** |
| Mixer | thêm Biển → **2× `state:started`**, `playing sea` |
| Volume | SpinWidget 70%→60% → panel phản ánh + setVolume JNI không lỗi |
| Sleep timer | dialog5 lựa chọn →15' → "đang còn15 phút" (dialog+panel) → "Tắt hẹn giờ" ✓ |
| Preset | lưu "deno" → file `data/ambient_presets.lua` **sạch cú pháp** đúng cấu trúc set → **restart app → "Tải: deno" vẫn hiện → Tải → 2 player** |
| Credits | TextViewer hiện bảng5 file + licence CC-BY + URL Commons ✓ |
| Background | đóng panel + lùng folder DCIM → vẫn2 player started |
| Conflict vs live | "Xem live" → `VideoPlayerActivity` phát stream VTV, **ambient=0** (pluginshare stopAll) |
| Quit | menu ☰ → Thoát → **pidof rỗng + audio started=0** (hook `UIManager:quit`) |
| RAM | Native Heap ~31MB, Dalvik Pss ~0.7MB (bình thường) |
| V1 hồi quy | tab VLC/số item cũ giữ nguyên · MyAI/VLC/defaults verify host PASS |

### 4 bug CHỈ lộ trên máy — fix + test regression (verify 92→98)

1. `main.lua:78 lfs.dir` — **LuaFileSystem trả (iterator, dir_obj)**, pcall chỉ giữ1 →
   `"directory metatable expected, got nil"` ngay khi mở panel. Fix: giữ đủ + bọc pcall.
2. `jniplayer.lua` — phải `env[0].FindClass(env, …)` (env = `JNINativeInterface**`,
   2 lần deref, giống `android.lua`); verify fake JNIEnv hồi đó **làm phẳng1 tầng** → host
   PASS máy FAIL. Fix code + fake 2 tầng (giờ reproduce được).
3. `showTimerDialog/showPresets` — `for _, m in ipairs` **shadow gettext `_`** (biến `_` =
   index số) → `attempt to call local '_' (a number value)`. Fix `_i`; host lọt vì verify
   chưa gọi2 hàm này → thêm test.
4. Preset serializer **`},,`** (concat phẩy thừa) → file sai cú pháp → mất preset sau
   restart. Fix + verify phải **dofile đọc lại file vừa ghi** (substring-check lọt).

→ APK cuối: **`koreader-android-arm64-V1.3.4-real-20261111.apk`** (md5 e1271472…, đã cài
máy, chạy sạch). Verify host gộp: `V1_SYNTAX_OK + MY_AI + VLCPLAYER + V1DEFAULTS + AMBIENT98`, exit=0.

### CHƯA test / giới hạn

- Nghe tai người5 file Commons (user) · hẹn giờ15' chờ thật · **màn hình tắt** (không
  foreground service — nếu mất âm thanh khi tắt màn hình → việc V2 kế tiếp là service/keep-awake).
- Chưa test đọc sách + lật trang liên tục khi phát (background đã test ở mức duyệt folder);
  xung đột TTS.

### NGHIỆM THU V2 — ĐÓNG (2026-11-11, user)

- **Tắt màn hình vẫn phát âm thanh** (kiểm bằng "suối") — SM-A546E không cần
  foreground service (máy khác có thể khác → nếu fail → V3b service).
- **Hẹn giờ tắt OK** (hết giờ → dừng + thông báo) · nghe5 file đạt.
- Điều kiện §7 (mục tiêu V2): panel PLAY ✓ · vừa đọc vừa nghe ✓ · chức năng cốt lõi ổn ✓ ·
  không phá V1 (verify hồi quy PASS) ✓ · không lỗi/crash đã biết (4 bug đã fix, log sạch) ✓ ·
  có kết quả test thực tế (bảng trên + xác nhận user) ✓ → **V2 ĐÓNG**.

### Giới hạn còn tồn tại

1. Phát khi màn hình tắt / KOReader bị hệ thống giết (không có foreground service) — chưa đảm bảo.
2. Chưa có auto-resume sau khi đóng video (phải bật lại tay) — video activity không trả callback.
3. Âm tổng hợp thủ tục — chất lượng "đủ nghe", không bằng bản thu thật (có thể thay OGG
   bằng file thật cùng tên trong `data/ambient/` mà không sửa code).
4. Chưa test xung đột TTS (nếu máy có feature TTS) + audio focus với app ngoài.

---

