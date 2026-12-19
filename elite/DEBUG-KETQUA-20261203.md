# DEBUG KẾT QUẢ — Android 14+ (Samsung A54, Android 16): RECEIVER_* + SAF/fork (E5.3)

> Phiếu gốc: `elite/HANDOVER-DEBUG-RECEIVER-20261203.md` · Thực thi 03/12/2026 · Plan `elite/KEHOACH-ELITE-20261201.md` §8.
> **Phạm vi đã sửa**: `MainActivity.kt` (cờ receiver) · `UriExtensions.kt` (SAF copy) ·
> `deploy/patches-elite/2-05-elite-saf.lua` (cache + chặn JNI ở fork child) · marker ELITE
> `V3.0.4-elite-20261203`. Snapshot trước sửa: `reader-elite-debug-20261203`
> (sha256 `77574b65e3e6ec6ea0eac955dd3320fa2e67d5c52027b89a5aa4e1a3ac701ab5`, đã SFTP).

## 1. Tổng kết

| Gate | Kết quả | Bằng chứng |
|---|---|---|
| **G1** verify ×3 + build ×3 | **PASS** | `verify --full` exit 0 cho FULL (478/47) · LITE (463/54) · ELITE (465/54) + lần cuối FULL · `V-PROTOTYPE 370` · `CHECK_DOCS_OK` · build 3/3 `BUILD_RESULT=PASS`, 0 dòng `^e: ` |
| **G2** smoke Android 14+ | **PASS** | A54 **Android 16/API 36**: cài mới tinh → mở app **không crash** → tree picker + grant `/storage/emulated/0/ebooks` → **mở EPUB 0.103s, PDF 0.143s**, render trang, `Patching failed`=0 · không `Check failed` |
| **G3** FULL regression (cùng A54) | **PASS** | FULL final: cold start 243ms · mở EPUB `opening took 0.377s` · `rendering 0.010s` · không FATAL (`Patching failed`=0) |
| **G4** event power + download | **PASS** | `dumpsys battery set ac 1/0` → `Received …POWER_CONNECTED/DISCONNECTED` (bản receiver-fix, wireless) · `am broadcast DOWNLOAD_COMPLETE` → `Received …DOWNLOAD_COMPLETE` (bản cuối, USB) |

## 2. Giai đoạn 1 — crash `RECEIVER_*` (đã xong)

### 2.1 Nguyên nhân + xác minh (không đoán)

- `MainActivity.kt:148` `registerReceiver(event, event.filter)` thiếu cờ. Chỉ 1 chỗ đăng ký thật
  (`:915` receiver=null sticky-query, `:321` unregister — vô can).
- **Xác minh nghi phạm #1 bằng framework thật của A54**: pull `/system/framework/framework-res.apk`
  (sha256 `b466b90a250d2c76098eb3ec87d0ca1ad71b25e4d29a35320d6dd84bbf72a04e`), dump manifest:
  **1446 `protected-broadcast`**; `ACTION_POWER_CONNECTED` **có**, `ACTION_DOWNLOAD_COMPLETE`
  **không có** (0 mục) ⇒ filter 3 action mất miễn cờ, đúng `SecurityException`.
- Runtime: `am broadcast -a android.intent.action.DOWNLOAD_COMPLETE -p vn.khosach.reader` từ shell
  **gửi được** (`result=0`) ⇒ action không protected.

### 2.2 Sửa (phương án A — `RECEIVER_EXPORTED`, gate API 33)

```kotlin
if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
    registerReceiver(event, event.filter, Context.RECEIVER_EXPORTED)
} else {
    @Suppress("DEPRECATION")
    registerReceiver(event, event.filter)
}
```
Parity hành vi cũ (trước API 34 mặc định exported), không đổi FULL/LITE, không đổi dependency.

## 3. Giai đoạn 2 — E5.3: elite không mở được sách trên Android 16

### 3.1 Hiện tượng (trước sửa)

Mở app OK, list sách OK, tap sách:
```
I KOReader: opening file /storage/emulated/0/ebooks/fixture-epub-20261115.epub
W KOReader: crengine failed recognizing or parsing this file: unsupported or invalid document
UI: "Không thể nhận dạng hoặc phân tích cú pháp tệp này… KOReader sẽ thoát ngay bây giờ."
```
Kèm **abort ART ở tiến trình con** (tái hiện nhiều lần):
```
F libc: Fatal signal 6 (SIGABRT) … Abort message: 'Check failed: FindStackTop<stack_type>() > …'
tombstone: pid con sau fork(), name Thread-106
  #04 art::Thread::InitStack   #06 art::Thread::Attach
  #08 JII::AttachCurrentThreadInternal
  #09..#16 libluajit.so (lua_pcall)
  #17 libluajit-launcher.so (android_main)
```

### 3.2 Nguyên nhân (đo thật, không suy đoán)

1. **CRE không đọc được symlink `/proc/self/fd/N` trên Android 16.** Bridge cũ tạo
   `cache/saf-<hash>.<ext> → /proc/self/fd/<pfd.fd>`. Log chứng minh symlink **hợp lệ**:
   `saf-check exists=true len=4737 target=/proc/self/fd/140`, `safNativePath … -> cache/saf-88ba881f.epub`
   — CRE vẫn báo unsupported. Đổi sang **copy thật vào cache** → mở được ngay (EPUB + PDF).
2. **Tiến trình con `fork()` gọi JNI** (`AttachCurrentThread`) → ART Android 16 abort
   (`thread.cc:1559`). Tiến trình cha vẫn sống nên app trông "không crash" nhưng thumbnail/rerender chết.
   Sửa: cache `path → cache-file` ở phía Lua + **chặn JNI trong tiến trình con** (chỉ dùng cache thừa hưởng).

### 3.3 Sửa

- `UriExtensions.kt`:
  - `safOpen()`: copy nội dung SAF vào `cacheDir/saf-<hash>.<ext>` (thay symlink), đóng pfd sau copy;
    `SafEntry.pfd` thành nullable; evict đóng pfd nếu còn.
  - `pathFromContent()`: copy tương tự cho `content://` từ app khác.
  - Log `saf-copy bytes=…`, `safNativePath in=… -> …` (giữ để chẩn đoán).
- `deploy/patches-elite/2-05-elite-saf.lua`:
  - `saf_native_cache[path]` lưu kết quả; lần sau không gọi JNI.
  - `pid0 = ffi.C.getpid()`; nếu `getpid() ~= pid0` (tiến trình con) → **không gọi JNI**, chỉ dùng cache.
- Marker ELITE bump **`V3.0.3-elite-20261202` → `V3.0.4-elite-20261203`** (file bundle đổi) +
  `verify-lite.lua`, `STATE.md`, `README`, `build-aab.sh`.

### 3.4 Kết quả test trên A54 (V3.0.4)

```
I Assets: deploy bundle installed: V3.0.4-elite-20261203 (copied=464 skipped=1)
I E2b3b-SPIKE: saf-copy bytes=4737 -> …/cache/saf-88ba881f.epub
I E2b3b-SPIKE: saf-copy bytes=14626778 -> …/cache/saf-1a5e7c42.pdf
I KOReader:   opening took 0.103 seconds      # EPUB
I KOReader:   opening took 0.143 seconds      # PDF 266 trang
```
- Thêm sách mới `zz-cover-test.epub` (chưa có cache cover) → tiến trình con **có chạy**
  (`libkoreader-cre` load) nhưng **không còn `Check failed`** (crash buffer = 0).
- Ảnh: `/tmp/opencode/a54-diag5-list.png`, `a54-diag5-epub.png`.

### 3.5 Đánh đổi đã biết

- Copy vào cache **khi quét/metadata** (không chỉ khi mở) → thư viện lớn có thể tốn cache.
  Android tự trim cache; lần chạy mới copy lại. Tối ưu sau: copy lazy + giới hạn dung lượng/LRU,
  hoặc stat nhẹ qua SAF cho metadata. Không chặn E5.1.

## 4. Artifact test (A54)

| Bản | File | Size (B) | sha256 | versionCode / target |
|---|---|---|---|---|
| **ELITE final** | `KhoSachElite-V3.0.4-elite-debug-20261203.apk` | 180.012.491 | `bfc5fe6a05b34906cabf1fc6fc5f389e933d45679f21c47f073f1a2c873e3bf2` | 122622 / 36 / min 24 · `CN=Android Debug` |
| FULL final | `KhoSach-V3.3.52-s2s3r-debug-20261203.apk` | 369.370.504 | `9906af477cd1925f4da79e307850c9179bcd1008e7800ecd02ae80984b1f7850` | 122622 / 30 / min 18 |
| LITE final | `KhoSachLite-V2.0.51-lite-debug-20261203.apk` | 159.437.999 | `f81053bcdb3dad080367f6dfa0adf37ef3239c7a18f16e761bb65d2e3a0e196e` | 122622 / 30 / min 18 |

> Bản `KhoSachElite-V3.0.3-…` (receiver fix, SAF chưa sửa) chỉ còn trên SFTP làm mốc lịch sử, **đừng cài**.

## 5. G1 — output thật (bản cuối)

```
# ELITE
PASS ELITE: đúng 465 file (got=465, lite=463, full=478)
VERIFY_LITE: nhánh=ELITE passed=54 failed=0
V-PROTOTYPE: 370 PASS, 0 FAIL
CHECK_DOCS_OK
VERIFY_full_EXIT=0

# FULL / LITE (final-3branch)
PASS FULL: đúng 478 file (got=478)      · VERIFY_LITE: nhánh=FULL passed=47 failed=0
PASS LITE: đúng 463 file (got=463)      · VERIFY_LITE: nhánh=LITE passed=54 failed=0
CHECK_DOCS_OK · VERIFY_full_EXIT=0 (cả 2 + lần stage FULL cuối)

# build
BUILD_RESULT=PASS ×3 (elite/full/lite) · 0 dòng `^e: ` · BUILD_EXIT=0
```
Stage cuối = **FULL**. Marker bundle ELITE = **V3.0.4-elite-20261203**.

## 6. Còn tồn (ngoài phạm vi 2 fix này)

1. **Download từ "trang chủ"/syncbox khi `ebooks_dir` trỏ vào SAF tree** (`/sdcard/ebooks`):
   plugin ghi bằng `io.open(..., "wb")` → EACCES vì elite không có All-files. Hiện chưa có bridge
   **ghi** SAF. Hướng: thêm `safWriteFile(src, destPath)` (DocumentsContract) hoặc ép tải vào
   sandbox rồi copy sang tree. Cần phiếu riêng (E5.4).
2. **Self-update dialog** vẫn hiện trên ELITE ("Đã sẵn sàng cập nhật…") — rà lại patch no-OTA trước Play.
3. Copy cache như §3.5.

## 7. Kết luận

- **Crash `RECEIVER_*`: FIXED + verified** (đúng handover).
- **E5.1 trên Android 16: PASS** cho luồng cốt lõi (mở app, grant tree, đọc EPUB/PDF, không abort),
  sau khi sửa SAF/fork (E5.3). FULL/LITE regression PASS.
- Còn 2 việc E5.4 (ghi SAF cho download) + self-update — không chặn việc cài/test bản elite hiện tại.
