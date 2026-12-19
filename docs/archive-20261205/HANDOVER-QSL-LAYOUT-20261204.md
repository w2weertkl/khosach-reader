# HANDOVER — QSL layout: 6 → 9 sách + cột trái chia 1/3 (04/12/2026)

> **Trạng thái: QSL9c — TEST MÁY PASS 04/12.** Bản đang chạy trên Tab8C: ELITE
> `V3.0.33-elite-20261204` (`KhoSachElite-V3.0.33-elite-qsl9c-debug-20261204.apk`,
> sha `eaf51d365440…`). Bản trước: QSL8 `V3.0.30` (`8c714ced3667…`).
> Ảnh QSL8 cũ: `sftp:/home/admin/backup/koreader/giao-dien/qsl7-20261204/`; ảnh QSL9:
> `sftp:/home/admin/backup/koreader/giao-dien/qsl9-20261204/`.
> **§7 = đã làm gì + 5 bẫy bắt trên máy + test checklist** (đọc trước khi sửa tiếp).

## 0. Nguyên văn yêu cầu (chủ dự án, 04/12)

1. "Giao diện hiện tại hiện chỉ thấy được 6 cuốn sách > giảm kích thước sách để tăng số
   lượng thành 9 (hướng đề xuất là giảm chiều ngang cho cột trái để tăng phần sách)".
2. "Layout chưa được cân đối, cột trái là 3 phần nên ta chia tỉ lệ 1/3 cho mỗi phần
   (nhìn sẽ cân đối hơn)".
3. "Chia ô cột trái đều nhau, còn phải chia các chữ trong ô thứ nhất (ô lọc sách
   thư viện) — các chữ trong đó phải dàn đều vào ô cân đối." (04/12, bổ sung)
4. "Kích thước font chữ của thời tiết phải tăng thêm — hiện trên Tab8C không thấy."
   (04/12, bổ sung — ý là chữ quá nhỏ/khó đọc)

## 1. Vì sao hiện chỉ thấy 6 sách (đã kiểm trên máy)

- QSL **không thu nhỏ FileManager**: nó là overlay toàn màn hình, chỉ *vẽ* nửa trái
  (`2-11`, `cls:paintTo`), còn lưới sách phía sau vẫn layout **3 cột cho cả 1404px**.
- Cột trái phủ x=0…540 → che **trọn cột 1** và mép trái cột 2 → chỉ còn **2 cột × 3 hàng =
  6 bìa** nhìn thấy. (Ảnh `09-…`.)
- **Quan trọng**: overlay là widget top-most; `UIManager:sendEvent` chỉ giao cho nó, và
  nó **nuốt mọi chạm ngoài ô lớn** → hiện **không bấm/lật trang được ở vùng sách**
  (đã thử trên Tab8C: chạm bìa + nút lật trang không ăn). Vì vậy muốn "9 sách" thì
  phải làm **cả 2**: (a) lưới nằm gọn trong vùng phải, (b) chuyển tiếp sự kiện ra ngoài.

## 2. Việc 1 — 6 → 9 sách, có 3 đường

### A. (KHUYẾN NGHỊ) Thu hẹp cột trái + reflow FileChooser sang vùng phải + forward input
Đúng hướng chủ dự án đề xuất; đây cũng là "mode thật" đã ghi ở handover QSL-MENU §7B.
- **Số đo đề xuất (dọc 1404×1872)**: cột trái `left_w = 400` (28.5%, hiện 450) →
  `div_x = 465`, `right_x = 490`, `right_w = 874`. Vùng sách 874×1792 đủ **3 cột × 3 hàng**
  (bìa ~270×~400) = **9 sách**; chạm được.
- **Reflow**: khi mở QSL, lưu `chooser.dimen` cũ; đặt
  `chooser.dimen = Geom:new{x=right_x, y=0, w=right_w, h=H}` rồi gọi
  `chooser:onScreenResize(dimen)` (Menu → `init`) **hoặc** `chooser:_recalculateDimen()`
  + `chooser:updateItems(1, true)`. Khi đóng: trả `dimen` cũ + `updateItems`.
  File: `koreader/frontend/ui/widget/menu.lua:1316` (`onScreenResize`),
  `coverbrowser.koplugin/mosaicmenu.lua:785-814` (`nb_cols/nb_rows`, `item_width/height`).
- **Forward input** (bắt buộc): thêm `cls:handleEvent(ev)` trong `2-11`:
  - chạm ngoài vùng trái (`ev.pos.x >= right_x`) → `return FileManager.instance:handleEvent(ev)`
    (lưu `self._fm = FileManager.instance` lúc build);
  - trong vùng trái → xử lý như hiện tại (slot tap / Back đóng).
  - Tránh double-handle: chỉ forward khi không thuộc `_slot_geom` và không phải phím Back.
- **Title bar**: FM title bar vẫn full-screen (chữ "KOREADER" ở giữa, icon home bị che).
  Chấp nhận ở bước 1; nếu cần, dời title bar vào vùng phải (việc riêng).
- **Rủi ro**: `Menu:onScreenResize` gọi `init()` có thể reset path/focused_file →
  test mở thư mục con, back, đổi trang; nếu reset, dùng `_recalculateDimen` thay vì `init`.
  Touch zone của FM tính theo `dimen` mới (kiểm bằng chạm bìa/▸).

### B. (Nhanh, chỉ để nhìn) Tăng số cột mosaic khi QSL mở
- Đặt `fc.nb_cols_portrait = 5`, `fc.nb_rows_portrait = 3`, `updateItems` khi mở; khôi phục
  khi đóng (giá trị trong `BookInfoManager`: `nb_cols_portrait`/`nb_rows_portrait`).
- Với cột trái 450: 5 cột × 280 → che ~1.9 cột → còn ~3 cột × 3 hàng = 9 **nhìn thấy**,
  nhưng **2 cột bị che là không dùng được** và **vẫn không chạm được** nếu chưa làm forward.
  Chỉ dùng làm fallback/so sánh, không phải giải pháp.

### C. Không khuyến nghị — reparent chooser vào container `[panel | chooser]`
Đúng bản chất nhất nhưng đụng layout nóng của FM (resize, rotation, refresh); để sau nếu A
chưa đủ mượt. Ghi ở handover QSL-MENU §7C.

## 3. Việc 2 — cột trái chia 3 khối 1/3 (ĐÃ LÀM — QSL9)

Hiện tại (dọc): lọc **432** · ô lớn **870** · ô nhỏ **300** → lệch. Đã đổi thành
**3 khối bằng nhau** (đúng 1/3 chiều cao nội dung):
- Nội dung = `H − 2×40 = 1792`; 2 ngăn chấm = `2×(8 + 2×12) = 64` → mỗi khối
  **`section_h = (1792 − 64) / 3 = 576`**.
- Dọc 1872: `filter_y=40, filter_h=576` (**bỏ header 36 → 6 hàng pitch 96**) ·
  `sep1=628` · `large_y=648, large_h=576` · `sep2=1236` · `small_y=1256, small_h=576` ·
  đáy 1832.
- Ngang 1404: `section_h = (1404 − 80 − 64) / 3 = 420`; pitch lọc `420/6 = 70`;
  `large_h=420`; **ô nhỏ hiện lại** (block 420 đủ chỗ).
- Chữ trong khối lọc: 6 dòng dàn đều **suốt chiều cao khối** (pitch 96/70), mỗi dòng
  **canh giữa cả dọc (trong dải) lẫn ngang (trong cột)** — không còn dồn lên đầu + lệch trái.
- Đồng hồ/thời tiết: cỡ chữ co theo **cả w và h** (dọc 400×576 / ngang 540×420), cả khối
  được **canh giữa dọc** bằng đo trước (`ctx.text{measure=true}`) — không dồn lên đầu.
- Sửa: `deploy/patches/2-11-qsl-view.lua` `QSLView.layout` (1 nhánh chung, không còn
  if dọc/ngang riêng) + `paintTo` (chữ lọc/nút ô nhỏ canh giữa) · `deploy/panels/dongho/main.lua`
  `M.paint` (font + bố cục động) · `2-10` thêm `opt.measure` cho `QSL.draw_text`.
- Verify: case 6.1 (400/465/490/874 + 576 + mốc 628/648/1236/1256/1832), case chấm
  (dùng `VL.right_x`/`VL.left_x+left_w`), case pitch 96 + canh giữa, case measure,
  case ngang 540/420/pitch 70; QSL **77/0**.

## 4. Việc nhỏ còn lại (ghi để không quên)

- Log `qsl-view: đã gắn mục menu Quản lý sách (đầu tab Chức năng)` — **chuỗi cũ**, thực tế
  đã chuyển sang Chế độ hiển thị + tab tools; sửa 1 dòng khi build tới.
- Nút "Đổi mô-đun" vẫn là placeholder (bước 3) — sau khi ô nhỏ 576px có thể đặt danh sách
  mô-đun (Lịch/Đồng hồ/…) vào đây.
- Mục "Thời tiết" trong tab Cài đặt đang nằm **cuối** danh sách (append theo
  `sorting_hint="setting"`); muốn lên đầu thì thêm vào order `setting` của
  `deploy/settings/filemanager_menu_order.lua` (nhớ order thay CẢ mảng).
- Bài học QSL8: `UIManager:setDirty` **chỉ nhận widget top-level** (`_window_stack`);
  gọi trên ô con = không vẽ. Luôn `setDirty(QSL._view, ...)`.
- Ảnh hưởng khi đổi layout: `ADB-TEST.md` có toạ độ cũ của QSL (nếu dùng lại test tay).

## 5. Kế hoạch thực hiện (ĐÃ XONG L1+L2, chờ test máy)

1. ✅ **L1** (layout 1/3 + chữ lọc dàn đều + font thời tiết): `2-11` + `dongho` + `2-10`
   (measure) + verify. Gate ELITE xanh.
2. ✅ **L2** (9 sách): `set_book_area` (dimen/inner_dimen + `updateItems`) + `onGesture`
   forward chạm vùng phải xuống `FileManager.instance:handleEvent` + `restore_book_area`
   khi đóng/xoay. Verify có case fake FileChooser + fake FM.
3. ✅ Build ELITE `V3.0.33` → cài `install -r` Tab8C → **test tay PASS** (mục §7.3) →
   registry (§1d + máy Tab8C) + STATE + ảnh SFTP + snapshot `reader-qsl9-20261204`.

## 6. Lệnh mở đầu phiên sau

```bash
cd /data/reader && export ADB=$HOME/bin/platform-tools/adb DEV="-s 9E0C3DC4"
$ADB $DEV shell "logcat -d | grep -aE 'qsl|dongho|Patching failed' | tail -20"
# mở QSL: menu FM → Chế độ hiển thị → Quản lý sách (hoặc tab tools)
# kiểm nhanh hiện trạng: $ADB $DEV exec-out screencap -p > /tmp/opencode/qsl-before.png
# đọc code: deploy/patches/2-11-qsl-view.lua (layout + screen_class); 2-10 (geo slot)
#           koreader/frontend/ui/widget/menu.lua:1316; coverbrowser/mosaicmenu.lua:785-814
```

## 7. QSL9 — đã làm gì (04/12, chờ test máy)

### 7.1 Code
- `deploy/patches/2-11-qsl-view.lua`
  - `layout(W,H)`: 3 khối `section_h = (H − 2×40 − 2×32)/3` → **576 dọc / 420 ngang**;
    lọc bỏ header 36 → pitch **96 dọc / 70 ngang**; cột trái dọc **400** (trước 450) →
    `div_x=465`, `right_x=490`, `right_w=874`; ngang giữ 540 (`div_x=605`, `right_w=1202`);
    ô nhỏ **luôn hiện** cả 2 chiều.
  - `paintTo`: 6 dòng lọc dàn đều suốt khối + **canh giữa dọc/ngang**; nút “Đổi mô-đun”
    canh giữa khối ô nhỏ.
  - `set_book_area(scr,L)`: lưu `dimen/inner_dimen/page` cũ, đặt cho FileChooser
    `right_w×H`, gọi `updateItems(nil,true)` → mosaic tự tính 3 cột × 3 hàng = **9 bìa**.
  - `restore_book_area(scr)`: trả full-screen khi đóng (chỉ chủ sở hữu hiện tại; xoay máy
    màn mới nhận quyền trước khi màn cũ đóng).
  - `cls:onGesture(ev)`: `pos.x >= right_x` → `FileManager.instance:handleEvent(ev)`;
    vùng trái giữ nguyên (slot tap / nút / Back).
- `deploy/patches/2-10-qsl-panels.lua`: `QSL.draw_text` thêm `opt.measure` (trả w,h,
  **không vẽ**) để mô-đun canh giữa khối trước khi vẽ.
- `deploy/panels/dongho/main.lua` `M.paint`: cỡ chữ co theo **cả w và h**
  (dọc 400×576: giờ ~120px, ngày 34, nhiệt độ 48, chi tiết 28; ngang 540×420: giờ 100,
  ngày 25, nhiệt độ 42, chi tiết 24 — trước đây cố định 22–34px nên Tab8C gần như không thấy);
  đo trước bằng `measure` rồi **canh giữa cả khối**; icon 56–96px; các dòng thời tiết
  xếp theo chiều cao đo thật (không còn offset cứng 30/78/108/138/176).
- Marker: **FULL `V1.3.100-s2s3r-20261204` (494) · LITE `V2.0.75-lite-s2s3r-20261204` (479) ·
  ELITE `V3.0.33-elite-20261204` (482)**; `verify-lite` cập nhật 3 marker.

### 7.2 Gate
- `verify --full` (ELITE stage): **exit 0** — FULL 54 · LITE 61 · ELITE 61 · **QSL 77/0** ·
  TTS 316/0 · WRITENOTE 357/0 · V-PROTOTYPE 370 · SYNCBOX · CHECK_DOCS_OK.
  (FULL/LITE chạy lại sau khi stage từng nhánh.)

### 7.3 Test tay trên Tab8C (bắt buộc, theo thứ tự)
1. Mở QSL: cột trái **3 khối đều** — lọc (6 chữ dàn đều, canh giữa) / đồng hồ + thời tiết
   (chữ to đọc được) / ô nhỏ.
2. Vùng phải: **3 cột × 3 hàng = 9 bìa**, bấm bìa mở sách được; nút lật trang ăn.
3. Trong sách: Back về FM bình thường; đóng panel (Back ở FM) → lưới **trả full-screen**
   3 cột như cũ.
4. Xoay ngang: 3 khối 420, ô nhỏ hiện, 9 bìa vẫn bấm được; xoay lại dọc không lệch.
5. Mở thư mục con/back/đổi trang khi panel mở → không reset path, không nhảy trang.
6. `logcat | grep -c 'Patching failed'` = 0; không CrashReport.
**Kết quả 04/12: PASS cả 6 mục** (ảnh `qsl9-20261204/01…05`); đã bấm bìa Seneca mở sách,
lật trang 1→2, Back trả full-screen, xoay ngang 420px gọn; marker trên máy `V3.0.33`.

### 7.4 Rủi ro đã lường trước
- `updateItems` **không** gọi `Menu:init` (không reset path/page) — chỉ đổi `inner_dimen`.
- Tap bìa phụ thuộc `MosaicMenuItem.dimen` được cập nhật lúc **paint**; nếu vừa mở panel
  mà bấm ngay trước khi FM repaint có thể lệch 1 nhịp (chấp nhận, test xác nhận).
- Title bar FM vẫn full-width (chữ “KOREADER” giữa màn, icon home bị panel che) — như ghi
  ở §2A; nếu cần dời title bar sang vùng phải thì làm việc riêng.

### 7.5 Lỗi bắt trên Tab8C 04/12 (đã vá) — 5 bẫy thật
1. **Crash `uimanager.lua:1160`** khi mở QSL: `UIManager:setDirty(fm, "all")` —
   `"all"` là **widget** đặc biệt, không phải `refreshtype`; `refresh_modes["all"]` = nil
   → `update_mode` so sánh nil. Sửa 2 chỗ (mở + đóng panel) → `setDirty(fm, "full")`.
2. **Lưới vẫn 2 cột to**: `CoverMenu:updateItems` **bỏ qua `_recalculateDimen`** khi
   `no_recalculate_dimen=true` → `item_width` vẫn tính theo 1404px. Phải gọi
   `ch:updateItems(nil, false)` (recalc) sau khi đặt `inner_dimen`.
3. **Số trang bị cắt mép phải**: footer/mũi tên trang dựng lúc `Menu:init` với bề rộng
   full-screen → thêm `QSLView.set_footer_width(ch, w)` (thu `OverlapGroup` + footer về
   `right_w`), trả lại `L.W` khi đóng.
4. **Bấm bìa không mở sách**: `InputContainer:onGesture(ges)` nhận **bảng ges**, không phải
   `Event`. Forward nguyên `ges` vào `fm:handleEvent` → `event.handler` = nil, FM không
   làm gì. Sửa: bọc `Event:new("Gesture", ges)` rồi mới `handleEvent`; verify kiểm
   `last_ev.handler == "onGesture"`. (Test tay: bấm bìa Seneca → mở đúng sách.)
5. **Ngang 420px tràn ngăn chấm**: font lớn hơn (120px giờ + 48px nhiệt độ) vượt khối →
   hạ hệ số theo `h` (`big = h×0.20`, `temp = h×0.085`, `icon = h×0.15`, gap2 = h×0.04);
   test ngang: `Cao 28/Thấp 21` nằm trên ngăn chấm, không bị gạch ngang chữ.
- Thêm case verify 6.7: mọi `refreshtype` phải nằm trong bảng mode hợp lệ
  (a2/fast/ui/partial/[ui]/[partial]/flashui/flashpartial/full) và case kiểm
  `last_norecalc == false` → QSL **77/0**.
- **Bài học marker**: build lại với **cùng marker** thì `Assets` KHÔNG giải nén bundle mới
  (`copied=… skipped=1`) → máy vẫn chạy code cũ dù vừa `install`. Sửa bundle lần nữa
  **phải bump marker** (QSL9c: `V3.0.33` / `V2.0.75` / `V1.3.100`).
- **Bài học**: đừng nhầm `setDirty("all", "full")` (toàn bộ widget, mode full) với
  `setDirty(widget, "all")` (mode không tồn tại). Log máy chứng minh:
  `qsl-view: lưới sách → vùng phải 874x1872` rồi mới crash → phần reflow đã chạy đúng.

### 7.6 QSL9f (05/12) — hộp bìa TỈ LỆ SÁCH 2:3 + pipeline `install -r` bootstrap lại core

- **Phản hồi sau QSL9e**: "9 ô kích thước bằng nhau nhưng tỉ lệ lại đi theo pdf (chiều dài
  nhiều hơn)… mục tiêu là kích thước theo bìa sách cơ bản, cân đối, không quá dài" →
  QSL9e lấp ô 258×**496** (≈1:1.9) là sai hướng.
- **Code `mosaicmenu.lua`** — hộp tỉ lệ sách canh giữa ô, cả 3 nhánh cùng outer:
  - (A) `box_w = max_img_w; box_h = floor(box_w × 3/2)` → **256×384**;
    `cover_outer_w/h = box + 2×viền` = **258×386**.
  - (B) folder: `dimen_in` theo `cover_outer_*` (không còn theo `dimen`);
    (C) folder bọc **CenterContainer** (canh giữa ô lưới) + FrameContainer outer = cover_outer.
  - (D) bìa thật: `ImageWidget{box_w, box_h, scale_factor=0, crop_to_fit=true}` + **set-after-new**
    (lệnh sau thắng `_render` của `StretchingImageWidget` từ patch `2-rounded-folder-covers`).
  - (E) FakeCover đã biết metadata + (F) placeholder: `width/height = cover_outer_*`
    (bỏ hoàn toàn `dimen.w/h`).
- **Pipeline `make/android.mk`** — fix bẫy QSL9e (`Skip installation for revision` giữ core
  cũ trong `filesDir` khi `install -r` → `mosaicmenu` mới không lên máy):
  - `printf '%s_%s' '$(VERSION)' '$(DIST)' > version.txt` (**không `\n`** — `echo` sẽ tách
    2 dòng → `readLine()` lệch → infinite bootstrap) + `cat deploy-version.txt >>` +
    `cp version.txt → $(INSTALL_DIR)/koreader/git-rev` **trước bước mk7z**.
  - Cả `version.txt` (asset APK) và `git-rev` (trong `koreader.7z`) mang **cùng** hậu tố
    deploy → APK mới (kể cả `adb install -r`) → `Assets.kt isNewBundle` lệch →
    **bootstrap re-extract core → không cần gỡ + cấp lại SAF**; boot sau 2 file khớp →
    `Skip installation` (ổn định, không lặp). Verify trên máy thật (lần đầu):
    boot 1 `Found new package revision …qsl9f` + `Uncompressing module/koreader.7z` 2520ms ·
    boot 2 `Skip installation for revision …qsl9f`.
- **Gate**: QSL **85/0** (+3 case 6.2g: hộp 2:3 · `cover_outer` ≥2 chỗ + hết `width = dimen.w`
  · folder CenterContainer) · `verify --full` exit 0 ×3 nhánh · marker FULL
  `V1.3.103-qsl9f-20261205` · LITE `V2.0.78-lite-qsl9f-20261205` · ELITE
  `V3.0.36-elite-qsl9f-20261205`.
- **Test Tab8C (V3.0.36, `install -r` giữ SAF)**: đo pixel ảnh QSL **9/9 ô = 259×386,
  tỉ lệ 0.671 ≈ 2:3, canh giữa** (bìa thật crop vào hộp · FakeCover trắng "AI study" ·
  FakeCover text · folder) · boot 2 `Skip installation` · `Patching failed`=0.
  Ảnh: `sftp:/home/admin/backup/koreader/giao-dien/qsl9f-20261205/`.

## 8. QSL10 (05/12) — TRANG CHỦ + 3 chế độ dàn trang + Nhà/Menu + phân chấm

**Phạm vi chốt với chủ dự án** (C1=3 chế độ · C2=đổi tên · C3=home về trang chủ ·
tìm kiếm lọc lưới tại chỗ · icon pha sau).

### 8.1 Code (`deploy/patches/2-11-qsl-view.lua`, marker `qsl10d`)
- **Trang chủ khi mở app**: hook `FileManager.showFiles` → `scheduleIn(0.3, QSLView.show)`;
  `start_with=last` (đang đọc) → không mở; fallback an toàn = QSL build pcall + FM dưới stack.
- **Header dải phải** `[Menu][Nhà][Tìm nhanh…][QSL]` (đè TitleBar FM):
  - **Menu** → `fm.menu:onShowMenu()` (lối vào menu KOReader khi title bị che);
  - **Nhà** → `QSLView.go_home()` = `FileChooser:changeToPath(getDefaultDir())` + chế độ qsl
    (+ hook `FileManager.onHome` cho icon home FM ở chế độ Lưới/Lướt);
  - **Chuyển dàn** xoay vòng `VIEW_MODES = {qsl, grid, list}` qua
    `CoverBrowser:setDisplayMode` (`mosaic_image`/`list_image_meta`) +
    `set_book_area`/`restore_book_area`; overlay chỉ vẽ header ở grid/list (lưới full-width).
- **Menu đổi tên** "Quản lý sách" → **"Thư viện"** (`MENU_TEXT`), id `qsl_quanly` giữ nguyên.
- **Phân hàng chấm to-nhỏ** (`paint_row_dots`, theo wireframe `overlay-slot-tab8c-mau1.png`):
  2 dải chấm giữa 3 hàng sách (chấm 7/3 px xen kẽ), vẽ ở khoảng trống giữa hàng.
- **Tìm kiếm (CHƯA BẬT)**: đã có `set_search` (lọc `item_table` qua `switchItemTable`,
  lưu/khôi phục, clear khi đổi thư mục) + `open_search`. **Lý do tắt**: trên Tab8C
  InputDialog (kể cả bản stock, khi overlay đã đóng) **tap trong dialog vẫn rò xuống lưới**
  → mở sách ngoài ý muốn; bàn phím inline trong overlay không vẽ/mismatch hitbox.
  Nút hiện "Tìm kiếm nâng cao — pha sau" (`SEARCH_ENABLED=false` tương đương).

### 8.2 Gate + test máy
- QSL **92/0** (+7 case 6.2h: đổi tên · 3 chế độ · header 4 nút · phân chấm · API · key).
- `verify --full` **exit 0 ×3 nhánh** (FULL/LITE/ELITE) · `CHECK_DOCS_OK`.
- Build ELITE `V3.0.40-elite-qsl10d` PASS, 180.049.355 B, sha `315ba23b3a1f`, 0 `^e: `.
- **Tab8C PASS**: boot→trang chủ · 3 chế độ · Nhà từ `ai-notes`→`ebooks` · "Thư viện"
  hàng đầu Chế độ hiển thị · tap bìa OSHO mở đúng sách · `Patching failed`=0.
- Ảnh: `sftp:/home/admin/backup/koreader/giao-dien/qsl10-20261205/`.

### 8.3 Việc còn lại (pha sau)
1. **Tìm kiếm nhanh**: sửa gốc rò tap/khoá gesture khi dialog mở (có thể do
   `allow_concurrent_taps`/broadcast tap) rồi bật lại nút.
2. **Icon** dòng LỌC + nút header + 🔍/đếm (wireframe).
3. Banner/lịch/"SẮP TỚI" theo wireframe (chưa duyệt).



## 9. QSL11 (05/12) — thiết kế lại header tối giản + sửa danh sách dọc

Phản hồi chủ dự án sau QSL10: header 3 nút chữ **thô, mất chữ trong ô**, cần "minimum tinh tế";
dạng lưới/danh sách dọc **mất chữ, chưa dàn đúng**; nên bỏ chữ "lướt", dùng **icon**;
**cỡ chữ nhỏ lại**; và **các điểm "." phân vùng** phải hợp tổng thể kiến trúc.

### 9.1 Code (marker `qsl11b`)
- **Header icon-only tối giản** (`paint_header` + `IconWidget`): 4 icon nhỏ canh phải
  `[Menu appbar.menu] [Nhà home] [Tìm appbar.search] [kiểu xem appbar.pageview/filebrowser/navigation]`,
  `icon_size = clamp(header_h*0.34, 40..64)`, không khung, không chữ.
- **Ngôn ngữ "." phân vùng**: 3 chấm dọc giữa mỗi cặp icon + **đường chấm ngăn header**
  (4×4 cách 10, màu 0x77) — cùng nhịp với cột trái (lọc/đồng hồ/ô nhỏ).
- **Sửa danh sách dọc**: `apply_view_mode` **restore_book_area + đặt dimen full TRƯỚC**
  `setDisplayMode`, rồi `updateItems(nil,false)` + `set_footer_width` → list tính theo 1404px
  (trước tính theo 874px → mất chữ).
- **Chống double-tap**: `QSLView.tap_guard(key, 350ms)` — Tab8C gửi tap 2 lần/1 chạm làm
  chuyển dàn nhảy 2 bước; guard chặn lần thứ 2.
- Verify +1 case (thứ tự restore < setDisplayMode) → QSL **93/0**.

### 9.2 Test Tab8C (V3.0.42)
- Header: 4 icon nhỏ + chấm phân vùng, gọn/tinh tế; Menu icon mở menu KOReader.
- Chuyển dàn: **1 bước/lần chạm** (qsl → grid → list → qsl).
- Danh sách dọc: full-width, tiêu đề/tác giả/dung lượng dàn đúng, không mất chữ.
- `Patching failed`=0. Ảnh: `sftp:/home/admin/backup/koreader/giao-dien/qsl11-20261205/`.

### 9.3 Còn lại
- Tìm kiếm nhanh (hoãn — rò tap dialog), icon dòng LỌC + 🔍/đếm, banner/lịch "SẮP TỚI".
