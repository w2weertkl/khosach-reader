# PHIẾU E5.4 — Fix các việc còn tồn sau E5.3 (SAF write · OTA dialog · cache copy)

> Trạng thái: **ĐỀ XUẤT — chờ duyệt** · 2026-12-03 · Tiền đề: `elite/DEBUG-KETQUA-20261203.md`
> (RECEIVER_* + E5.3 SAF/fork đã PASS). Phạm vi: **elite only** (FULL/LITE không đổi hành vi).
> Nguyên tắc: plan §8 — snapshot trước, thay đổi nhỏ, verify + test thật, không suy đoán.

## 0. Việc còn tồn (từ báo cáo E5.3 §6)

| # | Việc | Mức | Ảnh hưởng |
|---|---|---|---|
| **1** | Download từ "trang chủ"/syncbox khi `ebooks_dir` nằm trong SAF tree (`/sdcard/ebooks`) → không tạo được file | **P0** | Không tải được sách vào thư viện; mất chức năng chính |
| **2** | Hộp thoại "Đã sẵn sàng cập nhật. Cài đặt ngay?" trên elite | **P1** | Gây nhầm, rủi ro policy Play (self-update) |
| **3** | Copy cả sách vào cache khi **quét metadata/md5** → thư viện lớn tốn cache | **P2** | Hiệu năng/dung lượng; không chặn chức năng |

## 1. Fix #1 — SAF write cho download (P0)

### 1.1 Đường đi hiện tại (đã đọc code)

```
syncbox Api:get_file()  → tải về  <datadir>/tmp/...        (sandbox — OK)
Syncbox:apply_received() → Util.copy_file(tmp, book_dir)    (io.open(dest,"wb"))
                         → Util.ensure_dir(book_dir)        (lfs.mkdir)
                         → Util.unique_path(book_dir, name) (lfs.attributes)
```
`book_dir = Syncbox:ebooks_dir()`; nếu người dùng đặt `/sdcard/ebooks` (SAF tree) thì 3 hàm
`io.open/lfs.mkdir/lfs.attributes` đều **EACCES** → "không tạo được thư mục / không thấy file".
(Tải HTTP + ghép khối đã đúng; chỉ bước ghi vào tree là thiếu.)

### 1.2 Phương án

**A (đề xuất) — thêm bridge ghi SAF, giữ tree làm thư viện:**

Kotlin (`UriExtensions.kt` + `LuaInterface`/`MainActivity` + `android.lua`):
```
safWriteFile(srcPath, destPath): Int   -- 0 = không áp dụng (ngoài tree) · 1 = OK · -1 = lỗi
safMkdir(path): Int                    -- tạo thư mục trong tree (đệ quy)
safExists(path): Int                   -- 1/0 (thay lfs.attributes cho unique_path)
safDelete(path): Int                   -- xoá file/thư mục (cleanup)
```
Cài đặt `safWriteFile`:
1. Gate `FLAVOR=elite`, API≥30, `spikeFindTree`, canon nằm dưới root.
2. `destDocId = treeDoc + "/" + rel`; thử `openFileDescriptor(docUri, "wt")`.
3. Nếu chưa có: `createDocument(parentDocUri, mime, displayName)` (parent = thư mục đích).
4. Copy 1 MB/chunk từ `srcPath` (sandbox) → `OutputStream`; lỗi → `deleteDocument` phần đã tạo.
5. Trả mã 3 trạng thái để Lua fallback đường cũ khi path ngoài tree.

Lua (`sb_util.lua` + `api.lua`/`main.lua`):
- `Util.copy_file(src,dest)`: gọi `android.safWriteFile`; nếu trả 0 → `io.open` như cũ.
- `Util.ensure_dir`: gọi `android.safMkdir`; nếu 0 → `lfs.mkdir`.
- `Util.unique_path`: dùng `android.safExists` cho path trong tree (fallback `lfs`).
- Xoá file tạm/lỗi trong tree → `android.safDelete` (fallback `os.remove`).
- `Api:get_file` **không đổi** (luôn tải vào sandbox tmp) → tránh ghi dở vào tree.

**B (dự phòng, ít việc hơn) — ép elite tải vào sandbox:**
- `Syncbox:ebooks_dir()` trả `<datadir>/ebooks` khi elite; thêm bước "Nhập vào thư viện" copy
  sang tree (vẫn cần `safWriteFile`). Không giải quyết gốc, thêm 1 bước tay → **không khuyến nghị**.

**C** — dùng MediaStore/Download: sách rơi vào `Download/`, không vào tree → không hiển thị trong
app. Loại.

### 1.3 File dự kiến đụng

| File | Việc |
|---|---|
| `koreader/.../extensions/UriExtensions.kt` | `safWriteFile/safMkdir/safExists/safDelete` + helper MIME |
| `.../MainActivity.kt`, `LuaInterface.kt`, `assets/android.lua` | khai báo bridge |
| `deploy/plugins/syncbox.koplugin/sb_util.lua` | copy/ensure/unique/delete qua SAF |
| `deploy/plugins/syncbox.koplugin/api.lua` (nếu cần) | cleanup temp trong tree |
| marker ELITE | bump `V3.0.5-elite-20261203` + `verify-lite.lua` |

### 1.4 Test (bắt buộc)

- A54 Android 16: đặt `ebooks_dir=/sdcard/ebooks` → tải 1 sách từ Trang tổng:
  `adb shell ls -l /sdcard/ebooks/<tên>` đúng size · mở sách trong elite OK · md5 khớp server.
- Tải trùng tên → `Tên (1).epub`, không ghi đè.
- Ngắt mạng giữa chừng → không còn file 0 byte/rác trong tree; temp sandbox được dọn.
- Tab8C Android 11 (elite) regression: tải + mở sách vẫn PASS.
- FULL/LITE: không đổi (path ngoài tree → nhánh `io.open` cũ).

## 2. Fix #2 — Hộp thoại self-update trên elite (P1)

### 2.1 Nguyên nhân (đã truy ra code)

- `EventReceiver` (exported) đăng ký **`ACTION_DOWNLOAD_COMPLETE` → mã 110** và forward xuống Lua.
- `frontend/device/android/device.lua` nhận `AEVENT_DOWNLOAD_COMPLETE` → đặt `android.ota.isPending`
  → lần resume sau gọi `Device:install()` → hiện **"Update is ready. Install it now?"** (bản vi
  `koreader/l10n/vi/koreader.po:8792`).
- Elite **không có in-app update** (`IN_APP_UPDATES=false`) nhưng handler không kiểm tra
  `Device:hasOTAUpdates()` → broadcast download của **bất kỳ app nào** (hoặc `am broadcast`) đều
  bật hộp thoại. Đây chính là hộp thoại đã thấy sau lần Admin thử tải sách (10:25).

### 2.2 Phương án

**A (đề xuất) — elite không đăng ký DOWNLOAD_COMPLETE:**
- `EventReceiver.init`: chỉ thêm `DOWNLOAD_COMPLETE` khi `MainApp.OTA_UPDATES` (true ở rocks,
  false ở elite). Elite còn 2 action POWER_* (protected) → không còn nguồn 110 lạ.
- (tuỳ chọn) đổi elite sang `RECEIVER_NOT_EXPORTED` vì filter chỉ còn protected broadcast →
  giảm bề mặt tấn công; **phải test lại power event**. Nếu ngại rủi ro, giữ `EXPORTED`.

**B (defense in depth) — patch Lua:** trong `AEVENT_DOWNLOAD_COMPLETE`, chỉ `self:install()`
khi `android.ota.isRunning` hoặc `Device:hasOTAUpdates()`; ngược lại bỏ qua. Có thể làm patch
elite-only (1 file trong `patches-elite/`) → marker bump.

Khuyến nghị: **A + B** (A đủ cho elite; B chặn cả FULL/LITE khỏi broadcast lạ).
Không đụng `ApkUpdater`/OTA của FULL/LITE.

### 2.3 Test

- Elite: `adb shell am broadcast -a android.intent.action.DOWNLOAD_COMPLETE -p vn.khosach.reader`
  → **không** hiện hộp thoại update; logcat không có `Received event …DOWNLOAD_COMPLETE`.
- Power: `dumpsys battery set ac 1/0` → vẫn `Received …POWER_*` (nếu đổi NOT_EXPORTED phải test lại).
- FULL: OTA path không đổi (không test tải APK thật; kiểm filter vẫn có 3 action).

## 3. Fix #3 — Cache copy khi quét metadata (P2, có thể hoãn)

### 3.1 Hiện trạng

`native_path()` copy **cả file** khi `safNativePath` được gọi. Các đường gọi:
- `_readMetadata` (chỉ cần `mod_time`/size),
- `util.partialMD5` (chỉ đọc **11 × 1KB** sample — `frontend/util.lua:1094`),
- `loadDocument`/`PdfDocument:init` (cần nội dung thật).

⇒ Quét thư viện copy toàn bộ sách; 100 sách × 50MB = ~5GB cache. Không sai chức năng nhưng phí.

### 3.2 Phương án

**A (đề xuất) — tách stat/read khỏi copy:**
- Thêm `android.safStat(path)` → `size\tmtime` (dùng cho `_readMetadata`, `unique_path`).
- Thêm `android.safPartialMd5(path)` (Kotlin `MessageDigest` đọc đúng 11 offset 1024<<2i × 1KB)
  → patch `util.partialMD5` dùng bridge khi path trong tree, fallback cũ nếu ngoài.
- Chỉ `loadDocument`/`PdfDocument:init` mới copy (sách thực sự mở).
- Kết quả: quét/list không copy; md5 không copy; mở sách copy 1 lần/process.

**B — giới hạn cache (LRU):** xoá file cache cũ khi vượt ngưỡng (vd 512MB), trừ sách đang mở.
Đơn giản nhưng có rủi ro xoá nhầm file đang đọc → cần theo dõi fd/path đang mở.

**C — cover thumbnail:** nếu vẫn muốn mosaic cover cho mọi sách thì phải copy để render cover.
Chọn: (i) chỉ tạo cover cho sách đã từng mở/có cache, (ii) tắt cover elite, (iii) chấp nhận copy
một lần khi quét (hiện tại). **Cần chủ dự án chọn** — ảnh hưởng giao diện.

Khuyến nghị: **A + B**, cover theo (i) — không chặn E5.4.

## 4. Thứ tự thực hiện + ước lượng

| Bước | Nội dung | Ước lượng |
|---|---|---|
| 1 | Snapshot `reader-elite-e54-20261203` · phiếu này | 10' |
| 2 | Fix #1 SAF write + test A54 | 4–6h |
| 3 | Fix #2 OTA dialog + test | 1h |
| 4 | Gate: `verify --full` ×3 + build 3/3 + `check-docs --hash` | 30' |
| 5 | Fix #3 cache (nếu duyệt) + test thư viện nhiều sách | 3–4h |
| 6 | Báo cáo `elite/E54-KETQUA-20261203.md` + STATE + SFTP + APK | 30' |

## 5. Gate chung

- `verify --full` **exit 0** ×3 (FULL/LITE/ELITE), `V-PROTOTYPE 370`, `CHECK_DOCS_OK`.
- `build-apk.sh full|lite|elite` **3/3 PASS**, 0 `^e: `.
- A54 Android 16: download vào tree → file đúng size/md5 → mở đọc → không hộp thoại OTA giả.
- Tab8C Android 11: regression tải + đọc (elite).
- FULL/LITE: không đổi (test mở sách + event).
- Marker ELITE bump khi đổi bundle (`V3.0.5-…`), cập nhật `verify-lite` + STATE + README.

## 6. Quyết định cần chủ dự án

1. **Download đích**: giữ **SAF tree** làm thư viện (khuyến nghị) hay chuyển sandbox + nhập tay?
2. **Cover elite** khi tối ưu cache: (i) chỉ cover sách đã mở (khuyến nghị) · (ii) tắt cover ·
   (iii) giữ copy-khi-quét như hiện tại.
3. **Receiver elite**: giữ `EXPORTED` (parity) hay đổi `NOT_EXPORTED` (an toàn hơn, phải test power)?
4. Làm #3 ngay hay hoãn sau khi #1/#2 xong?

## 7. Không nằm trong phiếu này

- Gỡ hẳn OTA khỏi FULL/LITE (đang dùng thật).
- Dọn `fixture-epub-20261115.*`/`zz-cover-test.epub` trong `/sdcard/ebooks` (file test).
- Tính năng mới ngoài elite.
