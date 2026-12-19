# PLAN S2 — Hết delay nét bút bằng mực firmware (Tab8C) — 2026-11-27

> **Trạng thái: CHỜ DUYỆT spike A.** Chủ dự án chốt 27/11: *"S2 — tôi cần hết delay"* → plan dưới đây là
> điều kiện để bắt tay vào code (plan S2 trong `HANDOVER-PEN-FAST-REFRESH.md` ghi: *"Xong khi: plan được duyệt"*).
> **Chưa sửa 1 file code nào cho S2.**
> Nguồn: `KHAOSAT-DELAY-NET-BUT-20261126.md` §1–§7 · `PROBE-EPD-TAB8C.md` (§1–§5) · `KETQUA-PEN-FAST-20261127.md` §2.5 ·
> `HANDOVER-DELAY-NET-BUT.md` (P1–P4 lịch sử).

## 1. Mục tiêu & thước đo (Xong khi)

| # | Thước đo | Hiện tại (V1.3.67) | Mục tiêu |
|---|---|---|---|
| 1 | **pen-to-ink** (camera 240fps, 20 nét/lần, 3 lần, cùng trang/tốc độ) | **4–5/20 nét hiện chậm** (chưa có số ms khách quan — `KETQUA` §2.5 còn trống) | **0/20** — mực hiện ngay đầu bút như NeoReader |
| 2 | Dữ liệu nét | 47/47 không mất | giữ nguyên: **mọi nét vẫn vào store, `LIVE=RAW` về dữ liệu** |
| 3 | Palm guard / predict / save | 0.22s · ≤10px · 0.22s | giữ nguyên, không đổi ngưỡng |
| 4 | An toàn khi lỗi | lỗi → Noop vĩnh viễn, exit sạch | giữ nguyên (cờ riêng + gate `onyx+tab8c`) |
| 5 | Chất lượng ảnh | không ghost/kẹt/đôi mực | không nháy, không vệt thừa sau `penUp` |

Số 1 phải đo **trước và sau** (S3 gộp vào S2) — không có số thì không chốt S2 xong.

## 2. Chứng cứ mới (bóc framework + probe live 27/11)

Chi tiết bảng → `PROBE-EPD-TAB8C.md` §5. Tóm tắt:

- **GỌI ĐƯỢC** (hiddenapi `SDK, CORE-PLATFORM-API`, `PUBLIC STATIC`): `android.view.View`:
  `startStroke(FFFFFF)F` · `addStrokePoint(FFFFFF)F` · `finishStroke(FFFFFF)F` · `penUp()V` ·
  `setStrokeColor/Style` · `setScreenHandWritingPenState/RegionMode/RegionLimit/RegionExclude` ·
  `handwritingRepaint` · `setDisplayScheme` · `setEpdTurbo` · `refreshScreen`.
  Đã chạy thật trên máy: `setDisplayScheme(3)->true`, `getPenState()=0`.
- **BỊ CHẶN** (hiddenapi `BLOCKED` 0x0002): `android.onyx.inputreader.RawInputReader` /
  `RawInputCallback` (`onBeginRawDrawing`, `onRawDrawingTouchPointMoveReceived`, …) và
  `android.onyx.ViewUpdateHelper.setBrushRawDrawingEnabled` → **app thường không gọi được**.
  Không bẻ (không root, không `hidden_api_policy`) — xem §6.
- **CHƯA CÓ**: `com.onyx…TouchHelper` (onyxsdk-pen AAR) — trong app kreader, không trong app mình
  (`EpdController absent`, framework.jar chỉ có `ItemTouchHelper` của AOSP).

## 3. Ba đường — xếp theo chi phí/rủi ro

| Đường | Cơ chế | Chi phí | Rủi ro | Trạng thái |
|---|---|---|---|---|
| **A — bơm điểm vào `View.startStroke/…`** | Kotlin nhận điểm từ Lua (đã có bridge enter/ping) → gọi `startStroke/addStrokePoint/finishStroke` → **firmware vẽ mực**; input MotionEvent của KOReader **giữ nguyên** → dữ liệu không phụ thuộc firmware | Thấp: 1 file Kotlin mới + cờ + mở rộng probe `TestActivity`; **không dependency** | Firmware có vẽ cho app thường không? (chưa ai thử) | **SPIKE TRƯỚC** |
| **B — `RawInputReader` / `setBrushRawDrawingEnabled`** | firmware tự vẽ từ evdev, bỏ InputDispatcher (đúng cơ chế NeoReader) | — | **hiddenapi BLOCKED** | **LOẠI — không làm** |
| **C — thêm `onyxsdk-pen` AAR (TouchHelper)** | SDK chính chủ, `TouchHelper.create(view, FEATURE_APP_TOUCH_RENDER, cb)` + `setRawDrawingEnabled(true)` | Cao: maven `repo.boox.com` + jetifier + `packagingOptions.jniLibs pickFirsts` + **2 nguồn vẽ** | Kiến trúc, APK phình, 2 lớp mực | **Dự phòng nếu A fail** |

⇒ **Thứ tự**: A (spike) → nếu OK thì tích hợp A → nếu A fail mới cân nhắc C (hỏi lại chủ dự án vì chi phí cao).

## 4. Spike A — dựng trong `TestActivity`, KHÔNG đụng plugin / app người dùng

Harness sẵn: `TestActivity.kt` đã có `probeScribbleApis()` (auto) + `probeApplyScribble()` (cờ
`--ez penProbeApply true`), log tag **`PenProbe`**.

1. Thêm cờ **`--ez penStrokeProbe true`** → chạy chuỗi:
   `setStrokeStyle/setStrokeColor` → `setScreenHandWritingRegionLimit(view,0,0,w,h)` →
   `startStroke(x,y,…)` → `addStrokePoint` dọc 1 đường chéo cố định (20 điểm) → `finishStroke` →
   `penUp`; log **return value** từng bước + thời gian từng mốc (`SystemClock.uptimeMillis`) +
   `getPenState()` trước/sau. Kết thúc **restore** scheme=1, turbo=0, region full.
2. Quan sát trên máy (10 phút):
   - Mực **có hiện không**? Hiện đúng tọa độ đường chéo (nửa dưới màn) hay lệch?
   - Nét liền/đứt, có ghost/vệt thừa không? `penUp()` có xoá sạch không?
3. Câu hỏi bắt buộc trả lời (Q1–Q5) trước khi sang tích hợp:

| # | Câu hỏi | Cách trả lời |
|---|---|---|
| Q1 | Firmware vẽ mực cho app thường **thực sự**? | mắt thường xem spike |
| Q2 | Có cần `setScreenHandWritingRegionLimit`/`PenState` không? | thử có/không, so kết quả |
| Q3 | `penUp()` + restore có sạch (không vệt, không kẹt scheme)? | viết tiếp sau đó, lật trang |
| Q4 | Bơm điểm **đồng thời** với MotionEvent KOReader có xung đột không? | spike CÓ CỜ (chỉ flag `penStrokeProbe`), test cuối ở mục 5 |
| Q5 | Bị chặn hidden API không? | return/exception trong log (`NoSuchMethodError` = fail ngay) |

4. Đo: quay **240fps** lúc spike → đếm frame đầu mực hiện (gộp với baseline S3).

## 5. Nếu Q1–Q4 OK → tích hợp (cửa này cần duyệt file riêng)

| File (dự kiến) | Việc |
|---|---|
| `device/pen/FwInkController.kt` **(mới)** | implement `PenRefreshController`: `enter` → mở region + scheme SCRIBBLE + turbo 100; `ping` → `addStrokePoint`; `exit` → `finishStroke/penUp` + restore (scheme 1/turbo 0). Lỗi → ném để Manager **degrade Noop** như cũ |
| `device/pen/PenRefreshManager.kt` | chọn controller theo `pen_fast_refresh_impl` (`"fw"` → `FwInkController`); giữ nguyên `LINGER_MS=1500`, watchdog 3s, degrade Noop |
| `LuaInterface.kt` · `MainActivity.kt` · `assets/android.lua` | thêm bridge **`penRefreshStroke(x,y,p)`** (điểm, không phải rect) — enter/ping/exit giữ nguyên |
| `viettrang.koplugin/main.lua` · `inputadapter.lua` · `viewlayer.lua` | đẩy điểm sang bridge khi `impl=fw`; **dừng vẽ live phía Lua** (tránh 2 nguồn mực) — commit/repaint từ store giữ nguyên |
| `deploy/stage-apk.sh` · `verify/verify-lite.lua` · `STATE.md` | bump marker 4 chỗ → `stage` → `verify.sh --full` → `build-apk.sh --sign` → `check-docs --hash` → **gỡ + cài lại** (không `install -r`) |

**Cái cần chủ dự án duyệt trước bước này:** có chấp nhận *"firmware vẽ live, Lua không vẽ live"*
(không đổi dữ liệu — vẫn RAW — chỉ đổi **bên nào vẽ lên panel**) không?
Nếu **không**: dừng ở đường A như hiện tại (V1.3.67, delay 4–5/20) và đóng đợt.

## 6. Điều kiện DỪNG / không làm

- A fail (firmware không vẽ cho app thường, hoặc Q4 xung đột) → **dừng, ghi lý do vào `KETQUA` §6**
  → cân nhắc C (hỏi riêng) hoặc **chấp nhận 4–5/20** rồi đóng đợt.
- **Không** bẻ hidden API (không root, không `setprop persist.sys.hidden_api_policy`, không patch framework).
- **Không** sửa `DeviceInfo.kt` · `EPDFactory.kt` · `EPDInterface.kt` · `base/ffi/framebuffer_android.lua` ·
  `base/ffi/input_android.lua` · config EAC (6 điều trong `HANDOVER-PEN-FAST-REFRESH.md` §1).
- **Không** đổi hợp đồng `LIVE=RAW` về **dữ liệu**; prediction/palm/save/linger/watchdog giữ nguyên ngưỡng.
- **Không** thêm dependency SDK vào APK phát hành khi chưa có spike A/C fail.
- Không commit/push, không build khi chưa có gate exit 0.

## 7. Chi phí ước tính

- **Spike A**: 1 lần build (`build-apk.sh full`) + cài Tab8C (uninstall→install) + 10' quan sát + 1 buổi camera.
- **Tích hợp**: 1–2 phiên (code + marker bump + gate + build + cài lại + test).
- **Đo (S3)**: 1 phiên — quay 240fps trước/sau, ghi `KETQUA` §2.5.

## 8. Việc cần chốt ngay

1. **Duyệt spike A?** (chỉ sửa `TestActivity.kt`, chạy sau cờ, không ảnh hưởng app người dùng thường —
   Tab8C là máy dev). → *đang chờ trả lời*
2. Nếu A OK: có chấp nhận *"firmware vẽ live, Lua không vẽ live"* không?
3. Ai quay **camera 240fps** cho số pen-to-ink (S3 gộp)?

## 9. Kết quả spike A (27/11) — **Q1 = FAIL**

Đã làm đúng §4: sửa `TestActivity.kt` (cờ `penStrokeProbe` + option `penStrokeScheme/Turbo/PenState/
RegionMode` + 4 quy ước 6-float) → `verify.sh --full` **exit 0** → `build-apk.sh full --sign` **PASS**
(`CN=Kho Sach`, 352MB) → **gỡ + cài** Tab8C → quét **10 tổ hợp** → chủ dự án nhìn trực tiếp.

| Q | Kết quả | Bằng chứng |
|---|---|---|
| **Q1 firmware có vẽ mực?** | **FAIL** | Nhìn trực tiếp **22 vòng lặp + 1 vòng giữ 30s**: **không thấy đường chéo** (*"màn chỉ chớp mở"*). Ảnh `screencap` trước/trong/sau **trùng byte**; `SurfaceFlinger` 45 layer → **0 layer ink/hand/pen/note** |
| Q2 có cần region/PenState/regionMode? | đã thử hết | `setScreenHandWritingRegionLimit(0,0,w,h)` · `setScreenHandWritingPenState(1)` · `setScreenHandWritingRegionMode(1)` · scheme 3 · turbo 100 — **tất cả `-> null` (không lỗi)** |
| Q3 `penUp`/restore có sạch? | PASS (mặt kỹ thuật) | restore scheme 1 + turbo 0 thành công, không vệt thừa (vì vốn không có mực) |
| Q4 xung đột với input KOReader? | hết ý nghĩa | không có mực → không có 2 nguồn vẽ |
| **Q5 có bị chặn hidden API?** | **PASS (không bị)** | 10 tổ hợp, mọi reflection = **0 dòng FAILED** — khớp với `PROBE` §5 (nhóm `SDK`) |

**Chứng cứ phụ**: `setEpdTurbo(100)` chạm hardware thật (`HWEpdcManager: ET 100` + `### EBAS 1` sau 4ms);
`setScreenHandWritingPenState(1)` → `getPenState sau = 1`. ⇒ **API đi tới panel nhưng không sinh mực.**

**Diễn giải**: điểm bơm nhiều khả năng chỉ có tác dụng khi **phiên vẽ do `TouchHelper` (onyxsdk-pen) mở**
hoặc khi **bút thật** đang hạ → tức là phải qua **đường C**; đường A **dừng** theo §6.

**Dọn máy (đã làm)**: cài lại APK release `KhoSach-V3.3.51-penfast-20261127.apk` → sha cài trên máy
`64bac917a375…` **khớp** `deploy/apk` ✓ · marker `V1.3.67-penfast-20261127` ✓ · `appops` + `pm enable` ✓.
Code spike **giữ lại** trong `TestActivity.kt` (chỉ chạy khi có cờ, app thường không bị ảnh hưởng;
APK release trong `deploy/apk/` **không** có cờ này).

**Chờ chủ dự án chọn (§8)**:
- **C — thêm AAR `onyxsdk-pen`**: maven `repo.boox.com` + `enableJetifier` + `packagingOptions.jniLibs
  pickFirsts` (KHAOSAT §6); Notable chứng minh app thứ 3 làm được. Chi phí/ rủi ro cao (2 nguồn vẽ,
  APK phình) nhưng là **đường duy nhất còn lại**.
- **Đóng đợt**: chấp nhận **4–5/20** như V1.3.67 hiện tại (đã cải từ 7/20).

## 10. Kết quả spike C (27/11) — **C1 PASS nhưng CHỈ khi mở hidden API**

Đã làm: thêm AAR `onyxsdk-pen:1.5.9` (maven `repo.boox.com`, exclude androidx vì app compile
`android-30`, manifest `tools:overrideLibrary` 8 package + `tools:replace`, `pickFirsts
libc++_shared`, keep rule cho JNI) → cờ `penRawDrawProbe` + `penRawFeature` (SF / APP_PEN /
APP_TOUCH) + **chuyển tiếp** `dispatchTouchEvent → TouchHelper.onTouchEvent(ev)` (bắt buộc với
feature APP).

| Câu hỏi | Kết quả | Bằng chứng |
|---|---|---|
| **C1 firmware có vẽ mực?** | **PASS — nhưng CHỈ khi `hidden_api_policy=1`** | Với policy=1: chủ dự án **"viết rất mượt"**; 2 cửa sổ SF: `kernel=47414/17861`, `rawBEGIN=19/8`, `rawMOVE=171/87`, **`denied=0`**. Với policy stock (0): `ViewUpdateHelper.getEpdToViewMatrix()` = **blacklist, denied** → `pointMatrix: null` → **0 điểm, không mực** |
| **C2 điểm có về SDK?** | **PASS** | `raw BEGIN x:284.9 y:365.7 pressure:0.209`; `raw LIST size=1013 … pressure=3422` |
| **C3 MotionEvent còn tới app?** | **PASS** | `motion=49–69`, `tool=2` (bút), `onTouchEventFail=0` → **đường dữ liệu KOReader không mất** |
| Crash JNI | **đã sửa** | `NoSuchMethodError …onTouchPointReceived(FFIIIZZZIJ)V` → keep rule; R8 lỗi nội bộ `DexItemBasedConstString` → **tắt R8 + bật multidex** (spike) |
| Path APP (feature 1/2) | điểm vào nhưng **không hiện mực** | SDK không có target vẽ cho view thường — cần view do SDK/`NeoPenRender` vẽ |

**Kết luận**: đường C **làm được** ("hết delay" thật, mực firmware) nhưng **phải bật hidden API**
(`adb shell settings put global hidden_api_policy 1`, persists sau reboot). Máy stock (policy=0)
bị chặn → APK tích hợp phải **tự fallback** về đường `reflect-scribble` hiện tại.
**Không bẻ ngầm**: policy đã **revert về 0** sau test; máy Tab8C **đã cài lại release** `V3.3.51`
(sha `64bac917a375…` khớp `deploy/apk`), marker `V1.3.67`.

**Cần chủ dự án chốt trước khi code tích hợp (§5):**
1. Chấp nhận **yêu cầu bật policy** trên máy dùng tính năng này (1 lệnh adb, đã test OK)?
2. Chấp nhận **Lua không vẽ live** khi firmware đang vẽ (dữ liệu vẫn RAW; commit/repaint giữ nguyên)?
3. Ngân sách: 1–2 phiên — `FwInkController.kt` + bridge `penRefreshStroke` + marker bump 4 chỗ +
   gate + build --sign + gỡ/cài lại + test palm/save/prediction.

**Trạng thái cây source còn treo (CHƯA revert, chờ chốt ở trên)**: `app/build.gradle` (maven boox +
dep onyx + `multiDexEnabled` + **tắt R8**), `AndroidManifest.xml` (`uses-sdk overrideLibrary` +
`tools:replace`), `proguard-rules.pro` (keep onyx + dontwarn), `TestActivity.kt` (probe A + probe C).
⚠️ **Tới khi revert/dùng lại thì `build-apk.sh` sẽ ra APK KHÁC bản release** — đừng build phát hành
trong lúc này.
