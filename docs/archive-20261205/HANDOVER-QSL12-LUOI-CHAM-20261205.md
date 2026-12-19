# HANDOVER QSL12 — LƯỚI CHẤM TRÒN 5 LỚP ZIC-ZAC (kèm CHỐT của chủ dự án)
> Viết 05/12/2026. **CHƯA CODE** — bàn giao cho session tiếp theo làm tiếp.
> Trạng thái máy: Tab8C đang cài **V3.0.42-elite-qsl11b** (QSL11b, test PASS).
> Bắt đầu: snapshot `reader-qsl11-20261205` đã có trên SFTP (rollback).

---

## 0. VIỆC ĐẦU TIÊN KHI RA KHỎI PLAN MODE
1. Copy file này vào repo: `cp /home/ad/.opencode/plan/QSL12-LUOI-CHAM-20261205.md /data/reader/HANDOVER-QSL12-LUOI-CHAM-20261205.md`
   + thêm 1 dòng vào `docs/INDEX.md` (tham chiếu .md phải tồn tại — `check-docs` kiểm).
2. Snapshot mới trước khi sửa: `reader-qsl12-start-20261205` (cùng lệnh tar trong AGENTS).
3. Bump marker 3 nhánh **ngay khi sửa bundle** (qsl12) + sửa `verify-lite.lua` cùng lúc.

---

## 1. CHỐT THIẾT KẾ (đã duyệt — không hỏi lại)
| # | Chốt |
|---|---|
| 1 | **5 lớp, đường kính 8 / 6 / 4 / 2 / 1 px** (to nhất trên cùng → nhỏ nhất dưới cùng) |
| 2 | **Màu gradient** 0x77 → 0x88 → 0x99 → 0xAA → 0xBB (đậm trên → nhạt dưới) |
| 3 | **Zic-zac so le theo HÀNG**: lớp chẵn lệch **+½ nhịp** (nhịp 16px → +8px) |
| 4 | **Đồng bộ tròn**: chuyển **chấm cột trái** (2 ngăn ngang + đường chấm dọc) và **chấm dưới header** sang tròn cùng ngôn ngữ |

Nguyên tắc bất di bất dịch: **hạt TRÒN** (không vuông) · **không bao giờ chạm bìa** · **đúng logic dọc/ngang**.

---

## 2. BẰNG CHỨNG CODE (đã khảo sát 05/12 — dùng lại, đừng khảo sát lại)

### 2.1 API vẽ tròn
- `base/ffi/blitbuffer.lua:2004` → `BB_mt.__index:paintCircle(center_x, center_y, r, c, w)`
  — Midpoint circle; `r` = **bán kính**; `w=nil` → đặc; `if r == 0 then return end`.
- Dùng thật trong project: `deploy/patches/2-new-collections-star.lua:52`,
  `deploy/panels/dongho/main.lua:108,126-130`.
- Host-verify **đã stub**: `deploy/verify/verify-qsl-panels.lua:272`
  (`paintCircle = function(_, cx, cy, r, c) …`) → test được trên host.
- ⚠️ Ø1 (lớp nhỏ nhất): `paintCircle(r=0.5)` không ổn (midpoint cần số nguyên) →
  **vẽ `paintRect(cx, cy, 1, 1)`** (1 pixel — vô hình như tròn). Các lớp Ø≥2 → `paintCircle(r = Ø/2)`.

### 2.2 Code hiện tại phải thay (HÌNH VUÔNG + hardcoded)
- `deploy/patches/2-11-qsl-view.lua:366-387` `QSLView.paint_row_dots`:
  - dùng **`bb.paintRect(xx, yc-3, sz, sz, …)`** → vuông ⇒ thay bằng helper tròn;
  - **`rows = 3` cứng** (dòng 372) → sai màn hình ngang;
  - `yc = top + usable*r/3` (dòng 371-376) → bỏ qua title bar + item_margin ⇒ chạm bìa.
- Gọi ở `2-11:813` (trong `cls:paintTo`, sau nền trái, trước `paint_header`).

### 2.3 Geometry thật (đọc từ FileChooser — không hardcode)
- `plugins/coverbrowser.koplugin/main.lua:551-556`:
  `nb_cols_portrait or 3` · **`nb_rows_portrait or 3`** · `nb_cols_landscape or 4` ·
  **`nb_rows_landscape or 2`** → **dọc 3 hàng = 2 dải; ngang 2 hàng = 1 dải**.
- `plugins/coverbrowser.koplugin/mosaicmenu.lua`:
  - `:824` `portrait_mode = Screen:getWidth() <= Screen:getHeight()`;
  - `:852` `item_margin = Screen:scaleBySize(10)`;
  - `:853` `item_height = floor((inner_dimen.h - others_height - (1+nb_rows)*item_margin) / nb_rows)`;
  - `:838-849` `others_height = title_bar.dimen.h + page_info.h (+2)`;
  - `:941` mỗi hàng mới bọc `VerticalSpan{width = item_margin}` → layout:
    `[span m][row1][span m][row2]…`.
- Overlay **chỉ dịch x, y=0** → toạ độ y lưới == y màn hình (an toàn cả 2 hướng):
  - `2-11:178` `ch.dimen = Geom{x=0, y=0, w=right_w, h=H}`;
  - `2-11:145-153` `paintTo` chỉ cộng `ch._qsl_offset_x`.
- `header_h` từ TitleBar thật: `2-11:1035` `fm0.title_bar:getHeight()` (fallback 9% H).

### 2.4 Công thức vị trí dải (CẦN CALIBRATE BƯỚC 1)
```
-- candidate A (dùng title bar làm offset):
row_top(i)    = title_h + i*item_margin + (i-1)*item_height      -- i = 1..rows
row_bottom(i) = row_top(i) + item_height
gap_center(i) = row_bottom(i) + item_margin/2                    -- tâm khoảng trắng hàng i ↔ i+1
-- candidate B (dùng others_height làm offset): thay title_h → others_height
```
- Visual gap giữa 2 bìa ≈ `item_margin + 2×55px` (đệm canh giữa ô QSL9f: ô 496 vs bìa 386)
  ≈ **133px** — đủ cho dải 5 lớp (~28px) + 2×12px an toàn.
- **Calibrate**: screenshot thật (dọc + ngang) → đo tâm khoảng trắng → chọn A hoặc B;
  nghiệm thu **≤4px**. Hằng số để 1 chỗ (`L.dot_row_offset`) để chỉnh nhanh.

---

## 3. THIẾT KẾ DẢI (đã chốt §1)

```
lớp 1: Ø8  r=4  màu 0x77   x = x0 + 0
lớp 2: Ø6  r=3  màu 0x88   x = x0 + 8      ← lệch +½ nhịp (16px)
lớp 3: Ø4  r=2  màu 0x99   x = x0 + 0
lớp 4: Ø2  r=1  màu 0xAA   x = x0 + 8
lớp 5: Ø1  px   màu 0xBB   x = x0 + 0      ← paintRect 1×1
```
- Nhịp chấm ngang **16px**; x từ `x0` đến `x1` (cách mép trong 12px).
- `x0 = (mode=="qsl") and (L.right_x + 12) or 12`; `x1 = L.W - L.margin`.
- **Hard-rule**: `khoảng trắng ≥ cao_dải + 24px` (cao_dải ≈ 8+6+4+2+1 + 4×spacing ≈ 30px);
  nếu thiếu → **bỏ lớp dưới cùng** lần lượt (5→4→3→…); vẫn thiếu → **không vẽ dải**.

---

## 4. CÁC BƯỚC LÀM (theo thứ tự)

### B1. Calibrate offset (trên máy thật, trước khi chốt code)
- Dọc: vào QSL → screenshot → measure `gap_center` thật (soi2 bìa liền kề) →
  đối chiếu candidate A/B → chốt `L.dot_row_offset`.
- Ngang: `adb shell wm size` + xoay (`accelerometer`/xoay tay) → screenshot →
  xác nhận **nb_rows=2 → 1 dải**.

### B2. Code `deploy/patches/2-11-qsl-view.lua`
1. Helper (một chỗ duy nhất):
```lua
-- Vẽ 1 hạt TRÒN (Ø = d) — tròn thật qua paintCircle; Ø1 → pixel đơn.
function QSLView.paint_dot(bb, cx, cy, d, color)
    if d <= 1 then
        pcall(bb.paintRect, bb, cx, cy, 1, 1, color)
    else
        pcall(bb.paintCircle, bb, cx, cy, math.floor(d / 2), color)
    end
end
```
2. `QSLView.grid_dot_bands(scr, L)` — **precompute** vào `L.dot_bands` (mảng
   `[{cx, cy, d, color}, …]`), gọi ở: `build()` · `reflow()` · `apply_view_mode()`
   (chuyển dàn → geometry đổi → tính lại).
   - `rows = (ch and ch.nb_rows) or (portrait and 3 or 2)` — đọc `ch.nb_rows` trước;
   - `bands = rows - 1` (dọc 2 · ngang 1);
   - y theo §2.4 (đã calibrate); x theo §3;
   - hard-rule §3; **sort theo y** để vẽ từ trên xuống.
3. `paint_row_dots` → **chỉ render** `L.dot_bands` bằng `QSLView.paint_dot` (bỏ hết `paintRect` square + bỏ `rows=3`).
4. **Đồng bộ tròn (chốt 4)**:
   - `hdots` (ngăn chấm ngang cột trái, `2-11` ~dòng 320) → `paint_dot` Ø4 (r=2, 0x77);
   - chấm dọc `div_x` (~dòng 327) → `paint_dot` Ø4;
   - chấm dưới header (`paint_header`, ~dòng cuối) → `paint_dot` Ø2 (0x77) — nhẹ hơn, giữ nhịp.
   - Giữ nguyên `L.dot=4`, `L.dot_gap=10` (chỉ đổi hình dạng).
5. `paintTo`: giữ thứ tự nền trái → dots → header (như hiện tại, `2-11:810-816`).

### B3. Verify (`deploy/verify/verify-qsl-panels.lua`) — thêm 5 case
- (a) mock geometry **dọc** (`nb_rows=3`, `item_height/item_margin/title_h` giả lập) →
  **đúng 2 dải**, tâm ≤4px so công thức;
- (b) mock geometry **ngang** (`nb_rows=2`) → **đúng 1 dải** (chứng minh không cắt bìa);
- (c) nguồn: `paint_row_dots`/`paint_dot` dùng **`paintCircle`**, **không còn `paintRect` vuông**
  trong `paint_row_dots` (trừ nhánh Ø1);
- (d) 5 lớp: Ø **giảm dần** 8/6/4/2/1 · màu **giảm dần** 0x77→0xBB · lớp chẵn **lệch +8px**;
- (e) hard-rule: khoảng trắng mock < cao_dải+24 → **giảm lớp/bỏ dải**.
- Kỳ vọng: QSL **93 + 5 = 98/0** (cập nhật số vào AGENTS gear).

### B4. Gate + build + test
```bash
# bump marker 3 nhánh (qsl12) + verify-lite trước
ELITE=1 bash deploy/stage-apk.sh && bash deploy/verify.sh --full      # exit 0
bash deploy/stage-apk.sh && bash deploy/verify.sh --full              # FULL
LITE=1 bash deploy/stage-apk.sh && bash deploy/verify.sh --full       # LITE
bash deploy/build-apk.sh elite                                        # BUILD_RESULT=PASS
adb install -r deploy/apk/KhoSachElite-V3.0.43-elite-qsl12-*.apk
```
Test máy Tab8C:
1. Dọc: QSL → lưới → **zoom ảnh 2 dải** (chứng minh tròn + không chạm bìa);
2. **Xoay ngang** → lưới → **1 dải** (nb_rows=2) + ảnh;
3. Chuyển qsl↔grid↔list → dải tự tính lại (không sót/không thừa);
4. Đo pixel: tâm dải giữa 2 hàng, khoảng cách tới bìa ≥12px;
5. `adb logcat -d | grep -c 'Patching failed'` = 0.

### B5. Docs + backup
- `docs/apk-registry.md` (dòng APK + máy Tab8C) · `STATE.md` (marker + entry §5) ·
  `HANDOVER-QSL12-…` §kết quả · `AGENTS.md` gear QSL → số mới.
- Chạy lại `verify.sh --full` (check-docs) + `check-docs --hash` exit 0.
- Snapshot `reader-qsl12-20261205` + ảnh → `sftp:/home/admin/backup/koreader/giao-dien/qsl12-20261205/`.

---

## 5. RỦI RO ĐÃ LƯỜNG
- Offset `title_h` vs `others_height` lệch vài px → calibrate B1 (1 hằng số).
- `ch` chưa init lúc boot → fallback hướng (3/2 hàng) + `Screen:getWidth/Height`.
- `apply_view_mode` đổi `inner_dimen` → **bắt buộc** gọi lại `grid_dot_bands`.
- `paintCircle` r phải nguyên (≥1) → Ø1 dùng `paintRect 1×1`.
- Đừng sửa marker/test chung 1 lượt với file khác (bẫy đã ghi AGENTS).

## 6. NGOÀI PHẠM VI (giữ nguyên, làm sau)
- Ô tìm kiếm nhanh (đang hoãn — rò tap trong dialog, xem HANDOVER §8.3) ·
  icon dòng LỌC + 🔍/đếm · banner/lịch/"SẮP TỚI" theo wireframe.

---

## 7. KẾT QUẢ (phiên 05/12 — code + gate + build, CHƯA TEST MÁY)
- Code: `paint_dot` + `grid_dot_bands` (precompute `L.dot_bands`, sort y) + `paint_row_dots`
  chỉ render + đồng bộ tròn 4 chỗ (hdots/div/header/icon) + hook `build`/`apply_view_mode`.
  Hằng số calibrate: `QSLView.dot_row_offset = 0` (chờ đo ảnh máy, nghiệm thu ≤4px).
- Verify QSL **100/0** (93 cũ + 7 case 6.8: a×2/b/c/d×2/e; 6.2 chuyển sang assert tròn;
  6.8 bọc function riêng — chunk chính vượt 200 local của Lua 5.1).
- Gate `verify --full` **exit 0 ×3 nhánh** (FULL 54 · LITE 61 · ELITE 61 · V-PROTOTYPE 370 ·
  CHECK_DOCS_OK). Marker FULL `V1.3.110-qsl12-20261205` · LITE `V2.0.85-lite-qsl12-20261205`
  · ELITE `V3.0.43-elite-qsl12-20261205`.
- Build ELITE PASS: `deploy/apk/KhoSachElite-V3.0.43-elite-qsl12-debug-20261205.apk`
  (180.053.451 B, sha256 `2a39c400ded2…`, ký debug, 0 `^e: `, ABI arm64 11 .so).
- TREO (host không có adb): B1 calibrate + test Tab8C (dọc 2 dải / ngang 1 dải /
  qsl↔grid↔list / đo pixel ≥12px / `Patching failed`=0) + snapshot `reader-qsl12-20261205`
  + ảnh SFTP `giao-dien/qsl12-20261205/`.

---

## 8. QSL13 (05/12) — SỬA 4 LỖI THEO PHẢN HỒI TEST MÁY QSL12 (code + gate + build, CHƯA TEST MÁY)
Phản hồi Tab8C trên V3.0.43-qsl12: (1) nút phải cao, bấm dễ trúng menu chính;
(2) dải "." chưa cách đều; (3) hạt còn nhỏ; (4) tìm kiếm cần ô nhập + bấm Tìm.
Khảo sát gốc: (1) icon tính từ `header_h` 9%H cũ nhưng build đè bằng title thật
sau mà không layout lại + tap hụt forward xuống FM, lọt zone `DTAP_ZONE_MENU`
(y<1/8H) → mở menu; (2) tâm dải đoán từ công thức, chưa đo B1; (3) nhịp 16 không
chứa Ø16; (4) `open_search` đóng overlay trước → dialog chìm + rò tap xuống lưới.
Sửa `2-11`: `layout_header()` (gọi lại sau override; `icon_y = header_h-size-6`,
hit-test cột full cao ±8px; miss ở QSL → nuốt, grid/list giữ forward) ·
`live_cover_rows()` (đọc `FrameContainer` bìa đã paint: `item[1][1][1].dimen.y/h`,
tâm = giữa mép bìa, hard-rule theo khoảng thật từng dải) · `DOT_BAND_D =
{16,14,12,10,6}`, nhịp 24/lệch +12/spacing 3 (cao dải 70, cần gap ≥94) ·
`open_search` giữ overlay làm lá chắn + InputDialog (ô nhập + nút **Tìm**,
`is_enter_default`; chỉ bấm Tìm mới `set_search`).
Verify QSL **109/0** (+16 case 6.8: a×2/b/c×2/d×3/e×2/f×3/g×2/h; paint=false bắt
được ngay khi thiếu `paint_row_dots` sau refactor) · `verify --full` **exit 0 ×3**
(FULL 54 · LITE 61 · ELITE 61 · V-PROTOTYPE 370 · CHECK_DOCS_OK). Marker FULL
`V1.3.111-qsl13-20261205` · LITE `V2.0.86-lite-qsl13-20261205` · ELITE
`V3.0.44-elite-qsl13-20261205`. Build ELITE PASS:
`deploy/apk/KhoSachElite-V3.0.44-elite-qsl13-debug-20261205.apk` (180.053.451 B,
sha256 `4a2ddd540008…`, ký debug, 0 `^e: `, arm64 11 .so).
TREO (host không có adb): test Tab8C — bấm từng icon không mở menu oan · dải cân
±6px/không chạm bìa · gõ + bấm Tìm lọc đúng · `Patching failed`=0.

---

## 9. QSL14 (05/12) — VÒNG ĐỜI ĐỌC SÁCH + LUỒNG TAP + TEST MÁY PASS
Phản hồi Tab8C trên V3.0.44: (1) mở sách mà overlay QSL vẫn đè lên trang đọc
(ảnh chụp: cột trái + header + chấm vẽ trên trang sách Animorphs), thoát ra lỗi
(phải force-stop); (2) bấm top màn hình không mở được menu KOReader (sai luồng);
(3) dòng "Thư viện" ở ô trái phải hạ xuống ngang nút chức năng phải — CHƯA RÕ
(thiếu ảnh, chờ user); (4) overlay đè menu: bấm nút chỉnh lưới lại mở menu KOReader.
Sửa `2-11` (marker `qsl14`): `cls:onShowingReader`/`onSetupShowReader` tự đóng
overlay khi mở sách (broadcast tới mọi widget nên không return true) + bọc lazy
`ReaderUI.onClose` hẹn 0.3s mở lại trang chủ QSL (cờ `_return_after_read`, chỉ khi
trước đó QSL đang mở) + `QSLView.close()` + `show()` guard `is_open`;
miss GẦN cụm icon (`x >= menu_x - pad`) → nuốt mọi chế độ, miss XA + fallthrough
cột trái → forward FM (giữ menu stock, FM chỉ có touch-zone menu cho tap);
tìm kiếm: log nhánh icon + hiện dialog trễ 0.5s né tap-ma Tab8C + cờ
`_search_opening` + `deny_keyboard_hiding`.
Verify QSL **116/0** (+6 case j/k/l). Giữa chừng vấp bẫy TEST (không phải code):
`local a, b = X and pcall(f, ...)` cắt về 1 giá trị → `r1` luôn nil dù code đúng —
suýt sửa code đang chạy tốt; đã ghi vào `docs/kinh-nghiem-lua-patch.md` + case (k)
viết lại không dùng `and`.
Gate `verify --full` **exit 0 ×3** (FULL 54 · LITE 61 · ELITE 61 · V-PROTOTYPE 370 ·
CHECK_DOCS_OK). Marker FULL `V1.3.112-qsl14-20261205` · LITE `V2.0.87-lite-qsl14-20261205`
· ELITE `V3.0.45-elite-qsl14-20261205`. Build ELITE PASS:
`deploy/apk/KhoSachElite-V3.0.45-elite-qsl14-debug-20261205.apk` (180.053.451 B,
sha256 `e3f4b3fde378…`, ký debug, 0 `^e: `, arm64 11 .so).
**TEST TAB8C PASS** (05/12, chủ dự án test tay trên V3.0.45): mở app → trang chủ đúng ·
bấm menu KOReader pass · mở 1 sách, lật vài trang · menu > thoát ra đúng · mở app lại,
mở sách khác, thoát OK · tìm sách pass · không lỗi nghiêm trọng.
`Patching failed` chưa đo lại (mất kết nối adb cuối phiên — đo bù đợt sau).
Ảnh test: `sftp:…/giao-dien/qsl14-20261205/` (chờ đẩy — xem snapshot).
Việc còn mở: (a) vị trí dòng "Thư viện" — chờ ảnh/user chốt; (b) xoay ngang 1 dải
(optional, code đã có, host-test xanh); (c) `Patching failed`=0 (đo bù khi nối adb).

## 10. QSL15 (05/12) — LỌC THẬT 6 PRESET (+ keyword AND) — TEST MÁY PASS

**Phạm vi (F1)**: thay 6 dòng lọc tĩnh (`FILTER_ROWS`, build ghi "KHÔNG lọc thật") bằng lọc
thật: `Tất cả / Đang đọc / Chưa đọc / Đã xong / Yêu thích / Bộ sưu tập`; giữ nguyên tìm kiếm
keyword; keyword + preset = **AND**. Ngoài phạm vi (giữ nguyên): lịch, nhắc việc/Sắp tới, icon
modern, newsstand, A54.

**Nguồn sự thật (đã khảo sát, file:dòng — không đoán)**
- Trạng thái đọc = `summary.status` trong sidecar, đọc bằng `BookList.getBookStatus()`
  (`koreader/frontend/ui/widget/booklist.lua:476-479`; cache `book_info_cache` `:16` +
  `:442-456` → lần đầu parse sidecar, các lần sau O(1)). Giá trị: `new` (chưa mở) /
  `reading` / `complete` / `abandoned`.
- Yêu thích / Bộ sưu tập = `ReadCollection`
  (`frontend/readcollection.lua:10` file `settings/collection.lua`; `isFileInCollection` `:108`;
  `getCollectionsWithFile` `:125`). Patch **chỉ đọc**, không ghi file collection.
- Preset đang chọn = file riêng `settings/qsl_filter.lua` (LuaSettings) — **ngoài bundle**,
  bundle không đè (PLAN §9.8). `datastorage.getSettingsDir()` (fallback `getDataDir`).
- Chi phí: "Chưa đọc" chỉ stat sidecar (`hasBookBeenOpened`, `booklist.lua:458-466`) — rẻ;
  "Đang đọc/Đã xong" parse sidecar lần đầu (`docsettings.lua:221-296`) rồi cache. Đo trên
  Tab8C, thư mục 27 mục: **50–102ms** lần đầu mỗi preset, 1–18ms các lần sau.

**Cách làm (trong `deploy/patches/2-11-qsl-view.lua`)**
- `QSLView.PRESETS` (6 key/label) + `FILTER_ROWS` suy ra từ đó (giữ API cũ).
- `QSLView.apply_filters()`: ảnh chụp `item_table` đầy đủ (`_qsl_filter_saved`), lọc preset
  **chỉ cho sách** (`it.is_file == true`), **thư mục luôn giữ** để còn điều hướng; keyword lọc
  mọi mục như hành vi cũ; gọi `ch:switchItemTable(...)` (cùng đường tìm kiếm QSL10) → lưới
  mosaic/list tự cập nhật.
- `set_filter(idx)` (tap dải lọc) + `filter_row_at(L,x,y)` (hit-test thuần số) + dòng chọn
  **đảo màu** (nền `0x22` + chữ trắng) trong `paintTo`.
- `clear_search_state()`: đổi thư mục → keyword rỗng + preset "Tất cả" (+ ghi lại file preset).
- Mọi `require`/lời gọi mô-đun bọc `pcall`; thiếu BookList/ReadCollection → chỉ còn thư mục,
  không sập màn/menu.

**Gate**: QSL **130/0** (+14 case: thứ tự preset · 5 preset theo dữ liệu stub · keyword AND ·
hit-test · tap đổi preset · đảo màu + setDirty full · file preset ngoài bundle · clear khi đổi
thư mục · thiếu module vẫn an toàn). `verify --full` **exit 0 ×3 nhánh** (FULL 494 / LITE 479 /
ELITE 482 file · V-PROTOTYPE 370 · CHECK_DOCS_OK). Marker FULL `V1.3.113-qsl15-filter-20261205` ·
LITE `V2.0.88-lite-qsl15-filter-20261205` · ELITE `V3.0.46-elite-qsl15-filter-20261205`.

**Build + test máy**: `KhoSachElite-V3.0.46-elite-qsl15-filter-debug-20261205.apk`
(180.057.547 B, sha256 `6a0b13a65c654695c3e39b0e69019a8e2e3928dbbb5488b8f7b572ad425551d4`,
0 `^e: `), `install -r` giữ SAF + re-extract bundle (`copied=481 skipped=1`).
**Test Tab8C PASS**: boot→trang chủ · `Đang đọc` **11** · `Chưa đọc` **16** · `Đã xong` **2** ·
`Yêu thích` **2** · `Bộ sưu tập` **2** (trên 27 mục; đổi 1 sách sang "Đã hoàn thành" →
reading 12→11, complete 0→1 đúng ngay) · keyword "don" → 1 · AND `Đang đọc`+don → 1 ·
`Đã xong`+don → 0 · mở sách 2 lần overlay tự đóng, thoát không lỗi ·
`adb logcat -d | grep -c 'Patching failed'` = **0**.

**Ghi chú vận hành**
- Preset **nhớ qua lần mở app** (file `qsl_filter.lua`); **đổi thư mục → về "Tất cả"**.
- "Đang đọc" chỉ gồm status `reading`; sách `abandoned` (Tạm dừng) không thuộc preset nào
  ngoài "Tất cả" (giữ đúng dữ liệu KOReader, không tự gộp).
- Thư mục (và ô ảo "AI study") luôn hiện ở mọi preset → số đếm trong log gồm 1 mục thư mục.
- Máy test có thêm 1 mục favorites (sách `03-Than Thoai Hy Lap`) để kiểm preset Yêu thích;
  nằm trong `settings/collection.lua` của máy, không trong repo.
- Lỗi hiển thị nhất thời: lần vẽ đầu sau khi cài bundle mới, nhãn cuối "Bộ sưu tập" từng bị
  cắt trên ảnh chụp; các lần vẽ sau đủ nét (đã kiểm 3 lần) — không phải lỗi code.
- Snapshot `reader-qsl15-20261205` (tar.gz + sha256 + marker + apk-sha256) đã `docker cp`
  sang `sftp:/home/admin/backup/koreader/`; ảnh test ở
  `sftp:/home/admin/backup/koreader/giao-dien/qsl15-20261205/` (01 lọc Đang đọc · 02 lọc Tất cả ·
  03 boot sau cài · 04 dialog tìm kiếm).
