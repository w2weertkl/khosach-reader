# KHẢO SÁT + KẾ HOẠCH — Kệ sách SVG (trang chủ thư viện Kho Sách)

> Ngày: **2026-11-29** · Trạng thái: **CODE XONG — GATE `verify.sh --full` EXIT 0 cả FULL & LITE**
> (output thật trong STATE.md mục 5 · marker FULL `V1.3.73-bookshelf-20261129` / LITE
> `V2.0.48-lite-bookshelf-20261129` · bundle 480/465 file · V-PROTOTYPE 428 PASS) — **còn: build APK + test máy**
> Nguồn dữ liệu đối chiếu: spec `sftp:/home/admin/backup/home/koreader_bookshelf_layout_spec.json` (v1.0.0, 29/11)
> + ảnh mockup `sftp:/home/admin/backup/home/4a7380ee-….webp` (kệ 4 hàng + dock 6 nút).
> Snapshot trước đợt: **`/data/reader-cache/snapshots/reader-kesach-20261129.tar.gz`** (marker `V1.3.68-fwink-20261127`, đã backup SFTP).

## 0. Cảnh báo lịch sử

29/11 chủ dự án **huỷ hướng "Trang chủ" (khome)** — *"giao diện cần quá nhiều config tối ưu"*.
Đợt này là "phương án khác" với triết lý **Zero-config** giống spec:
**không phải trang chủ riêng, mà là làm đẹp ngay File Browser mosaic sẵn có** — chỉ thay lớp vẽ
(kệ + gáy + placeholder + badge), không thêm màn hình, không thêm cấu hình cho người dùng.
KHÔNG viết lại chữ/string nào của ReadQuest/khome; không vendor code lạ.

## 1. Khảo sát tỉ lệ bìa (nền tảng số liệu của spec)

- Nguồn: `/data/DavidNguyen/SachTongHop` — **20.862 sách** (12.524 mobi · 5.466 pdf · 1.519 epub · 1.351 azw3).
- Mẫu ngẫu nhiên **410 sách có bìa** (120 epub + 120 mobi + 60 azw3 + 120 pdf), đọc header ảnh + `pdfinfo`.
  Script `/tmp/opencode/survey_covers.py`, dữ liệu thô `/tmp/opencode/covers.json`.

```
min=0.390 p10=0.647 p25=0.696 median=0.731 p75=0.787 p90=0.787 max=144.0
0.55-0.65: 10.5% · 0.65-0.70: 14.6% · 0.70-0.75: 29.5% · 0.75-0.85: 37.3% · >0.85: ~7% ( outlier ảnh banner )
Median/định dạng: epub 0.727 · mobi 0.787 · azw3 0.671 · pdf 0.711
Pixel bìa: w median=590 p90=826 | h median=750 p90=1170
% vừa khung R=0.75: ≤5% → 65.4% · ≤10% → 81.5%   (R=0.707: ≤10% → 90.0%)
```

→ **Chốt ô R = 0.75**, fit chữ Letterbox (không cắt méo) — đúng cách `BookInfoManager.getCachedCoverSize`
(`bookinfomanager.lua:1000`) đang làm. Thumbnail cần **≥560px chiều cao** (đã đúng chuẩn trích hiện tại).

## 2. Đối chiếu spec ↔ code — 7 điểm, đã xử lý

| # | Spec/mockup | Code thật | Kết luận |
|---|---|---|---|
| 1 | tỉ lệ/màn/scale (Tab8C 2.34 → 600×800; A54 1.8 → 600×1300; ô 180×222/180×274) | `fb:scaleBySize` (`framebuffer.lua:414`) khớp từng số | ✅ đúng |
| 2 | `NanoSVG-safe, không <text>` | `renderimage.lua:349` NanoSVG chỉ vẽ shape | ✅ spine/gáy vẽ bằng BlitBuffer, **không** SVG text |
| 3 | Mockup **4 cột** vs spec **3 cột** | Tab8C 600 logical: 4×4 + dock = ~830 > 800 → **không vừa** | **CHỐT: 3 cột** (9/trang Tab8C, 12/trang A54, hàng động) |
| 4 | Spec ngầm ẩn title bar + page info | mosaic `_recalculateDimen` (`mosaicmenu.lua:798-808`) đang **trừ** 2 thứ này vào chiều cao ô | **CHỐT: ẩn mặc định**, cờ bật lại (`no_title`, setting coverbrowser) |
| 5 | Sách **đứng trên giá** (bottom-align) | code hiện `CenterContainer` căn giữa (`mosaicmenu.lua:518/561/608`) | cần patch `update()` → `BottomContainer` (`container/bottomcontainer.lua`, có sẵn) |
| 6 | % **góc dưới phải**, ribbon **góc trên phải** | `2-percent-badge` đang vẽ % **góc trên**; mosaic vẽ dogear **góc dưới** (`mosaicmenu.lua:673`) | đảo vị trí: % dưới phải (sửa patch cũ), ribbon trên phải (vẽ trong 2-04) |
| 7 | 6 patch cùng đụng `paintTo` | `2--rounded-covers` tính tọa độ **theo căn giữa** | phải sửa math theo bottom-align (xem §5) |

## 3. Sách/PDF **không có ảnh bìa** → hệ thống xử lý (đã khảo sát)

| Tình huống | Cơ chế (code) | Hiện lên lưới |
|---|---|---|
| **PDF** mọi loại kể cả scan | `KoptInterface:getCoverPageImage` (`koptinterface.lua:391`) = **render trang 1** | **gần như luôn có bìa thật** |
| EPUB/MOBI/AZW3 có ảnh nhúng | trích → scale ≤ ô → zstd → sqlite (`bookinfomanager.lua:534-553`) | bìa thật |
| **Không có ảnh nhúng** | `cover_bb=nil` → `has_cover` NULL | **FakeCover** (`mosaicmenu.lua:51-296`): viền + title/tác giả/tên file, **font `cfont` (NotoSans)**, tự giảm cỡ cho vừa ô |
| Chưa trích xong / lỗi engine | hint "…" / `unsupported` | FakeCover (không thử lại) |
| **Bìa tự chọn** (bấm giữ → "Bìa sách") | sidecar `cover.*` cạnh file, ưu tiên cao nhất (`filemanagerbookinfo.lua:480`) | ảnh do user chọn |

**→ Đề xuất (đã chốt): thay FakeCover = `MyFakeCover` cùng khung kệ** (R=0.75 + gáy gradient như bìa thật,
sách chưa có bìa vẫn "đứng trên giá" đồng bộ):

- **Nguồn dữ liệu**: ưu tiên `title + authors` từ metadata (đã qua `prettifyAuthors`, nếu sạch);
  thiếu → **tên file** đã tách `_`/`-` thành dòng, bỏ đuôi mở rộng (mô phỏng logic FakeCover `:124-145`).
- **Font**: `BeVietnamPro-SemiBold.ttf` (tiêu đề, wrap 2–4 dòng cắt "…") + `BeVietnamPro-Light.ttf` (tác giả, xám);
  **bọc `pcall` toàn bộ `Font:getFace` → fallback `cfont`** (đã xác nhận font tự dò `/sdcard/koreader/fonts`,
  `font.lua:305-320`; đúng cảnh báo dự án: *"Font face chỉ lấy từ Font.sizemap"* → luôn pcall).
- Nền panel `l` + viền mảnh bo góc (dùng lại primitive của patch rounded-covers).

## 4. Badge % đọc — ĐƯA VÀO KẾ HOẠCH (đã chốt)

- **Nguồn**: `self.percent_finished` (`mosaicmenu.lua:495` ← `BookList.getBookInfo`, cache DocSettings) — có sẵn, không mở file.
- **Quy tắc**: `nil` (chưa mở) → **KHÔNG hiện pill** · đã mở → `xx%` · `100%` → pill + sách mờ (`20-faded-finished-books`, giữ nguyên).
- **Vẽ**: pill `paintRoundedRect` nền đen + chữ trắng (`blitbuffer.lua:2225` có sẵn), **góc dưới phải**,
  offset (−4,−4) theo spec, neo theo **đáy bìa thật** (bottom-align).
- **Cơ chế**: sửa patch **`2-percent-badge`** (đang góc trên phải) → góc dưới phải, neo `target.dimen`.
- **Tắt thanh progress bar mosaic**: setting `show_progress_in_mosaic` = false mặc định (mockup không có;
  user vẫn bật lại từ menu coverbrowser).
- Bị thay thế: dogear mosaic cũ (`do_hint_opened`, góc dưới) → ribbon vẽ lại **góc trên phải** trong `2-04-bookshelf`.

## 5. Bản đồ file triển khai (ĐÃ DUYỆT)

| File | Việc | Ghi chú |
|---|---|---|
| `deploy/patches/2-04-bookshelf.lua` | **MỚI, trọng tâm** | xem §5.1 |
| `deploy/patches/2--rounded-covers.lua` | sửa math fy theo **bottom-aligned** | chạy TRƯỚC `2-04` (ASCII `2--` < `2-04`) → bo góc/viền phải neo đáy trước, `2-04` mới vẽ spine/badge/giá phía trên — **lưu ý #1 đã chốt** |
| `deploy/patches/2-percent-badge.lua` | %: góc trên → **góc dưới phải** | neo theo bottom-aligned, tôn trọng `nil → không pill` |
| `deploy/patches/1-00-v1-defaults.lua` | + `start_with="filemanager"` + `home_dir` | **lưu ý #2**: đường dẫn chuẩn **1 key**, dễ override, không hardcode path test |
| `deploy/stage-apk.sh` | bump marker **CẢ 2 nhánh** | FULL `V1.3.68-…` → `V1.3.69` → **`V1.3.73-bookshelf-20261129`** · LITE `V2.0.43` → `V2.0.44` → **`V2.0.48-lite-bookshelf-20261129`** |
| `deploy/verify/verify-lite.lua` | 2 marker mới + **479→480 / 464→465** (thêm 1 patch) | AGENTS quy tắc 1 |
| `deploy/verify.sh` | SYNTAX đã gồm `patches/*.lua` → tự bắt lỗi cú pháp | không sửa |
| `STATE.md` + `docs/INDEX.md` | ghi phiên + dòng mục C | cuối đợt |

**Thư mục sách chuẩn (chờ bạn đổi nếu khác)**: `home_dir = "/sdcard/ebooks"`
(đã tồn tại trên máy — 12 file/16M; syncbox cũng coi `ebooks/` là chuẩn: `syncbox/main.lua:1456`).
Khi sync 20.862 đầu sách → copy vào đúng thư mục này là hiện ngay.

### 5.1 Nội dung `2-04-bookshelf.lua` (mọi thứ vẽ bằng BlitBuffer primitives, không SVG text)

Cơ chế hook (đã kiểm chứng có API, `userpatch.lua:145-167`):

```lua
local MosaicMenu = require("mosaicmenu")
local builder = MosaicMenu._simpleui_native_build or MosaicMenu._updateItemsBuildUI
local MosaicMenuItem = userpatch.getUpValue(builder, "MosaicMenuItem")
-- + userpatch.getUpValue(MosaicMenuItem.update, "FakeCover") → replaceUpValue() thay MyFakeCover
```

1. **Bottom-align**: wrap `MosaicMenuItem.update` — sau khi gốc dựng widget, thay `CenterContainer` bọc cover
   bằng `BottomContainer` (cùng dimen) → bìa/rest on shelf. Trường/thư mục giữ nguyên.
   → vì chạy patch `2-04` **sau** `2-04-…` alphabet, còn `2--rounded-covers` **chạy trước** nhưng paintTo
   wrapper của nó execute sau wrapper gốc → thứ tự paint: gốc → rounded → 2-04 → status-icons → percent → faded;
   **mọi patch đều phải tính tọa độ theo bottom-aligned** (sửa `2--rounded-covers`, `2-new-status-icons` giữ nguyên vì
   neo `target.dimen.y`… — kiểm lại khi code, nếu nó tự tính `(self.height-target.dimen.h)/2` thì sửa cùng).
2. **Spine gáy đứng**: dải `width = scaleBySize(7)` tại mép trái bìa **đã scale thật**
   (lấy từ `target.dimen` sau khi fit), gradient 4 stop của spec vẽ bằng **n cột `paintRect`**
   opacity spec pha trên nền trắng → 4 dải xám tĩnh: `0%→#9A9897 · 45%→#E8E6E5 · 85%→#3A3837 · 100%→#141312`).
   Gáy vẽ cho **cả bìa thật lẫn MyFakeCover**.
3. **Thanh kệ (shelf plank)**: mỗi hàng 1 `paintRect` chạy hết bề rộng lưới (vượt `item_margin/2` mỗi bên
   để các ô liền mạch; `getBoundedRect` tự cắt mép an toàn), cao `scaleBySize(10)` + bevel `scaleBySize(2)` + bóng `scaleBySize(5)`
   — bảng màu spec (`#D8CFC4/#C2B5A5→#A89987/#7A6D5E`, bóng 14%) → bUNG_grayscale cho e-ink (giữ nguyên nếu máy Kaleido 3 màu).
4. **Ribbon góc trên phải** (thay dogear cũ): icon `dogear.reading/complete/abandoned` (đã có `deploy/icons/`),
   neo mép trên-trái bìa; tắt vẽ dogear cũ của gốc bằng flag (`do_hint_opened=false` ở item — kiểm ảnh hưởng progress bar khi code).
5. **MyFakeCover** thay `FakeCover` qua `replaceUpValue(MosaicMenuItem.update, idx, MyFakeCover)` — §3.
6. **Lưới 3 cột, hàng động**: wrap `MosaicMenu._recalculateDimen` — `nb_cols=3` (portrait),
   `nb_rows = floor((inner_h − others_h − dock_reserve − margins) / (cell_h + row_gap))`
   với `dock_reserve = scaleBySize(54+8)` (spec) → Tab8C ra 3, A54 ra 4; **ẩn title_bar + page_info**
   mặc định, cờ bật lại (setting coverbrowser `bookshelf_show_chrome`, default false → ẩn;
   true → giữ title/page info như cũ để debug hoặc duyệt thư mục sâu).
7. Không đụng: `2-03-v1-mosaic`, `2-new-collections-star`, `2-new-progress-bar`, `20-faded-finished-books`,
   `1-01-plugin-dedupe` (không thêm plugin → không cần dedupe/menu order).

### 5.2 Theme — `["bookshelf_theme"]` (đổi màu KHÔNG cần build lại)

Nguồn: bảng `THEME`/hằng màu đầu `deploy/patches/2-04-bookshelf.lua`; khối override đọc
`settings.reader.lua` lúc patch nạp (**mở lại app** là thấy, không stage/không build).
`2-percent-badge.lua` đọc **cùng** key này cho pill % (đồng bộ 2 patch — sửa 1 chỗ, cả 2 theo).

Cách đặt (giá trị hex `#RRGGBB`, chỉ cần key muốn đổi; key lạ bị bỏ qua):

```lua
-- mặc định hiện tại = TÔNG GỖ (chốt 29/11); ví dụ dưới là quay về BEIGE gốc của spec:
["bookshelf_theme"] = {
    plank_bevel = "#D8CFC4", plank_fill_a = "#C2B5A5", plank_fill_m = "#B5A99A",
    plank_fill_b = "#A89987", plank_edge = "#7A6D5E",
    shadow_near = "#A6A6A6", shadow_far = "#EFEFEF", contact_shadow = "#9C8F80",
    placeholder_bg = "#F1EFE9",
    badge_bg = "#000000", badge_fg = "#FFFFFF",
    spine_stops = { {0.00, "#9A9897"}, {0.45, "#E8E6E5"}, {0.85, "#3A3837"}, {1.00, "#141312"} },
}
```

| Key | Mặc định | Vẽ ở đâu | Ghi chú |
|---|---|---|---|
| `plank_bevel` | `#B49B7F` (beige cũ `#D8CFC4`) | cạnh trên thanh kệ | bevel `scaleBySize(2)` |
| `plank_fill_a/_m/_b` | `#A0866A` / `#967E63` / `#8A7359` (cũ `#C2B5A5`/`#B5A99A`/`#A89987`) | 3 dải dọc thân kệ | gradient trái→phải |
| `plank_edge` | `#5D5443` (cũ `#7A6D5E`) | mép dưới kệ | |
| `shadow_near` / `shadow_far` | `#6E6E68` / `#F4F3EF` (cũ `#A6A6A6`/`#EFEFEF`) | **fade 4 dải** dưới kệ | near = sát kệ, far = nhạt dần; số dải cố định `SHADOW_BANDS = 4` (không phải key theme) |
| `contact_shadow` | `#6B5B47` (cũ `#9C8F80`) | dải mảnh bìa chạm mặt kệ | |
| `placeholder_bg` | `#F3F1EC` (cũ `#F1EFE9`) | nền MyFakeCover | |
| `badge_bg` / `badge_fg` | `#000000` / `#FFFFFF` | pill % góc dưới phải (2 patch cùng đọc) | mockup = pill đen; asset `percent.badge.svg` hồng của spec bị bỏ (§3 handover) |
| `spine_stops` | 4 stop như trên | gradient gáy, nội suy theo cột | **offset là SỐ 0..1**, không phải chuỗi; cần ≥2 stop; stop cuối đóng vai crease line 1px |

Lưu ý:
- **Offset `spine_stops` phải là number** — viết `{"0", …}` (chuỗi) sẽ lỗi so sánh trong Lua 5.1.
- Badge % đọc theme **một lần lúc nạp patch**, không đọc lại khi mở sách → đổi theme phải mở lại app.
- Màu kệ pha grayscale cho e-ink; máy Kaleido 3 màu vẫn dùng đúng các mã này (không tự chuyển hệ màu).
- Muốn quay về mặc định: xoá cả bảng `bookshelf_theme` khỏi `settings.reader.lua`.

## 6. Thứ tự & rủi ro

- **Thứ tự patch** (alphanum, `userpatch` docs): `2--rounded-covers` → `2-00…2-03` → **`2-04-bookshelf`** →
  `2-new-*` → `2-percent-badge` → `20-faded`.
- Rủi ro đã nhận diện:
  1. patch wrap `paintTo` tầng tầng → nếu 1 patch fail (`MosaicMenuItem` not found) phải `logger.warn` + return (mẫu cũ).
  2. đổi `nb_cols/rows` → `isCachedCoverInvalid` yêu cầu **trích lại thumbnail** 1 lần (chậm vài giây/trang, có hint "…").
  3. ẩn title bar → vẫn mở menu được bằng **tap zone trên cùng** (`DTAP_ZONE_MENU = {y=0, h=1/8}` `defaults.lua:59` + `onTapShowMenu`) — không mất chức năng.
  4. `replaceUpValue` FakeCover → bản dùng `getUpValue` lỗi thì fallback: giữ FakeCover gốc + chỉ đổi face qua wrapper `Font.getFace` (pcall).

## 7. Việc còn lại sau khi code (gate + máy)

1. `bash deploy/stage-apk.sh` → `bash deploy/verify.sh --full` (**exit 0**, dán output) → build APK.
2. Test máy: mở app → vào thẳng `/sdcard/ebooks` mosaic · bìa + gáy + kệ + ribbon + % · sách chưa mở không pill ·
   PDF không bìa → render trang 1 · EPUB thiếu bìa → MyFakeCover font Be Vietnam Pro · bật lại title bar bằng cờ.
3. Push sách mẫu + trích bìa lô → xem lưới 9/12 ô thực tế.

## 8. Kệ sách — hồ sơ rút gọn (đợt 29/11–30/11)

> Toàn bộ lịch sử 29/11–30/11 đã compact vào đây; giữ số đo + bẫy cần tra, bỏ chi tiết đã xử lý.
> File ảnh + script trong `docs/reference/preview-ke-sach-20261129/` · đặc tả `DACTAC-SPRITE-KE-SACH-20261130.md`.
> **Chú giải tham chiếu cũ** (STATE/nhật ký trỏ theo số section trước khi compact): lỗi máy + CBB xám =
> §8.1 · sprite v1/v2/đặc tả/kiểm asset/phương án B = lịch sử đã xử lý, số đo hiện hành ở **§8.2** ·
> quyết định = §8.3 · lệch mockup = §8.4 · bẫy = §8.5.

### 8.1 Các lỗi thật đã bắt trên máy + giới hạn máy (đã fix — đừng lặp)

| # | Vấn đề | Nguyên nhân | Fix |
|---|---|---|---|
| 1 | Patch hỏng âm thầm, placeholder stock | `userpatch` sort bằng `natsort_cmp` (chuỗi TRƯỚC số) → `2-rounded-folder-covers` chạy trước `2-04` và đã bọc `MosaicMenuItem.update` → upvalue `FakeCover` mất | dò đệ quy upvalue ≤3 lớp |
| 2 | Title bar/page info không bao giờ ẩn | `chrome_widgets` so `nil == nil` → return lần đầu | chuẩn hoá `want = show_chrome and true or false` |
| 3 | Bìa lơ lửng 17–30 px | bìa trong nhiều `CenterContainer` lồng nhau, `dimen` nil lúc `update()` | dò tới `FrameContainer` (`bordersize`) rồi bọc `BottomContainer` |
| 4 | Chia dải bóng mép giật | `band_h = floor(h/n)` → 7 dải 1px + 1 dải 8px | `floor(i·h/n)` |
| 5 | Kệ gỗ ra XÁM trên Tab8C | Boox chỉ đẩy **ảnh** qua CBB; `paintRect` ghi fb 8bpp → mọi màu thành xám | chấp nhận; muốn màu phải vẽ kệ bằng `blitFrom` ảnh RGB |
| 6 | Thứ tự blit preview: kệ che 13 px đáy bìa | compose blit `shelf_row` SAU cùng | **kệ TRƯỚC → bìa → overlay SAU** (§8.2) |
| 7 | Contact shadow chỉ 3 hàng | `rect()` inclusive 2 đầu, dùng `fy1+CONTACT_H-1` | `fy1+CONTACT_H` = 4 hàng (502–505) |

**Thứ tự patch thật** (log 29/11): `2--disable-all-CB-widgets` → `2--rounded-covers` →
`2-new-collections-star` → `2-new-progress-bar` → `2-new-status-icons` → `2-no-ota` →
`2-percent-badge` → `2-rounded-folder-covers` → `2-00-brand-splash` → `2-02-about-v1` →
`2-03-v1-mosaic` → **`2-04-bookshelf`** → `20-faded-finished-books`.
Hệ quả: cờ "TẮT LEGACY" (`patched_new_progress_bar` / `_new_status_icons`) đặt sau khi 2 patch đó
đã chạy → chỉ có tác dụng với `20-faded`.

### 8.2 Số đo sprite 3D **B1 — HIỆN HÀNH** (đã chốt + tích hợp, dùng cho sim)

- **Bộ asset**: `deploy/shelf3d/` = `book_overlay.png` + `folder_overlay.png` (405×507),
  `shelf_row.png` (1404×70), `book_ribbon.png` (32×66, chưa dùng).
- **Ô Tab8C**: 405×507 · margin 47 · 3×3 · row pitch 554 · col pitch 452.
- **Toạ độ sách (cell-rel)**: gáy `x 39–63` (25 px) · **cửa sổ bìa `x 64–344`, `y 80–501` = 281×422
  (đúng 2:3)** · mép giấy `x 345–354` (10) · mặt trên `y 74–79` (bình hành +10/−6) ·
  bevel: trên/trái `0xF4` 1 px, dưới `0x22` 1 px, không bevel phải ·
  contact `y 502–505` 4 hàng `0x33` · bóng đổ `x 355–365` (`0x77`/`0xA0`).
- **Kệ `shelf_row` tại `cell_top+501` (= đúng đáy bìa — điểm reddot)**: mặt `0xE4` 0–35 (36 px,
  vân `0xD8` tại 7/18/29) · lip `0xF4` 36 + `0x88` 37–54 + `0x44` 55 · bóng 56–69 (`0x77`→`0xC8`).
  Tràn xuống 501+70=571, lấn 17 px vào khe 47 px — toàn vùng nền trống, mặt trên sách hàng dưới
  bắt đầu 618 → không chạm.
- **Nghiệm thu pixel (đã PASS 18/18 cả B1/B2)**: tường 0–73 · mặt trên 74–79 `0xEE` ·
  bevel đỉnh 80 · bìa tới 500 · đáy 501 · contact 502–505 · kệ 506–536 · lip 537 `0xF4` + 538–543
  `0x88` · LO 544 · bóng 545–558 · nền 559–570+ · hàng dưới từ 618.
- **B2** (`assets-v3b-dark/`): y hệt, khác bảng xám (kệ `0xC8`/lip `0x77`, gáy `0x33…`).
- **Bản B1/B2 khác nhau**: B1 gáy `0x44/0x66/0xAA/0x33/0xEE`, kệ `0xE4`, lip `0x88`.
- **Validator**: `deploy/tools/check_sprite.py` → `SPRITE_OK` 8/8 file.

### 8.3 Quyết định đã chốt (không hỏi lại)

| Nội dung | Chốt |
|---|---|
| Kệ gỗ trên Tab8C | Ra xám (CBB 8bpp) — chấp nhận |
| Gáy / độ dày | **B — gáy 25 px**; sau đó **hạ đỉnh sách 10px** (432→422) theo chốt |
| Ribbon | **Giữ icon dogear** góc trên phải |
| Pill % | **Giữ pill đen**, không viền |
| Số cột | **3 cột** (Tab8C 9 / A54 12) |
| Nguồn asset | Chủ dự án vẽ Photoshop; opencode special + validator + tích hợp |
| Bộ chọn | **B1** (chủ dự án duyệt 30/11) |
| Gloss/ruy-băng trong asset | TẮT mặc định |

### 8.4 Còn lệch mockup (chưa xử lý — sweep Bước 2 sẽ đo)

1. Kệ sáng hơn gỗ mockup (B1 `0xE4` vs gỗ nâu) — B2 đỡ hơn nhưng chưa "nặng".
2. Mockup có badge % + ribbon, asset chưa vẽ (ribbon chưa dùng).
3. Bìa kéo đúng 281×422 → lệch tỉ lệ ±1.5% so với bìa gốc (overlay co giãn theo bìa = phức tạp).
4. Dock 6 icon đã vẽ (`deploy/icons/`) nhưng chưa tích hợp vào Lua.

### 8.5 10 bẫy đã vấp (đừng lặp)

- `natsort_cmp` thứ tự patch · CBB ra xám · marker trùng không copy · appops/pm enable ·
  screencap hỏng (phải `shell screencap` rồi `pull`) · crop bìa dính vạch kệ ·
  grain `0xD8` ngoài palette · cửa sổ bìa 310 vs 326 · thứ tự blit kệ trước/sách sau ·
  `rect()` inclusive 2 đầu.

### 8.8 Tích hợp Lua 3D B1 (30/11 — đã gate 2 nhánh, chờ build/cài máy)

- `deploy/patches/2-04-bookshelf.lua`: ô đúng **405×507** (= Tab8C, đo thật) → thu khung bìa về
  cửa sổ overlay (64,80,281,422): bìa thật `ImageWidget` render lại đúng cỡ, `MyFakeCover`
  dựng lại 281×422, ghim bằng VerticalSpan(80)+HorizontalSpan(64); ô thư mục ẩn widget
  (folder_overlay vẽ thay). Ô khác cỡ (A54 312×510) → giữ nguyên đường paintRect cũ.
- `paintTo`: `orig_paint` (bìa + fade + pill) → kệ PNG full 1404 tại x=0,y+501 → overlay PNG
  (book/folder) tại (x,y) bằng `pmulalphablitFrom` → ribbon neo cửa sổ (thay target.dimen).
  Bỏ spine gradient + contact + kệ paintRect ở đường 3D (overlay đã có). Asset nạp 1 lần/session,
  thiếu file → tự rơi về legacy (không crash).
- Asset runtime: `deploy/shelf3d/` (4 PNG B1) → stage vào `$STAGE/shelf3d/`; patch tự tìm qua
  `debug.getinfo` (không hardcode đường dẫn). Marker `V1.3.75-shelf3d-20261130` /
  `V2.0.50-lite-shelf3d-20261130` (490/475 file).
- Verify host: harness stub `verify_3d_harness.lua` **17/17 PASS** (surgery, thứ tự blit,
  rescale, fallback legacy) + gate `--full` 2 nhánh exit 0. Chưa kiểm trên máy (ghost/tốc độ,
  host không có adb).

**Audit JSON spec (tối 30/11 — xong):** ① 6 dock icon đã đủ trong `deploy/icons/`
(`search/history/collections/recent/tools/settings.svg`; search/tools/settings copy nguyên từ stock
`mdlight` OFL, history/collections/recent vẽ mới cùng ngôn ngữ 48×48/stroke 1.8 đen) → bundle +6 file
(486/471), marker bump `V1.3.74-dockicons-20261130` / `V2.0.49-lite-dockicons-20261130`, gate 2 nhánh exit 0.
② `percent.badge.svg` hồng: **giữ pill đen** theo chốt (không dùng asset). ③ `slot.aspect` 0.75 vs ô
thực tế: bìa letterbox trong ô 326×490, lệch tỉ lệ ±1.5% — **khuyến nghị giữ nguyên** (overlay co giãn
theo bìa thì phức tạp hơn nhiều, lợi ít); muốn tuyệt đối mới làm.

### 8.9 Mô phỏng Pillow (30/11) — pipeline blit thật, trước khi cài máy

Chủ dự án chốt chuyển hướng: **render Pillow host-side** để xem trước kệ 3D (thay build/cài APK
liên tục). Script trong `docs/reference/preview-ke-sach-20261129/`:

| File | Vai trò |
|---|---|
| `sim_shelf.py` | Pipeline blit **đúng thứ tự Lua** (kệ TRƯỚC x=0,y+501 → bìa (64,80,281,422) → overlay → fade → ribbon dogear → pill % → dock). Tham số tách dict `P`. Asset B1 thật (`deploy/shelf3d/`), 9 bìa epub, placeholder MyFakeCover. |
| `sim_verify.py` | Đo pixel tự động theo bảng nghiệm thu §8.2 + ghép `sim-vs-mockup.jpg` (mockup ↔ sim). |
| `sim_variants.py` | Sweep biến thể → `sim-variants.jpg` (depth 30/36/42, ribbon dogear/bookmark) — shelf_row sinh động theo depth, crop zoom toàn ô. |
| `sim-base.jpg` · `sim-vs-mockup.jpg` · `sim-variants.jpg` | Ảnh output. |

**Kết quả nghiệm thu `sim-base.jpg`: 10/10 PASS** (tường 73 · mặt trên 79 `0xEE` · bevel 80 ·
bìa 500 · đáy 501 · contact 502–505 · kệ 506–536 · lip 537/543 · hàng dưới 618 clear) — khớp
preview `preview-3d-04/05.jpg` và xác nhận pipeline blit Lua đúng.

**Sweep (`sim-variants.jpg`):** depth 30/36/42 thấy rõ độ sâu mặt kệ; ribbon dogear (chốt) vs
bookmark (mockup) — giữ dogear theo §8.3.

**Giới hạn sim:** không bắt lỗi CBB/ghost e-ink thật (chỉ mô phỏng blit PIL) — lỗi đó vẫn phải
test máy. Dock icons vẽ mô phỏng hình khối (chưa rasterize SVG thật).

**Chạy lại (host không có PIL):**
```bash
docker run --rm -v /data/reader:/r -v /tmp/opencode/kesach-preview:/covers:ro debian:stable-slim \
  bash -c 'apt-get update -qq && apt-get install -y -qq python3-pil fonts-dejavu-core && \
  python3 /r/docs/reference/preview-ke-sach-20261129/sim_shelf.py && \
  python3 /r/docs/reference/preview-ke-sach-20261129/sim_verify.py && \
  python3 /r/docs/reference/preview-ke-sach-20261129/sim_variants.py'
```
