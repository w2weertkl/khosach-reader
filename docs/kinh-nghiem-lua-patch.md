# Kinh nghiệm LUA / PATCH (koreader)

> Tách từ `AGENTS.md` ngày 2026-11-21 (giữ nguyên nội dung). Đọc khi: sửa `patches/*.lua`, plugin,
> hoặc debug app crash vì script.

- Lua patterns **KHÔNG có `|`** → tách nhánh (verify-v1defaults từng bắt lỗi này).
- Global `_` **không tồn tại** → patch dùng `_()` PHẢI `local _ = require("gettext")`
  (lỗi này crash app: `Failed to run script: … attempt to call global '_'`).
- **Ngược lại cũng crash (máy thật 2026-11-11, verify host lọt):** `for _, x in ...` CÙNG scope
  hàm có `_()` → vòng for **shadow gettext `_`** bằng index (số) → `attempt to call local '_'`.
  Dùng `_i` cho biến vòng for; verify PHẢI gọi mọi hàm UI. Cùng phiên bắt được:
  `lfs.dir` trả **(iterator, dir_obj)** — generic for cần CẢ 2 (thiếu → "directory metatable
  expected, got nil"); JNI member phải `env[0].Field(env, …)` (2 deref — fake JNIEnv trong
  verify phải làm 2 tầng, không được phẳng); verify phải **dofile đọc lại file test vừa ghi**
  (substring-check lọt lỗi `},,` double comma → mất preset sau restart).
- Font face chỉ lấy tên trong `Font.sizemap` (tfont/smallinfofont/xx_smallinfofont…) — sai là crash.
- Priority user-patch: `0` early_once · `1` early (**trước** khi `G_reader_settings` mở file → sửa trực
  tiếp `settings.reader.lua` được, hiệu lực cùng boot) · `2` late (sau UIManager, **trước** khi load
  plugins — coverbrowser chưa load nên phải tự `package.path` + `require` thủ công).
- Patch có pcall, nhưng lỗi **ngoài phạm vi pcall** (vd callback schedule) vẫn giết main script → crash.
- **Plugin TRÙNG 2 nơi (2026-11-13 — "sửa /sdcard mà code vẫn cũ"):** `Assets.bootstrap()` giải nén
  **mọi** `.7z` trong `assets/module` vào `filesDir` (CWD) mỗi khi revision KOReader đổi — gồm cả
  `koreader-deploy.7z` → `filesDir/plugins/<plugin>` = bản CŨ. `extractDeploy()` copy cùng bundle
  sang `/sdcard/koreader` = bản MỚI. `PluginLoader` quét CẢ `plugins` (CWD) + `<datadir>/plugins/`,
  sort path → `/storage/...` trước, `plugins/...` sau → bản CŨ load SAU, **đè `ui.tts`**.
  → md5 trên `/sdcard` khớp **không** chứng minh code đang chạy. Dấu hiệu: log
  `Looking for plugins in directory: plugins` + `.../koreader/plugins/`; "registered to main menu"
  **2 lần**. Fix: `patches/1-01-plugin-dedupe.lua` (priority 1 — xoá bản CWD khi bản datadir tồn tại)
  + `Assets.bootstrap()` bỏ qua `koreader-deploy.7z` + `extractDeploy()` dọn bản cũ.
- `package.loadlib: … [ui/manager]` = require rơi xuống searcher **monolibtic** (module not found) —
  là dòng **thông báo của searcher**, KHÔNG phải stack trace; đừng kết luận thủ phạm từ nó.
- **Bẫy `and` cắt giá trị trả về (05/12, mất 2h debug oan):** `local ok, r = X and pcall(f, ...)`
  LUÔN cho `r == nil` — toán tử `and`/`or` ép kết quả về **1 giá trị** (chỉ call ở vị trí
  cuối explist mới giữ nhiều giá trị). Muốn cả status + return: `local ok, r = pcall(f, ...)`
  (đảm bảo X non-nil trước bằng assert/if riêng). Hậu quả thật: test assert `r1 == true`
  FAIL trong khi code patch đúng — suýt sửa code đang chạy tốt trên máy.

## Mặc định V1 (đang ép mỗi boot — đừng gỡ khi nâng V2)

`1-00-v1-defaults` (language=vi, system_fonts, plugins_disable_external=false) + `2-03-v1-mosaic`
(mosaic_image) + template `settings.reader.lua`. Tiêu chí bàn giao: **máy mới cài APK là chạy đủ,
KHÔNG cần push.sh.**

## Debug crash & test trên máy

Đọc **`ADB-TEST.md`** TRƯỚC khi test máy — logcat nền (`crashReport()` tự `logcat -c` → mất log;
cách đọc `E/NativeThread` + bẫy false positive), bảng tọa độ SM-A546E + bẫy menu/phụ thuộc trạng thái,
dumpsys audio, gõ text bằng keyboard ảo. Điểm chốt: kết luận crash cần ảnh màn + log thật trong
keep.log (đừng tin correlation A/B khi chưa có — V1 từng kết luận sai); trước/sau cài APK: baseline md5
+ marker `/sdcard/koreader/deploy-version.txt`; không launch khi màn hình tắt.
