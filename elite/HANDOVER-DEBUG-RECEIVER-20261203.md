# HANDOVER DEBUG — Crash khi mở MainActivity trên Android 14+ (SecurityException RECEIVER_*)

> 2026-12-03 · Trạng thái: **CHỜ GIAO DEBUG** · Plan: `elite/KEHOACH-ELITE-20261201.md` §8 (đặc biệt §8.4 quy trình, §8.5 không suy đoán)
> Phiếu **tự chứa** — session nhận việc đọc nó + 4 file tham chiếu là đủ.

## 0. Đọc bắt buộc

1. `AGENTS.md` — Verify · snapshot · **luật debug**: thao tác thiết bị adb không được → 3 cách rồi hỏi · secret không ghi MD.
2. `elite/PHIEU-E4-16KB-20261203.md` + `elite/E4-KETQUA-20261203.md` — trạng thái build hiện tại (E4 PASS, AAB `e4`).
3. `elite/E5-TEST-TAY-20261203.md` — kế hoạch test E5 (đang thực hiện, vấp crash này).
4. `docs/kinh-nghiem-build-apk.md` — bẫy build.

## 1. Sự cố (bằng chứng thật — lấy từ logcat A54 03/12)

**Mô tả**: cài `universal.apk` (bản E4 từ AAB, `versionCode 122625`, ký `CN=Kho Sach Elite`) lên
**Samsung SM-A546E** (máy phụ, wireless adb) → mở app → **crash ngay tại màn hình chính** →
`CrashReportActivity` ("KOReader crashed / Uncaught exception in thread #2 (main)").

**Stack thật (đã bắt lại được 2 lần, logcat `-b crash`):**
```
FATAL EXCEPTION: main
Process: vn.khosach.reader, PID: 27251
java.lang.RuntimeException: Unable to start activity ComponentInfo{vn.khosach.reader/org.koreader.launcher.MainActivity}
  at android.app.ActivityThread.performLaunchActivity(ActivityThread.java:5040)
  ...
Caused by: java.lang.SecurityException: vn.khosach.reader: One of RECEIVER_EXPORTED or RECEIVER_NOT_EXPORTED
  should be specified when a receiver isn't being registered exclusively for system broadcasts
  at android.app.ContextImpl.registerReceiver(ContextImpl.java:1978)
  at org.koreader.launcher.MainActivity.onCreate(SourceFile:219)
  ... 14 more
```
*(Số dòng `SourceFile:219` là R8 remap — nguồn thật xem §2, dùng `grep` đừng tin số dòng stack.)*

## 2. Nguyên nhân — ĐÃ XÁC ĐỊNH ĐƯỢC CODE (verify 03/12, grep toàn bộ `.kt`)

**Toàn bộ `registerReceiver` trong project = 3 chỗ, chỉ 1 chỗ gây crash:**

| Chỗ | Code | Đánh giá |
|---|---|---|
| **`MainActivity.kt:148`** | `registerReceiver(event, event.filter)` — **KHÔNG truyền cờ** | ❌ **NGUYÊN NHÂN** — nằm trong `onCreate` |
| `MainActivity.kt:915` | `registerReceiver(null, BATTERY_FILTER)` | ✅ receiver = null = sticky-query, không đăng ký → miễn cờ (xác nhận lại bằng docs) |
| `MainActivity.kt:321` | `unregisterReceiver(event)` | ✅ vô can |

**Filter của receiver** (`EventReceiver.kt` — đã đọc đầy đủ, `eventMap` **chỉ 3 action**):
`ACTION_POWER_CONNECTED` (100) · `ACTION_POWER_DISCONNECTED` (101) · `DownloadManager.ACTION_DOWNLOAD_COMPLETE` (110).

**Cơ chế**: app **target 36** (≥34) chạy trên **thiết bị Android 14+** → khi `registerReceiver`
không truyền `RECEIVER_EXPORTED`/`RECEIVER_NOT_EXPORTED` **VÀ** filter không được coi là
*"exclusively system broadcasts"* → hệ thống ném `SecurityException` → crash `onCreate`.

**⚠️ Nghi phạm #1 (PHẢI XÁC MINH, KHÔNG ĐOÁN — §8.5)**: `ACTION_POWER_CONNECTED/DISCONNECTED` là
protected-broadcast; **`ACTION_DOWNLOAD_COMPLETE` nhiều khả năng KHÔNG nằm trong protected list**
→ filter có ≥1 action không phải system-broadcast → mất miễn cờ. Xác minh bằng:
`adb shell cmd package list packages` không đủ → cách chắc nhất = **test sau khi fix** (§5) +
đọc framework nếu cần. **Ghi kết quả xác minh vào file kết quả.**

## 3. Tại sao trước đó không bắt được + ghi nhận của Admin

- **Tất cả smoke trước đây chạy trên Tab8C** — Boox Tab8C = **Android 11** → enforcement
  `RECEIVER_*` (Android 14+) **không tồn tại** → **Tab8C KHÔNG THỂ gặp đúng lỗi này** (không phải do 2 app).
- **A54 = thiết bị Android 14+ ĐẦU TIÊN** chạy bản elite (E5 mới cài) → lần đầu lộ.
  (Lấy `ro.build.version.release/sdk` của A54 khi máy online — lần trước lấy được nhưng máy offline trước khi em ghi.)
- **Ghi nhận Admin (đúng nguyên tắc)**: test Tab8C trước đây thấy **2 KOReader cùng máy, không isolate**
  → kể cả lỗi này không áp được cho Tab8C, **test isolate vẫn nên làm** ở E5 (ghi nhận, không chặn handover này).
- **Bài học gate**: elite **bắt buộc** qua **1 thiết bị Android 14+** trước khi coi E5.1 PASS —
  ghi vào plan §4 (hàng "Behavior API 36").

## 4. Phương án sửa (tự quyết §8.2 — chọn rồi GHI LÝ DO + test thật)

**Phương án A — `Context.RECEIVER_EXPORTED` (đề xuất)**:
```kotlin
// MainActivity.kt:148 — giữ hành vi y như cũ trước Android 14 (default trước đây = exported)
if (Build.VERSION.SDK_INT >= 33) {                      // cờ tồn tại từ API 33
    registerReceiver(event, event.filter, Context.RECEIVER_EXPORTED)
} else {
    @Suppress("DEPRECATION") registerReceiver(event, event.filter)
}
```
- Ý nghĩa: **parity tuyệt đối với hành vi cũ** (trước target 34 receiver mặc định = exported) →
  power + download event đều nhận như trước · không đổi hành vi FULL/LITE (họ target 30, truyền cờ trên
  API 33+ = vô hại, vẫn y như mặc định) · đúng §8.1 (ít thay đổi nhất).
- Đổi lại: vẫn cho app khác spoof event (đã là status-quo — không phải mới).

**Phương án B — `RECEIVER_NOT_EXPORTED` (an toàn hơn, nhưng phải test kỹ)**:
- Chỉ hệ thống + cùng app gửi được → **rủi ro**: nếu `DOWNLOAD_COMPLETE` do UID không phải system gửi
  (DownloadManager provider) → **event 110 có thể bị chặn** → mất chức năng download-complete của Lua.
- Chọn B **bắt buộc** phải qua test chức năng event download thật (§5 G4).

**Bắt buộc với cả 2 phương án**: version-gate `SDK_INT >= 33` (minSdk elite=24, FULL/LITE=18 —
gọi thẳng cờ trên API <33 = crash NoSuchMethod). Không đổi dependency (androidx core 1.6.0 không có
`ContextCompat.registerReceiver` bản đủ flags — không nâng vì ảnh hưởng 3 nhánh).

## 5. Gate — Definition of Done (output thật, §8.5)

- [ ] **G1 Build/verify**: `verify --full` **exit 0 ×3** (FULL 478/47 · LITE 463/54 · ELITE 465/54) ·
      `build-apk.sh full|lite|elite` **3/3 PASS** 0 `^e: ` · **không bump marker** (chỉ đổi Kotlin, bundle không đổi).
- [ ] **G2 Smoke trên THIẾT BỊ ANDROID 14+ (A54) — gate quan trọng nhất** (đúng nơi crash):
      cài APK elite build mới → mở app → **KHÔNG crash** → hiện **tree picker** (cài mới tinh) →
      grant tree `/sdcard/ebooks` → mở sách → lật trang → **`Patching failed`=0**.
      ⚠️ Port wireless adb **đổi mỗi lần reconnect** — nếu `adb connect 192.168.1.35:34381` offline →
      **hỏi Admin** bật lại Wireless debugging + port mới (luật AGENTS). App A54 chưa có gì quý
      (crash trước khi có grant) → uninstall/reinstall tự do.
- [ ] **G3 FULL/LITE regression**: cài FULL (hoặc LITE) trên **cùng A54 Android 14+** → boot + mở sách
      PASS (họ target 30 — xác nhận sửa dùng chung không đổi hành vi họ).
- [ ] **G4 Test chức năng event** (đối chiếu nghi phạm §2 + không mất chức năng):
  - *Event power*: thử `adb shell am broadcast -a android.intent.action.ACTION_POWER_CONNECTED -p vn.khosach.reader`
    (protected → có thể bị deny từ shell; **fail → hỏi Admin cắm sạc thật**) → logcat có
    `EventReceiver: Received event …POWER_CONNECTED` (tag `EventReceiver`, filter log `Filtering 3 events`).
  - *Event download*: `adb shell am broadcast -a android.intent.action.DOWNLOAD_COMPLETE --es …`
    (nếu shell gửi được → bằng chứng #110 không protected + receiver vẫn nhận) → log `Received event`.
  - Chọn phương án A/B mà **cả 2 event vẫn chạy** (hoặc B + download đã xác minh hệ thống vẫn gửi).
- [ ] Stage cuối = **FULL**, `check-docs.sh` exit 0.
- [ ] File kết quả + STATE entry + snapshot SFTP (§7).

## 6. Bẫy đã biết (đừng lặp)

1. R8 remap dòng trong stack (219 ≠ 148) — nguồn thật = `grep registerReceiver` (đã verify, §2).
2. Wireless adb port đổi mỗi lần · máy hay offline → reconnect fail = hỏi Admin (không mò lâu).
3. Cài APK test (ký debug) đè `universal.apk` (ký elite) = phải uninstall — A54 dữ liệu sạch nên OK,
   nhưng Tab8C thì **KHÔNG** (giữ `hashdocsettings` — E3.2 đã ghi).
4. Nếu sau khi fix xuất hiện **crash MỚI** (vd edge-to-edge/API 36 khác) → **quy trình y hệt**:
   bắt stack → xác minh code → sửa trong phạm vi → gate; **không suy đoán**, ghi vào cùng file kết quả.
5. Image build user `ko` không đọc file `600` (E3.1) · build LITE đè tên APK FULL → `mv` sau build.

## 7. Dừng & hỏi Admin §8.3 (vấn đề → phương án → đề xuất → rủi ro) khi

- Sửa fail 2 lần có bằng chứng (stack mới/stack cũ không đổi) → dừng.
- Chọn B mà event download **thật sự bị mất** → dừng, trình phương án (giữ A hay tách receiver).
- Phải đổi ngoài phạm vi `MainActivity.kt`/`EventReceiver.kt` (vd nâng androidx, đổi manifest) → dừng hỏi.
- Không có thiết bị Android 14+ để test G2 (A54 không kết nối được) → dừng hỏi Admin (máy/tương tự).

## 8. Deliverables

1. `elite/DEBUG-KETQUA-<YYYYMMDD>.md`: phân tích nghi phạm §2 **đã xác minh chưa** · diff từng file ·
   output thật G1–G4 · phương án A/B đã chọn + lý do · PASS/FAIL · còn tồn.
2. `STATE.md` 1 entry đầu §5 (giữ đúng 2 entry — entry cũ chuyển `docs/NHAT-KY-20261121-20261130.md`).
3. Snapshot trước khi sửa: `reader-elite-debug-<YYYYMMDD>` (lệnh AGENTS, thêm `elite` vào tar, SFTP).
4. APK test build mới để Admin test lại trên A54 (naming `*-debug-*`, `mv` sau build).

## 9. Quyền tự quyết (§8.2) — KHÔNG cần hỏi

Chọn A hay B (§4, với điều kiện qua G4) · cách version-gate · cách test event (am broadcast vs xin Admin
cắm sạc) · vị trí/kiểu viết code (inline hay helper) · tên file/log · mọi lỗi build/test thường gặp.
