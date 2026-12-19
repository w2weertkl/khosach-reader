# KIẾN TRÚC ELITE — SAF + sandbox (ghi chép chuẩn, 03/12/2026)

> Tài liệu kỹ thuật duy nhất mô tả kiến trúc file của ELITE sau đợt E5.5→E6f.
> Đọc trước khi sửa bất kỳ đường đọc/ghi/liệt kê file nào trên ELITE.
> Quy ước: FULL/LITE = hành vi cũ (quyền All-files); ELITE = kiến trúc dưới đây.

## 1. Mô hình lưu trữ (2 vùng, không trộn)

| Vùng | Đường dẫn | Quyền truy cập Lua | Chứa gì |
|---|---|---|---|
| **Sandbox app** (`KO_HOME`) | `.../Android/data/vn.khosach.reader/files/koreader` | `lfs`/`io.open` trực tiếp OK | settings, ai-notes, notes, pagestrokes, syncbox/{tmp,pending}, hashdocsettings, help, plugins, patches... (E5.5 dựng sẵn 6 thư mục nội bộ) |
| **Thư viện sách** (SAF tree) | do user cấp lúc cài mới, tên bất kỳ (`ebooks`, `Books`, `sách`...) | **lfs/io.open trực tiếp = denied** (Android 16 cả stat cũng fail; Android 11 stat được, open denied) | chỉ file sách + `.sdr` cũ (nếu có). KHÔNG có thư mục nội bộ app (quyết định A) |

Nguyên tắc sắt:
1. **Không bao giờ giả định tên root** (`ebooks`/`Books`). Root = URI tree user cấp.
2. **Không fallback thư mục ma**: elite chưa grant → `ebooks_dir()=nil` + báo `no_dir`, không tạo `<datadir>/ebooks`.
3. **Item sync giữ path GỐC (ảo)**; chỉ resolve sang bản đọc được tại điểm IO.
4. **Không ghi `lastdir` khi điều hướng sandbox** (vào app lần sau vẫn là thư viện).

## 2. Cầu SAF (Kotlin) — `UriExtensions.kt`

| Bridge (qua `android.*` trong Lua) | Trả về | Ghi chú |
|---|---|---|
| `getSafTreeRoot()` | path ảo root, `""` nếu chưa grant | suy từ `DocumentsContract.getTreeDocumentId` (`spikeTreeRoot`, dòng 52) |
| `safListDir(path)` | chuỗi dòng `K\ttên\tsize\tmtime(ms)`, `null` = ngoài tree/chưa grant | dòng 290; ⚠️ tên chứa `\t`/`\n` sẽ vỡ parser — việc tách riêng chưa làm |
| `safMkdir(path)` / `safWriteFile(src,dest)` / `safDelete(path)` | `1`=OK, `0`=ngoài tree, `-1`=lỗi | E5.4; `safWriteFile` đọc src trực tiếp (src phải là sandbox/tmp) |
| `getSafNativePath(path)` | path bản **copy cache** `saf-<hash>.<ext>`, `null` nếu ngoài tree | `safOpen` dòng 64: copy thật (E5.3, CRE Android 16 không đọc symlink fd); cache theo path, evict khi quá `SAF_FD_MAX` |
| Picker | `ACTION_OPEN_DOCUMENT_TREE` khi chưa grant (`MainActivity.kt:170-184`), `takePersistableUriPermission` khi grant (`:288-298`) | bất đồng bộ — patch Lua chạy TRƯỚC khi user chọn (race E6b) |

## 3. Patch Lua (chỉ stage vào ELITE)

### 3.1 `patches-elite/2-05-elite-saf.lua` — lõi SAF
1. `native_path()` — resolve cache + fork-guard (E5.3) + cache map; export `elite_saf_native` (E6f).
2. Bọc `Document:_readMetadata` (mod_time từ fd — chống crash cache key).
3. Bọc `PdfDocument:init` / `CreDocument:loadDocument` (mở qua fd, giữ `self.file` ảo).
4. Bọc `FileChooser:getPathList` → liệt kê tree qua `safListDir`.
5. Bọc `util.partialMD5` → hash qua fd.
6. `document_metadata_folder="hash"` — sidecar `.sdr` gom về sandbox.
7. `sync_home_dir()` + `current_tree_root()` đọc LAZY (fix race E6b: không snapshot root lúc load).
7b. `elite_saf_path` — API chuẩn hoá duy nhất: `norm/root/in_library/in_support/visible/canon` (E6d; E6d-fix rút gọn `..`; E6e cho phép cha datadir `.../files`).
8. Guard điều hướng (E6a/E6b/E6d): `getDefaultDir`→root; `showFiles` ngoài tree→root (CHẶT vì có `saveSetting lastdir`); `FileChooser.goHome` SAF-safe; `changeToPath` chỉ FM chặn ra ranh giới; ẩn `..` ở root (8e).

### 3.2 `patches-elite/2-07-ai-study-menu.lua` — ô ảo "AI study" (E6e)
- Ở root thư viện + FM browser: chèn ô `{text="AI study", path="__AI_STUDY__"}` ĐẦU danh sách (sau khi 8e ẩn `..`); không có `is_file/file` → vẽ dạng thư mục.
- Bấm/giữ ô → `changeToPath(DATA_ROOT)` (vào thẳng datadir sandbox), không ghi `lastdir`.
- Không chèn nếu root đã có mục tên "AI study" (tránh đụng tên thật).
- Lịch sử: hàng menu `+` + submenu dialog **bỏ** — hàng `_("AI Học Tập")` crash khi mở menu `+` 3/3 lần trên Tab8C (root-cause chưa rõ, xem `E6-BAO-CAO-20261203.md` §8); submenu chưa chứng minh an toàn.

### 3.3 `patches/1-02-bootstrap-dirs.lua` (chung 3 nhánh)
Dựng skeleton nội bộ sau cài, idempotent, lỗi chỉ warn.

## 4. Syncbox trên ELITE (file chung 3 nhánh, nhánh elite đi đường SAF)

- **Đọc**: `Util.native_path()` (`sb_util`, E6f) — trong tree → cache bridge; còn lại passthrough. Dùng trong `read_file`/`sha256_file`, `copy_file` (src), `api._request` (mở + đo `Content-Length`), `_upload_item` (sách >1MB), `scan` (`io_path_for`: stat-guard, giữ path gốc trong item).
- **Ghi**: `ensure_dir/copy_file/unique_path` nhánh `saf_on()` (E5.4).
- **Liệt kê**: `list_entries/list_dir` — trong tree → `safListDir`, còn lại `lfs` (E6a).
- **Quét**: `_ebooks_scan` dùng `list_entries`; `partial_md5` đã qua bridge.
- **Chống trùng**: `apply_received` lập index md5 của `book_dir`, trùng nội dung → bỏ (`res.book_dup`), khác nội dung cùng tên → `(1)` (E6d).
- **Không lạc thư viện**: elite chưa grant → `nil`; `_find_books_dir` lọc candidate ngoài root (E6d).

## 5. Settings keys & bất biến

- `home_dir`: sở thích home, phải nằm trong root (đồng bộ idempotent, giữ thư mục con của user).
- `lastdir`: chỉ root/subtree hợp lệ hoặc sandbox allowlist; còn lại về root (tự chữa khi thoát app).
- `lastfile`: có thể trỏ bản copy cache (`saf-*.epub`) khi mở từ app ngoài → FM không được tin `dirname(lastfile)` mù quáng (guard `showFiles`/`changeToPath` lo).
- `document_metadata_folder` luôn `"hash"` trên elite.
- `syncbox.cfg.ebooks_dir`: trống = tự suy từ home/root; user đã lưu thì tôn trọng.

## 6. Gate (bắt buộc trước khi nói "xong")

`stage-apk.sh` (bump marker nhánh đổi) → `verify.sh --full` exit 0 ×3 nhánh →
`build-apk.sh` 3/3 `BUILD_RESULT=PASS` 0 `^e: ` → `check-docs.sh --hash` exit 0 →
marker trong APK thật (`unzip -p ... deploy-version.txt`) → gỡ + cài máy (KHÔNG
`install -r`, AGENTS.md) → grant tree → test tay → snapshot + SFTP.
Marker hiện hành: FULL `V1.3.83` (480) · LITE `V2.0.58` (465) · ELITE `V3.0.16` (468).
