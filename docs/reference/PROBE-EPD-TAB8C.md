# PROBE — API đồ hoạ nét bút trên Tab8C (giai đoạn 2.0, 2026-11-27)

> Chạy bằng `TestActivity` trên máy thật (ONYX/Tab8C, SDK 30), logcat tag **`PenProbe`**.
> Mục đích: chốt **chữ ký thật** + hằng số trước khi viết controller (tránh "mode sai → không refresh/nháy").
> Tái lập: cài APK có probe → `adb shell am start -n org.koreader.launcher/.TestActivity`
> (thêm `--ez penProbeApply true` để chạy probe ghi).

## 1. Method có thật trên `android.view.View` (public)

| Method | Trả về |
|---|---|
| `refreshScreen(int)` | void |
| `refreshScreen(int, int, int, int, int)` | void |
| `setDisplayScheme(int)` | **boolean** |
| `setEpdTurbo(int)` | void |
| `handwritingRepaint(View, int, int, int, int)` | void |
| `setScreenHandWritingRegionLimit(View, int[], )` · `(View, int, int, int, int)` | void |
| `setScreenHandWritingRegionExclude(View, int[])` | void |
| `setScreenHandWritingRegionMode(int)` | void |
| `setScreenHandWritingPenState(int)` | void |
| `getPenState()` | int (**=0** lúc nghỉ) |
| `isValidPenState()` | boolean |
| `startStroke(float×6)` / `addStrokePoint(float×6)` / `finishStroke(float×6)` | float |
| `setStrokeColor(int)` / `setStrokeStyle(int)` | void |

**Getter KHÔNG có**: `getDisplayScheme`, `getEpdTurbo`, `getScreenHandWritingPenState`,
`getScreenHandWritingRegionMode` → **không đọc lại được** scheme/turbo; exit phải ghi giá trị tường minh
(nguyên tắc "chỉ dùng API có hàm nghịch đảo" — HANDOVER §2.5).

`android.onyx.ViewUpdateHelper`: **không có** trong app process (ClassNotFoundException) →
không dùng được từ app thường.

## 2. Kiểm chứng ghi thật (probe apply — có restore)

```
apply before penState=0
apply setEpdTurbo(100) ok
apply setDisplayScheme(3) -> true     ← SCRIBBLE
apply setDisplayScheme(1) -> true     ← NORMAL
apply setDisplayScheme(9) -> false    ← ngoài dải
apply setScreenHandWritingRegionLimit ok (1404x1872)
apply restored scheme=1 turbo=0 penState=0
```

→ Dải scheme hợp lệ là 0..6; thứ tự field trong SDK: `START, NORMAL, KEYBOARD, SCRIBBLE,
APPLICATION_ANIMATION, SYSTEM_ANIMATION, END` ⇒ **NORMAL=1, SCRIBBLE=3** (khớp kreader dùng
`SCHEME_SCRIBBLE`). Không có exception nào; restore sạch.

## 3. Hằng số dùng trong controller

| Tên | Giá trị | Nguồn |
|---|---|---|
| `SCHEME_NORMAL` | 1 | field order + probe `true` |
| `SCHEME_SCRIBBLE` | 3 | field order + probe `true` |
| `TURBO_ON` / `TURBO_OFF` | 100 / 0 | kreader `setEpdTurbo(100)` + probe |
| Region limit | `(view, 0, 0, w, h)` | probe không exception |

## 4. Kết quả thử trên nét thật (quan trọng)

- **V1.3.51** (scheme 3 + turbo 100, không repaint): viết **chậm → mực hiện ngay đầu bút**, nhanh hơn bản cũ,
  không nháy khi nhấc bút, không ghosting, lật trang OK. Viết **rất nhanh → trễ rõ** (nét đúng nhưng tới chậm).
  ⇒ Đây là baseline tốt; phần còn lại là **latency hiển thị**, không phải mất điểm.
- **V1.3.52** (thêm `handwritingRepaint` mỗi frame theo rect đoạn nét): **TỆ HƠN** — trễ cả khi viết chậm,
  nét zigzag sang nét 2 không ra mực ngay. Kết luận: **không gọi repaint mỗi frame**; đã revert ở V1.3.53.
- **V1.3.53**: base V1.3.51 + **prediction** (Lua, cờ `viettrang_pen_prediction`, mặc định TẮT) — vẽ trước
  ≤10px theo vận tốc 2-3 điểm cuối, bỏ qua khi đoạn cuối <4px hoặc góc gấp >~72°; chỉ hiển thị, không ghi dữ liệu.

- Scheme SCRIBBLE **không** làm mất refresh (mực hiện ngay ở tốc độ thường) → không cần thêm refresh thủ công.
- Chưa xác định ngữ nghĩa `setScreenHandWritingRegionMode` / `setScreenHandWritingPenState` → **không dùng**.

## 5. Bóc `framework.jar` + hiddenapi flags (27/11 — chốt đường nào GỌI ĐƯỢC)

Cách lấy: `adb exec-out cat /system/framework/framework.jar` → `dexdump` (build-tools 34 trong
container `koreader/koandroid`) → đọc cột `hiddenapi` từng method. Probe live cùng ngày (build
V3.3.51, `am start …/.TestActivity`): `device=ONYX/Tab8C sdk=30` · `getPenState()=0` ·
`sdk EpdController absent` · mọi method `View.*Stroke*` in ra `public=true`.

| API | Vị trí | access | hiddenapi | App thường gọi được? |
|---|---|---|---|---|
| `View.startStroke/addStrokePoint/finishStroke(FFFFFF)F` · `penUp()V` | `android.view.View` | PUBLIC **STATIC** | `SDK, CORE-PLATFORM-API` | **CÓ** |
| `View.setDisplayScheme(I)Z` · `setEpdTurbo(I)V` · `handwritingRepaint(View,IIII)V` · `setScreenHandWritingPenState/RegionMode/RegionLimit/RegionExclude` · `setStrokeColor/Style` · `refreshScreen` | `android.view.View` | PUBLIC STATIC | `SDK, CORE-PLATFORM-API` | **CÓ** (đang chạy thật — `setDisplayScheme(3)->true`) |
| `android.onyx.inputreader.RawInputReader` (`nativeRawReader`/`nativeRawClose`/`pause`/`onTouchPointReceived`/`mapToView`…) | framework | — | **`BLOCKED` (0x0002)** | **KHÔNG** |
| `android.onyx.inputreader.RawInputCallback`: `onBeginRawDrawing`/`onEndRawDrawing`/`onRawDrawingTouchPointMoveReceived`/`onRawDrawingTouchPointListReceived`/`onPenActive` | framework | PUBLIC ABSTRACT | **`BLOCKED`** | **KHÔNG** |
| `android.onyx.ViewUpdateHelper` (`setBrushRawDrawingEnabled`, `collectPenMove/collectPenUp/mergeDisplayUpdate/applyAppScopeUpdate`, …) | framework | — | **`BLOCKED`** | **KHÔNG** (và probe live từng báo ClassNotFoundException) |
| `com.onyx…TouchHelper` (onyxsdk-pen AAR) | **không có trong app mình** — framework.jar chỉ có `ItemTouchHelper`/`ExploreByTouchHelper` của AOSP | — | — | phải **thêm AAR** (KHAOSAT §6) |

**Kết luận cho S2:**

1. **Đường duy nhất app gọi được mà không cần dependency**: bơm điểm vào **`View.startStroke →
   addStrokePoint → finishStroke/penUp`** (đúng chữ ký PUBLIC STATIC, whitelist SDK) — đây là mục spike.
2. **Đường `RawInputReader`/raw-drawing callback (firmware tự vẽ từ evdev, bỏ InputDispatcher) = bị
   hiddenapi BLOCKED** → không làm được bằng app thường. Không bẻ (không root, không `hidden_api_policy`).
3. `TouchHelper` (cơ chế NeoReader) chỉ có khi **thêm `onyxsdk-pen` AAR** — đường dự phòng, chi phí cao.
