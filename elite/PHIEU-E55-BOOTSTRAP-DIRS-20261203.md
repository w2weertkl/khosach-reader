# HANDOVER E5.5 — Dựng sẵn bộ khung thư mục sau khi cài (A · cả 3 nhánh)

> **Trạng thái: ĐÃ CHỐT PHƯƠNG ÁN — sẵn sàng giao agent thực thi.**
> Quyết định của chủ dự án (03/12): **A — chỉ thư mục nội bộ app** · **áp dụng cả FULL/LITE/ELITE** ·
> **giữ nguyên `books-inbox`** (không xoá) · **không** thêm thư mục hiển thị trong thư viện sách (B).
> Phiên bản hiện tại: E5.4 đã xong (ELITE `V3.0.7`, FULL `V1.3.79`, LITE `V2.0.54`; gate xanh).

## 0. Đọc trước (self-contained)

1. `AGENTS.md` — Verify/snapshot/quy tắc sửa bundle + marker.
2. `elite/E54-KETQUA-20261203.md` — trạng thái E5.4 (SAF write/OTA).
3. `deploy/stage-apk.sh` (marker 3 nhánh) · `deploy/verify/verify-lite.lua` (file count/marker).
4. `deploy/patches/1-00-v1-defaults.lua` + `1-01-plugin-dedupe.lua` — mẫu patch priority 1.

## 1. Mục tiêu

Sau khi **cài + mở app lần đầu**, các thư mục dữ liệu luôn tồn tại (không đợi dùng tính năng mới tạo):

```
<DataStorage:getDataDir()>/
  ├── ai-notes/          # ghi chú AI (.md)
  ├── notes/             # nét viết (writenote)
  ├── pagestrokes/       # nét viết trên trang (viettrang)
  └── syncbox/           # log/queue (KHÔNG chứa token)
      ├── tmp/
      └── pending/
```
- Elite: datadir = app sandbox (`/data/user/0/vn.khosach.reader/files/koreader`).
- FULL/LITE: datadir = `/sdcard/koreader`.
- `hashdocsettings/` đã được patch elite `2-05` tạo lúc khởi động — **không lặp**.
- **KHÔNG** tạo/xoá `books-inbox` (quyết định giữ nguyên).

## 2. Thay đổi (1 file mới + 4 file tài liệu/marker)

### 2.1 Patch mới — `deploy/patches/1-02-bootstrap-dirs.lua` (dùng chung 3 nhánh)

```lua
--[[ E5.5 — dựng sẵn skeleton thư mục nội bộ sau khi cài.
Chỉ tạo thư mục rỗng nếu thiếu; lỗi ghi → log warn, KHÔNG làm chết app.
Không đụng books-inbox, không tạo thư mục trong thư viện sách. ]]

local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local DataStorage = require("datastorage")

local ok, err = pcall(function()
    local base = DataStorage:getDataDir()
    local dirs = {
        "ai-notes",
        "notes",
        "pagestrokes",
        "syncbox",
        "syncbox/tmp",
        "syncbox/pending",
    }
    for _i = 1, #dirs do
        local p = base .. "/" .. dirs[_i]
        if lfs.attributes(p, "mode") ~= "directory" then
            local made = util.makePath(p)
            if not made and lfs.attributes(p, "mode") ~= "directory" then
                logger.warn("E5.5 bootstrap: không tạo được " .. p)
            end
        end
    end
    logger.info("E5.5 bootstrap: skeleton OK @ " .. base)
end)

if not ok then
    logger.warn("E5.5 bootstrap FAILED:", err)
end
```

**Lưu ý kỹ thuật**:
- Priority **1** (chạy sớm, trước plugin) — tên `1-02-…` khớp pattern loader `^priority%d*%-`.
- `util.makePath` tạo đệ quy; `lfs.attributes` kiểm tra lại (một số bản `makePath` trả nil).
- FULL/LITE trước khi cấp All-files: nếu `makePath` fail → chỉ warn, app vẫn chạy; lần sau có quyền
  sẽ tạo lại (idempotent).
- Không cần sửa `stage-apk.sh` (nó copy toàn bộ `patches/.`).

### 2.2 Marker — bump **cả 3 nhánh** (bundle content đổi)

| Nơi | FULL | LITE | ELITE |
|---|---|---|---|
| `deploy/stage-apk.sh` | `V1.3.80-s2s3r-20261203` | `V2.0.55-lite-s2s3r-20261203` | `V3.0.8-elite-20261203` |
| `deploy/verify/verify-lite.lua` | 479 → **480** file | 464 → **465** | 466 → **467** |
| `STATE.md` dòng "Marker phải khớp verify-lite" | cập nhật 3 marker | | |
| `elite/README.md` bảng marker | cập nhật | | |
| `deploy/build-aab.sh` comment | `V3.0.8…` | | |

Thêm 1 check trong `verify-lite.lua` (cả 3 nhánh):
```lua
check(read_all(STAGE .. "/patches/1-02-bootstrap-dirs.lua") ~= nil,
    "CÓ patch 1-02-bootstrap-dirs.lua (E5.5 skeleton)")
```

## 3. Gate Definition of Done

- [ ] `bash deploy/stage-apk.sh` → `bash deploy/verify.sh --full` **exit 0** cho FULL (480/47)
      · LITE (465/54) · ELITE (467/54) · `V-PROTOTYPE 370` · `CHECK_DOCS_OK`.
- [ ] `bash deploy/build-apk.sh full|lite|elite` **3/3 PASS**, 0 dòng `^e: `.
- [ ] `bash deploy/check-docs.sh --hash` **exit 0**.
- [ ] Stage cuối = **FULL**.
- [ ] Test máy thật (Admin wipe trước khi cài):
  1. `adb shell pm clear vn.khosach.reader` (hoặc uninstall) → cài APK elite mới → **mở app 1 lần**.
  2. `adb shell find /sdcard/Android/data/vn.khosach.reader/files/koreader -maxdepth 2 -type d`
     → có đủ 6 thư mục: `ai-notes`, `notes`, `pagestrokes`, `syncbox`, `syncbox/tmp`, `syncbox/pending`.
  3. Chưa dùng tính năng nào → thư mục **rỗng**, app không crash, `Patching failed`=0.
  4. Grant tree → tải 1 sách Trang tổng → vẫn về `/sdcard/ebooks` (E5.4 không hồi quy).
  5. FULL/LITE: cài mới (sau `appops` nếu cần) → `/sdcard/koreader/{ai-notes,notes,pagestrokes,syncbox/...}`
     tồn tại; không đổi hành vi.
- [ ] Không xoá `books-inbox` (nếu có) — chỉ bỏ qua.

## 4. Deliverables

1. `elite/E55-KETQUA-<YYYYMMDD>.md`: output thật gate + ảnh/find kết quả 2 máy + ghi chú.
2. `STATE.md` 1 entry mới ở §5 (giữ 2 entry; entry cũ chuyển `docs/NHAT-KY-20261121-20261130.md`).
3. APK debug mới (elite + FULL/LITE) trong `deploy/apk/`; snapshot `reader-elite-e55-<date>` + SFTP.
4. Cập nhật `elite/README.md` + plan §5 (đánh dấu E5.5 ✅).

## 5. Bẫy / lưu ý

- **Marker**: đổi bundle mà không bump = máy giữ bundle cũ (đã vấp nhiều lần). Bump **cả 3**.
- **Patch priority**: file phải bắt đầu bằng `1-` hoặc `2-`; `9-99` **không được load** (đã thử).
- **Elite SAF**: `DataStorage:getDataDir()` là sandbox app — chỉ tạo bằng `lfs/util`, **không** dùng
  `safMkdir` cho datadir. `safMkdir` chỉ dành cho thư viện `/sdcard/ebooks` (không dùng ở phiếu này).
- `syncbox/` rỗng không chứa token; token nằm `settings/syncbox.lua` — không log/không copy nội dung.
- File test cũ trên máy (`fixture-*`, `zz-cover-test.epub`, `.trashed-*`) không thuộc phạm vi; không xoá.

## 6. Ước lượng

- Code patch + marker + verify + build 3 nhánh: **~1,5–2h** (build nhanh nhờ cache).
- Test wipe/cài 2 máy: **~10 phút** (Admin test tay).

## 7. An toàn dữ liệu khi update (trả lời trước khi thực thi)

**E5.5 KHÔNG làm mất dữ liệu khi update đúng cách.** Patch chỉ `mkdir` thư mục còn thiếu, không xoá,
không di chuyển, không ghi đè file người dùng.

| Hành động | App data (settings/syncbox/ai-notes/notes/hashdocsettings + tree grant) | Sách `/sdcard/ebooks` |
|---|---|---|
| **Play Store update** (cùng package, cùng chữ ký, versionCode cao hơn) | **Giữ** | **Giữ** |
| **`adb install -r`** cùng chữ ký | **Giữ** (đã kiểm: `firstInstallTime` không đổi) | **Giữ** |
| Cài đè APK **khác chữ ký** (debug ↔ release) | **Mất** — Android bắt `uninstall` trước | **Giữ** |
| **Uninstall / `pm clear`** | **Mất** (Android/data bị xoá; SAF grant bị huỷ) | **Giữ** |
| Factory reset | **Mất** | **Mất** nếu không backup |
| **Update lên bản E5.5** | **Giữ** — chỉ tạo thêm thư mục rỗng nếu thiếu | **Giữ** |

Chi tiết:
- **ELITE**: datadir = `/sdcard/Android/data/vn.khosach.reader/files/koreader` → update giữ nguyên;
  uninstall/clear mất (settings, syncbox UUID/token, ai-notes, hashdocsettings) và **mất tree grant**
  (phải grant lại; sách vẫn còn).
- **FULL/LITE**: datadir = `/sdcard/koreader` → **không** bị xoá khi uninstall (settings/lịch sử còn),
  nhưng phải `appops` lại. Đây là khác biệt quan trọng giữa 3 nhánh.
- **Bundle re-extract khi bump marker** chỉ ghi đè file bundle (patches/plugins), **không** đụng
  `settings.reader.lua`, `settings/syncbox.lua`, `ai-notes/*`, `notes/*`, `pagestrokes/*`.
- **Syncbox**: mất đăng ký cục bộ khi uninstall/clear → đăng ký lại (UUID mới); dữ liệu trên server/
  Trang tổng **không mất**; sách đã tải vẫn trong `/sdcard/ebooks`.
- **Trước khi uninstall/đổi chữ ký** (ví dụ test debug ↔ release) nên backup:
  ```bash
  adb exec-out tar czf elite-data-$(date +%Y%m%d).tgz \
      -C /sdcard/Android/data/vn.khosach.reader/files koreader
  # + copy sách: adb pull /sdcard/ebooks
  ```
  (tree grant không backup được — grant lại sau khi cài.)
