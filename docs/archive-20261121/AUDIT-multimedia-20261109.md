# AUDIT — MULTIMEDIA PLAYER STANDARDIZATION (KOReader)

- Ngày: 2026-11-09
- Phạm vi: **Audit chỉ-đọc** (không sửa file sản phẩm, không đổi backend, không đụng VOS patches)
- Nguồn bằng chứng: đọc code thật (`koreader/`), logcat thiết bị SM-A546E (buffer 09:55–13:54),
  probe HTTP trực tiếp `yt.mdsboox.shop`, `classes.jar` của `libvlc-all-3.6.4`
- Phiên test trong log: 12:33 (mp3) · 12:37 (stream `/tv`, có xoay máy) · 13:40:57 (sample.mp4)

---

## 1. KIẾN TRÚC HIỆN TẠI — **VERIFIED**

```
[UI KOReader]
 ├─ Tab "Chức năng" ── deploy/settings/{filemanager,reader}_menu_order.lua
 │    (order["KOMenu:menu_buttons"] += "vlcplayer"; icon play.svg từ /sdcard/koreader/icons/)
 ├─ menu_items.vlcplayer_* ── deploy/plugins/vlcplayer.koplugin/main.lua (addToMainMenu)
 ├─ bấm giữ file (FileManager) ── FileManager:addFileDialogButtons("vlcplayer", …)
 │    (chỉ hiện khi Settings → Show unsupported files BẬT — file_filter của FileManager
 │     = DocumentRegistry:hasProvider, file media bị ẩn mặc định)
 └─ PathChooser (tab → "Chọn file để phát…") — filter riêng, thấy file media kể cả khi FM ẩn
        │
        ▼
vlcplayer:play(target) ── require("android").playMedia(path)      [assets/android.lua]
        │  JNI: callBooleanMethod(clazz, "playMedia", "(Ljava/lang/String;)Z")
        ▼
MainActivity.playMedia()  ── [LuaInterface.kt]  (copy pattern openLink)
        │  Intent(this, VideoPlayerActivity::class.java) + extra "media"
        ▼
VideoPlayerActivity (exported=false, configChanges=orientation|screenSize|…, sensor)
 ├─ SurfaceView trong FrameLayout (khởi tạo MATCH_PARENT + Gravity.CENTER)
 ├─ LibVLC(this, ["--network-caching=1500"])          ← backend: libvlc-all 3.6.4 (AAR)
 ├─ MediaPlayer(libVLC); vout.setVideoView(surface)
 ├─ vout.attachViews(OnNewVideoLayoutListener → container.post{setVideoSize → updateVideoLayout})
 ├─ Uri: path chứa "://" → Uri.parse, ngược lại Uri.fromFile
 ├─ media.setHWDecoderEnabled(true, false)   ← HW decode video, audio mặc định (AudioTrack)
 └─ play(); KHÔNG setEventListener; KHÔNG controls; Back → finish → onDestroy → releasePlayer()
```

| Hạng mục | Trạng thái | Đánh giá |
|---|---|---|
| Đăng ký tab Play | order file + plugin | **VERIFIED** |
| Entry point | `android.playMedia` → JNI → Intent | **VERIFIED** (code + `playMedia` có trong dex/manifest APK) |
| Surface | SurfaceView (không TextureView/WebView) | **VERIFIED** |
| Video decoder | libvlc: MediaCodec HW (video) + fallback avcodec | **VERIFIED** (code `setHWDecoderEnabled(true,false)`) |
| Audio output | libvlc aout Android (AudioTrack) | **VERIFIED** (runtime: mp3/mp4 có tiếng) |
| Fullscreen | theme NoActionBar + FLAG_KEEP_SCREEN_ON; **KHÔNG FLAG_FULLSCREEN** | **VERIFIED** — status bar vẫn thấy (WM insets `statusBars initiallyVisible`) |
| Orientation | `SCREEN_ORIENTATION_SENSOR` (code + manifest) | **VERIFIED** |
| Back/Close | default `finish()` → `onDestroy` → `releasePlayer()` (detach→stop→release, nullify) | **VERIFIED** — idempotent |
| Live stream | cùng đường `playMedia`, `Uri.parse`, HLS do libvlc tự xử lý | **VERIFIED** |
| Error handling | try/catch → `Log.e` + `finish()` (không có UI báo lỗi) | **VERIFIED** |
| Logs | `Log.i "playing:"`; **không đăng ký MediaPlayer.Event** | **VERIFIED** |

---

## 2. NGUYÊN NHÂN B1 — VIDEO LỆCH GÓC DƯỚI-TRÁI

**Bằng chứng (VERIFIED):**
- Phiên 13:40:57: window `req=1080x2340` (portrait), `surfaceChanged (1080,2110)` = SurfaceView **full màn hình**, display `ROTATION_0` suốt phiên (không xoay).
- **Không có lần resize nào trong BẤT KỲ phiên nào** (không có `surfaceChanged` thứ 2 / `BLAST update` thứ 2 cho SurfaceView) → **cơ chế aspect-fit của app KHÔNG BAO GIỜ áp dụng** → surface nguyên trạng full-screen 1080×2110.
- Code (`VideoPlayerActivity.kt`):
  - Dòng 98: `updateVideoLayout()` **return sớm khi `container.width==0` và KHÔNG retry** — callback đầu tiên mà mất là mất vĩnh viễn (video không đổi → không có callback thứ 2).
  - Dòng 118–121: `onConfigurationChanged` dùng `container.post{}` — chạy **TRƯỚC** lần layout mới sau khi xoay → dimensions cũ.
  - Chỉ có MỘT nguồn gọi layout = listener; không có `OnLayoutChangeListener` nào bắt sự kiện layout thật.

**Đánh giá:** **PARTIALLY VERIFIED**
- **VERIFIED:** vòng phản hồi layout (surface chưa bao giờ được resize theo video) — đây là khiếm khuyết chính, giải thích vì sao không căn giữa/không letterbox.
- **UNVERIFIED (cần `--vvv`):** vout nào đang chạy (HW `android-display` hay GL `android-opaque`) và phép tính placement phía VLC. Triệu chứng "anchor góc dưới-trái" **phù hợp** với path GL (viewport gốc GL ở dưới-trái) khi size/viewport không đúng — nhưng đây là suy luận, chưa chứng minh.
- **Không phải:** sai số hệ thống tọa độ KOReader (framebuffer không can thiệp vào Activity này) — đã loại (log window/surface đúng tọa độ portrait).

---

## 3. NGUYÊN NHÂN B2 — STREAM ĐEN MÀN HÌNH

**Bằng chứng (VERIFIED):**
- `GET https://yt.mdsboox.shop/tv` → `content-type: audio/x-mpegurl`, body = **playlist HLS thật** (`#EXTM3U` → `https://yt.mdsboox.shop/hls/live.m3u8`).
- Playlist trong = HLS v3, segment `.ts` relative; `HEAD h3339_s_00010.ts` → **HTTP 200, `video/mp2t`, không cần cookie/auth** (qua Cloudflare, không chặn).
- Probe segment: **MPEG-TS hợp lệ + H.264** (SPS type7 / PPS type8 / IDR type5 có mặt; các "dấu hiệu H.265" là false-positive do nhầm slice H.264) → **nằm trong tập codec libvlc hỗ trợ**.
- Phiên 12:37:17: `playing: https://yt.mdsboox.shop/tv` + `VLC/JNI/VLCObject: JNI interface loaded` — playback **đã khởi động**; không có lỗi app/network/TLS trong khung giờ đó (chỉ warning `libc vendor.perf` vô hại).

**Kết luận:**
- **REFUTED (loại trừ):** "URL là trang HTML nên decoder không chơi được" — **Sai**, đây là media URL trực tiếp.
- **REFUTED:** codec không hỗ trợ, auth/CORS/TLS bị chặn — **không có dữ kiện**.
- **PARTIALLY VERIFIED:** lỗi nhiều khả năng nằm ở (i) mở/decode live thất bại **im lặng**, hoặc (ii) cùng họ với B1 (render ra ngoài vùng nhìn thấy → đen), hoặc (iii) latency start live. **Không phân biệt được** vì: toàn bộ buffer chỉ có **1 dòng log VLC** (verbosity mặc định quá thấp) và app **không có MediaPlayer.Event listener** → mọi lỗi backend đều im lặng.
- **Khả năng thiếu hụp XÁC NHẬN (missing capability):** app không có đường surfacing lỗi nào (không toast, không dialog, không listener) → "màn hình đen + không thông báo" là hành vi được thiết kế-tác-nghiệp chứ không chỉ là bug.

**BLOCKED cho kết luận cuối:** cần 1 lần chạy chẩn đoán với `--vvv` + listener log (đó là thay đổi code → thuộc phase thực hiện, không làm trong audit).

---

## 4. NGUYÊN NHÂN B3 — LỖI ORIENTATION SAU KHI VỀ THƯ VIỆN

**Bằng chứng (VERIFIED):**
- Player dùng `SCREEN_ORIENTATION_SENSOR`; **display THẬT SỰ xoay** trong phiên stream: `12:37:29 rotationForOrientation(orient=SENSOR, last=ROTATION_90)` và `12:37:52 last=ROTATION_90` → máy đang landscape khi video phát.
- Về lại KOReader: `13:41:03.200 rotationForOrientation(orient=NOSENSOR, last=ROTATION_0)` — MainActivity áp lại portrait; `handleResized … configChanged=false` (không có thay đổi config nào khi quay lại).
- **Đường hồi phục DUY NHẤT** của KOReader: handler `APP_CMD_CONFIG_CHANGED` — `frontend/device/android/device.lua:160-175`: chỉ `screen:resize()` + broadcast `SetDimensions/ScreenResize` **khi `android.screen.width/height` khác giá trị mới**.
- **Cache chết:** `android.screen.width/height` chỉ được gán **MỘT LẦN lúc khởi động** (`assets/android.lua:2051-2052`) và **không có chỗ nào ghi lại** (grep toàn repo: 0 writer khác; `screen:resize()` không đụng tới). Handler cũng không cập nhật cache sau khi resize.
- **Runtime:** dòng log `Resizing screen to` **KHÔNG BAO GIỜ xuất hiện** trong toàn bộ buffer, dù display đã xoay thật → **đường hồi phục chưa từng chạy resize trong bất kỳ lần xoay nào**.
- Pattern người dùng xác nhận bằng log: KOReader thoát-sạch (exit code 0) + mở lại **3 lần** (12:35:54, 12:36:31, 13:41:06) đúng như "bắt buộc thoát ra rồi vào lại".

**Đánh giá:** **PARTIALLY VERIFIED**
- **VERIFIED:** (a) player gây xoay display thật khi KOReader đang nền; (b) đường hồi phục KHÔNG hoạt động thực tế; (c) cache `android.screen.*` stale — defect code thật; (d) cần restart để hồi phục.
- **UNVERIFIED (2 ứng viên, CẢ HAI đều là defect):**
  1. Android trì hoãn/not deliver `CONFIG_CHANGED` cho Activity đang STOPPED → handler không chạy;
  2. Handler chạy nhưng so sánh cache stale (hoặc getter không nhạy xoay) → nhánh resize bị skip (log nằm TRONG nhánh nên không thấy).
  → Phân biệt cần 1 dòng print chẩn đoán (thay đổi code → phase sau).
- **Không phải:** do player không "trả lại" orientation — hệ thống tự áp lại `NOSENSOR` khi MainActivity resume (đã thấy trong log); player không cần capture/restore thủ công nếu đường hồi phục của KOReader lành.

---

## 5. SPEC PLAYER CHUẨN — SO VỚI HIỆN TRẠNG (gap = VERIFIED, đối chiếu code)

| Yêu cầu | Hiện tại | Đánh giá |
|---|---|---|
| **2 loại nguồn** LOCAL_VIDEO / LIVE_STREAM | cùng 1 nhánh `playMedia`, phân biệt bằng `://` | **Có** (thiếu phân loại state) |
| Play/Pause/Stop/Volume/Mute/Fullscreen/Back | **chỉ có Back**; không có UI điều khiển nào | **THIẾU toàn bộ** |
| Seek bar, thời gian, ±skip, xử lý hết file | không có; **không có Event listener → ENDED không được bắt** (hết video = đứng hình/đen tới khi Back) | **THIẾU** |
| LIVE indicator, trạng thái kết nối, Reconnect, Stop | không có; chỉ `--network-caching=1500` | **THIẾU** |
| Lỗi hiển thị cho người dùng | try/catch lúc khởi động; lỗi runtime = im lặng | **THIẾU** |

## 6. MÔ HÌNH TRẠNG THÁI (D) — hiện trạng + đề xuất

- Hiện tại: **không có state model** (trạng thái thật nằm trong libvlc, app không biết, UI không phản ánh) — **VERIFIED (vắng mặt)**.
- Đề xuất (cho phase thực hiện): `IDLE → LOADING → PLAYING ⇄ PAUSED → STOPPED | ENDED | ERROR`,
  mỗi transition kèm cleanup resources; UI chỉ vẽ từ state thật (nguồn: MediaPlayer.Event listener).
  Legal: `LOADING→PLAYING|ERROR`; `PLAYING→PAUSED|STOPPED|ENDED|ERROR`; `PAUSED→PLAYING|STOPPED|ERROR`;
  `STOPPED/ENDED/ERROR→IDLE` (sau cleanup). Cleanup idempotent.

## 7. HỢP ĐỒNG LIFECYCLE (E) — đối chiếu hiện trạng

| Hạng mục contract | Hiện tại | Đánh giá |
|---|---|---|
| Capture orientation/viewport trước khi mở | **không làm** (tin vào manifest `NOSENSOR` của MainActivity) | thiếu (chấp nhận được nếu B3 sửa) |
| Init resources + surface | có (onCreate) | **VERIFIED** |
| Close/Stop/Error/Completion → stop+release+detach | close/error → `onDestroy→releasePlayer` (idempotent ✓); **completion không xử lý**; **không stop ở onStop → audio có thể tiếp tục chạy khi bấm Home** | thiếu |
| Restore orientation + viewport + touch + quay lại view | orientation: nhờ hệ thống ✓; viewport: nhờ handler B3 **đã hỏng**; touch: KOReader tự xử lý khi resume | **phụ thuộc defect B3** |
| Idempotent cleanup | `releasePlayer` nullify sau khi release → gọi lại an toàn | **VERIFIED** |

## 8. MA TRẬN ACCEPTANCE (F) — trạng thái theo bằng chứng hiện có

| ID | Test | Trạng thái | Ghi chú |
|---|---|---|---|
| V01 | Phát MP4 local | **FAIL (có phát, sai hiển thị)** | audio+video chạy, hình lệch góc (13:40:57) |
| V02 | Hình căn giữa | **FAIL** | surface không resize (log) |
| V03 | Giữ aspect ratio | **FAIL** | như B1 |
| V04 | Play/Pause | **BLOCKED** | không có control |
| V05 | Stop + giải phóng | **PARTIAL** | có onDestroy; không nút stop; thiếu stop khi leave |
| V06 | Seek | **BLOCKED** | không có |
| V07 | Fullscreen | **PARTIAL** | thiếu FLAG_FULLSCREEN (status bar hiện) |
| V08 | Về lại thư viện | **PARTIAL** | về được nhưng dính B3 |
| V09 | Hồi phục orientation | **FAIL** | root cause #4, cần restart |
| V10 | Mở lại player không dính surface cũ | **UNVERIFIED** | mỗi lần là instance mới; chưa test lặp |
| V11 | Live stream | **FAIL** | đen màn hình; nguồn VERIFIED tương thích |
| V12 | Mất mạng + reconnect | **BLOCKED** | không có logic reconnect |

## 9. RỦI RO TƯƠNG THÍCH (Compatibility)

- **Fork divergence:** APK tự build đã sửa `android.lua`, `MainActivity/LuaInterface/Manifest`, `build.gradle`, `gradle.properties`, thêm `VideoPlayerActivity.kt` → mỗi lần upgrade KOReader phải re-apply (đã chấp nhận: OTA tắt).
- **Sửa `frontend/device/android/device.lua` (fix B3 theo đường chuẩn) = đụng module frontend upstream** → phải giữ diff nhỏ (cập nhật cache sau resize) và re-check khi merge. **Mức rủi ro: trung bình** — cân nhắc phương án thay thế-side: player tự giới hạn xoay / tự khôi phục, không đụng frontend (trade-off: kém linh hoạt hơn).
- **libvlc LGPL 2.1** — nghĩa vụ cung cấp source/thứ tự relink (đã ghi nhận từ đầu).
- **targetSdk 30 / minSdk 18:** libvlc `minSdk 17` → OK (đã build pass).
- **Không ảnh hưởng VOS patches** (audit không đụng; fix phase cũng không cần đụng).

## 10. QUYẾT ĐỊNH: **CONDITIONAL GO**

Backend (libvlc) **đủ điều kiện giữ nguyên** — không có dữ kiện nào buộc đổi backend:
phát local được, nguồn live được chứng minh nằm trong tập hỗ trợ (HLS/H.264/TS, không auth).

**4 điều kiện phải làm trước/đồng thời với implementation (không chặn GO ở mức kiến trúc):**

1. **Chẩn đoán 1 lần với `--vvv` + MediaPlayer.Event listener** để chốt B2 (và xác nhận vout HW/GL ở B1). Đây là code change nhỏ, thuộc phase sau audit.
2. **Fix B1 trong phạm vi `VideoPlayerActivity.kt`** (retry layout khi container đã layout, bắt layout-change, đúng thời điểm callback) — bounded, không đụng module khác.
3. **Fix B3** — phải chọn 1 trong 2 (quyết định thiết kế):
   - **(a)** sửa `device.lua` handler: cập nhật `android.screen.*` sau resize (+1–2 dòng, chuẩn upstream nhưng đụng frontend); hoặc
   - **(b)** side(player): không để display xoay lệch KOReader (giới hạn orientation của player / tự khôi phục) — không đụng frontend.
4. **Thêm error surfacing + state model (C/D/E)** — bắt buộc, vì "đen im lặng" chính là thiếu capability đã xác nhận.

**Không GO ngay vì:** B2 chưa chốt nguyên nhân cuối (cần log chẩn đoán), B3 cần quyết định (a)/(b).
**Không BLOCKED:** không có rào cản kiến trúc/hậu phương — toàn bộ defect nằm trong lớp glue mỏng của player + 1 handler hồi phục.

---

### Phụ lục — mốc bằng chứng chính (logcat thật)

```
12:33:03.147 I VideoPlayerActivity: playing: …RFI…mp3          ← audio chạy (mp3)
12:37:17.417 I VideoPlayerActivity: playing: https://yt.mdsboox.shop/tv
12:37:17.404 D VLC/JNI/VLCObject: JNI interface loaded.         ← DUY NHẤT1 dòng VLC trong buffer
12:37:29     V WindowManager: rotationForOrientation(SENSOR, last=ROTATION_90)  ← xoay THẬT
13:40:57.512 I SurfaceView: surfaceChanged (1080,2110)          ← surface full-screen, KHÔNG resize lại
13:41:03.200 V WindowManager: rotationForOrientation(NOSENSOR, last=ROTATION_0) ← áp lại portrait
13:41:06.235 I KOReader: Tearing down UIManager with exit code: 0 ← user thoát để hồi phục
13:41:08.343 I KOReader: framebuffer resolution: w=1080, h=2260 ← mở lại bình thường
```

Probe HTTP: `/tv` → `audio/x-mpegurl` · `/hls/live.m3u8` → TS segments `video/mp2t` 200 · segment = MPEG-TS + H.264 (SPS/PPS/IDR).
