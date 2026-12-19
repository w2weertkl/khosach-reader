# KHAOSAT — Delay nét bút KOReader cao hơn trình đọc gốc trên Tab8C (2026-11-26)

> **Mục đích:** giải thích vì sao nét bút trong KOReader (proto-viettrang) trễ hơn trình đọc gốc
> (NeoReader/kreader) trên Onyx Boox Tab8C, dựa trên **bằng chứng thật** (code + APK bóc + máy đang chạy).
> Từ khoá do chủ dự án lấy từ Claude: `onyxsdk-pen` · `refresh màn hình e-ink` → `stroke prediction`.
> **Kết quả: cả 3 từ khoá đều đúng + có nguyên nhân thứ 4 (input pipeline Android).**
> Việc code tiếp theo: xem **`HANDOVER-DELAY-NET-BUT.md`** (root). Tài liệu này chỉ nghiên cứu, không code.

## 0. Cách lấy bằng chứng (tái lập được)

| Nguồn | Cách lấy |
|---|---|
| APK trình đọc gốc | `adb exec-out cat /system/app/kreader2-release/kreader2-release.apk > kreader.apk` (106MB, `adb pull` fail im lặng → dùng `exec-out cat`) → `unzip classes*.dex` → `strings -a` dò method/class name |
| Pen SDK thật | `curl http://repo.boox.com/repository/maven-public/com/onyx/android/sdk/onyxsdk-pen/1.5.9/onyxsdk-pen-1.5.9.aar` (repo công khai, Notable cũng dùng) → `classes.jar` + `jni/arm64-v8a/libonyx_pen_touch_reader.so` |
| Framework Tab8C | `adb exec-out cat /system/framework/framework.jar` → parse dex (class/method list: `android.view.View`, `android.onyx.ViewUpdateHelper`) |
| Config refresh đang chạy | `adb shell dumpsys oec_service` → `EACAppConfig:<package>{...}` JSON |
| Máy đang chạy | `logcat` (tag `EPD`/`KOReader`/`SDM`), `TestActivity` của KOReader, `getevent -pl`, `ls -lZ /dev/input/` |

## 1. Nguyên nhân #1 — `onyxsdk-pen`: **firmware vẽ mực thay vì app vẽ** (lớn nhất)

Trình đọc gốc bundle `com.onyx.android.sdk:onyxsdk-pen`:

- Bằng chứng trong APK kreader: `classes11.dex` chứa **169 string** của SDK (`TouchHelper`, `RawInputCallback`,
  `RawInputReader`, `openRawDrawing`…) + `loadLibrary("onyx_pen_touch_reader")`; lib thật có sẵn ở
  **`/system/lib64/libonyx_pen_touch_reader.so`** (APK không tự bundle lib).
- **`TouchHelper.setRawDrawingEnabled(true)`** → firmware/SurfaceFlinger tự vẽ stroke lên panel.
  SDK doc (Onyx-Pen-SDK.md) nói rõ: *"Set true, you enter scribble mode, and **the screen will not refresh**"*
  → trong lúc viết **không có chu kỳ refresh màn hình nào**, mực hiện do firmware → độ trễ cảm nhận ≈ 0.
  Bằng chứng kreader dùng thật: string log `"onActivityWindowFocusChangedEvent setRawDrawingEnabled false"`
  nằm trong **dex app** (`classes12.dex`).
- SDK có **raw input reader**: `RawInputReader.nativeRawReader` (JNI) + string `"/dev/input/event%d"`
  trong `libonyx_pen_touch_reader.so` → đọc **trực tiếp evdev, bypass Android InputDispatcher**.
  *Chưa xác nhận kreader bật chế độ này lúc chạy* (mặc định có thể vẫn nhận MotionEvent) — ghi nhận là khả năng.
- **App bên thứ 3 cũng làm được**: Notable (`github.com/Ethran/notable`) build bằng
  `onyxsdk-pen:1.5.9` + `repo.boox.com` (maven, `allowInsecureProtocol`) → chứng minh SDK dùng được cho app không phải system.
- **Ràng buộc đã biết** (`billtt/boox-riddle-diary/CLAUDE.md`, test trên Note X2): trên một số firmware
  callback pen chỉ chạy với `TouchHelper.create(view, FEATURE_APP_TOUCH_RENDER, cb)`; *app system (Notes) vẽ mực
  hardware qua đường system-level **không** reach được bằng public API onyxsdk-pen*. → Chưa thử trên Tab8C, phải test.

**KOReader hiện tại** (ngược lại): bút → kernel → Android InputDispatcher (MOVE bị gộp theo vsync →
`base/ffi/input_android.lua:184-195` phải mở rộng history) → `AInputQueue` → Lua poll → render →
**blit toàn màn hình** (`base/ffi/framebuffer_android.lua:93-146`, chép ~10MB RGBA 1404×1872 mỗi frame)
→ system refresh. **App tự vẽ mực từng frame, không có lớp mực firmware.**

## 2. Nguyên nhân #2 — `refresh e-ink`: KOReader trên Tab8C **không kiểm soát được waveform**

**Phát hiện quan trọng nhất — xác nhận bằng 3 nguồn độc lập:**

1. `koreader/platform/android/luajit-launcher/.../device/DeviceInfo.kt` **không có entry `tab8c`**
   (chỉ có `ONYX_TAB_ULTRA*`, `ONYX_TAB_X_C`) → `else -> Id.NONE` (`DeviceInfo.kt:746`) →
   `EPDFactory.kt:214` → **`FakeEPDController`** → `getPlatform()="none"` →
   `Device.kt:17` `hasEinkSupport=false`.
2. Trên máy thật: `TestActivity` in **"Unsupported device"**; `logcat -b all` **không bao giờ** có dòng
   `requested eink refresh` (grep toàn bộ buffer = 0).
3. Hệ quả code — `base/ffi/framebuffer_android.lua:148-160`: `has_eink_screen=false` →
   `refreshFullImp`/`refreshPartialImp` **chỉ blit, không gọi `android.einkUpdate`** →
   KOReader **không gửi bất kỳ waveform nào** (không DU, không GC16, không REAGL).

→ Refresh màn hình do **hệ thống Boox tự quyết** theo config EAC (thực tế lấy từ `dumpsys oec_service`):

| | `org.koreader.launcher` | `com.onyx.kreader` |
|---|---|---|
| refreshConfig.enable | **true** (system quản lý) | **false** (app tự lái) |
| refreshModeIndex (alias) | `refresh_mode_3` (`new_speed`) | `refresh_mode_4` |
| updateMode / turbo / antiFlicker | 2 / 5 / 21 | 0 / 0 / 10 |
| gcInterval / animationDuration | 20 / 50 | 20 / 50 |

Trong khi **kreader tự lái refresh bằng SDK**: `enterScribbleMode` + `SCHEME_SCRIBBLE` +
`enableA2ForSpecificView` + `setEpdTurbo(100)` + `refreshScreenRegion(UpdateMode.ANIMATION_MONO)`
→ waveform **A2/DU-fast theo vùng viết**. Framework Tab8C còn có hidden API sâu hơn (đã verify trong
`framework.jar`): `android.view.View.startStroke / addStrokePoint / finishStroke / penUp /
handwritingRepaint / setScreenHandWritingRegionLimit / setScreenHandWritingPenState / setDisplayScheme /
setEpdTurbo` → **stroke vẽ ở tầng framework/hardware**.

> Lưu ý: KOReader **có sẵn** code gọi `View.refreshScreen(x,y,w,h,mode)` qua reflection
> (`QualcommEPDController.kt:37-70`) nhưng chỉ chạy khi `DeviceInfo` match thiết bị → trên Tab8C không chạy.
> `preventSystemRefresh()` gọi `View.setWaveformAndScheme` — method **không tồn tại** trên framework Tab8C
> (đã grep 0 hit) → ném exception nhưng **được catch, return false, `requestEpdMode` vẫn chạy tiếp**.
> `View.refreshScreen(I,I,I,I,I)` **có thật** → đường reflection khả dụng, chỉ cần bật device entry
> (và test giá trị `mode` — chưa chắc khớp hằng số Qualcomm, xem handover).

## 3. Nguyên nhân #3 — `stroke prediction`: SDK có, KOReader **chưa có**

- kreader/SDK: `NeoPenRender.getPredictPoint() / resetPredict()`, `NeoPenRenderWrapper.appendPredictPenResult()`,
  `NeoPenResult.getPredictionInk()`; trong dex kreader: `composePredictPenResult`, `getPredictionInk`,
  `composeRealPenResult` → **vẽ trước đoạn dự đoán**, correction khi điểm thật tới.
- Android chuẩn: `androidx.input.motionprediction.MotionEventPredictor` — Notable dùng
  (`OpenGLRenderer.kt:160,188`) kèm `view.requestUnbufferedDispatch(event)` (bỏ gộp MotionEvent).
- KOReader: **không có**. `proto-viettrang/viettrang.koplugin/viewlayer.lua:273-278` chủ động khẳng định
  *"KHÔNG lookahead → không lag khi kéo"* — mục đích ban đầu là **loại smoothing-lookahead** (tránh méo nét),
  **không phải** anti-prediction — nhưng thực tế kết quả là nét chỉ vẽ đúng những gì đã nhận.

## 4. Nguyên nhân #4 (phụ) — input pipeline Android

- Nguồn dữ liệu **không chậm**: bút Wacom I2C **482Hz** ở kernel (đo V3.7, `getevent -lt`,
  `onyx_emp_Wacom I2C Digitizer`, `ABS_PRESSURE 0–4095`).
- KOReader nhận qua `InputDispatcher` chuẩn: MOVE bị **gộp theo vsync** (mất ~1 khung hình) rồi mới giao
  → `base/ffi/input_android.lua:184-195` mở rộng history (**không mất điểm**, chỉ trễ chờ dispatch) → Lua poll.
- Trình đọc gốc qua `TouchHelper`; SDK có native reader đọc evdev trực tiếp
  (`/dev/input/event*` trên máy là `crw-rw-rw-`, context `input_device`).
  *Shell ghi evdev bị SELinux deny (`sendevent` → Permission_DENIED) — app (`untrusted_app`) có bị deny
  chưa test.* → xem handover, mục test.

## 5. Số liệu đã có / chưa có

| Hạng mục | Số liệu | Nguồn |
|---|---|---|
| Paint cost (app-side) | **1.8–7.4ms**/paint (sách 81 nét 2.4–3.2ms, trang 0 nét 0.31ms) | `ADB-TEST.md` V3.9 — **không phải bottleneck** |
| Tần suất bút ở kernel | **482Hz** (ngón 90Hz) | `ADB-TEST.md` V3.7 |
| Config refresh 2 app | bảng mục 2 | `dumpsys oec_service` thật trên máy |
| Pen-to-panel (bút → mực hiện) | **CHƯA ĐO ĐƯỢC** | xem dưới |

**Chưa đo được pen-to-panel trực tiếp** — lý do kỹ thuật: `sendevent` vào `/dev/input/event3` bị SELinux
deny cho shell; không có cách inject MotionEvent có `TOOL_TYPE_STYLUS` bằng `input` (chỉ inject được finger).
Muốn có số chênh lệch cứng cần **bút thật** + 1 trong 2 cách:
1. `getevent -lt /dev/input/event3` ghi timestamp điểm chạm (pen down/move) + đồng thời
   `logcat -v epoch` bắt dòng refresh của hệ thống (`SDM update_to_display`, tag `EPD`) → Δ = input→panel;
   lặp lại cho cả 2 app, cùng 1 kiểu thao tác.
2. Quay camera chậm (240fps) màn hình + đồng hồ, đếm frame — chính xác nhất nhưng nặng.

> Kết quả đo sẽ là cơ sở để chốt thứ tự ưu tiên trong `HANDOVER-DELAY-NET-BUT.md`.

## 6. Bằng chứng phụ khác (đã verify, dùng khi code)

- `android.view.View` trên framework Tab8C **có**: `refreshScreen(I)`, `refreshScreen(I,I,I,I,I)`,
  `setEpdTurbo(I)`, `setDisplayScheme(I) -> Z`, `startStroke(...)`, `addStrokePoint(...)`,
  `finishStroke(...)`, `penUp()`, `handwritingRepaint(View,I,I,I,I)`,
  `setScreenHandWritingRegionLimit(...)`, `getPenState()`, `setStrokeStyle/Color/Width` →
  QualcommEPDController reflection **có target thật** (trừ `setWaveformAndScheme` = không có, xem mục 2).
- `android.onyx.ViewUpdateHelper` có `collectPenMove/collectPenUp/mergeDisplayUpdate/applyAppScopeUpdate`
  → framework Boox quản lý update theo app-scope (chính là thứ đang áp cho KOReader).
- Notable build được trên Boox bằng: `onyxsdk-pen:1.5.9`, `onyxsdk-device:1.3.7`, `onyxsdk-base:1.8.10`,
  maven `http://repo.boox.com/repository/maven-public/`, `allowInsecureProtocol`, cần `enableJetifier=true`
  (SDK kéo Android Support Library cũ) + `packagingOptions.jniLibs.pickFirsts` cho `libc++_shared.so`
  (trùng giữa `onyxsdk-pen` và mmkv).
- Điểm mực KOReader: pen channel `id=viettrang` **LIVE=RAW** (hợp đồng P3) → phần render live
  **không** add delay; số đo V3.9 xác nhận. ⇒ delay cảm nhận nằm ở **e-ink refresh + input pipeline + thiếu prediction**,
  không phải do smoothing nét bút.

## 7. Kết luận & chuyển giao

Delay cảm nhận = **firmware-không-vẽ-mực** (KOReader tự render + blit) + **system-managed refresh thay vì
scribble/A2-theo-vùng** + **thiếu stroke prediction** + **(+ ~1 khung gộp InputDispatcher)**.
Paint cost đã đo là vài ms → **không cần tối ưu Lua render**.

→ **Việc code tiếp theo, phương án + rủi ro + test: `HANDOVER-DELAY-NET-BUT.md` (root).**
