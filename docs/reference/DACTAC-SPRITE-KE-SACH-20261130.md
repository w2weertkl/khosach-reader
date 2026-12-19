# ĐẶC TẢ KỸ THUẬT — Bộ asset 3D kệ sách (Photoshop → KOReader Tab8C)

> Ngày 30/11/2026 · Áp cho patch `2-04-bookshelf` (Kho Sách) · Trạng thái: **bản để chủ dự án vẽ
> asset, chưa tích hợp**.
> Mục tiêu: bạn vẽ bằng Photoshop, tôi blit nguyên pixel vào KOReader — **không scale, không blend
> động**, nên kết quả trên máy đúng bằng file bạn xuất.

---

## 0. Tóm tắt một dòng

Bạn giao **4 file PNG xám 8-bit có alpha**, đúng kích thước px ghi ở §4, alpha chỉ 0/255, mọi pixel
đặc nằm trong bảng 12 mức xám ở §2.3. Tôi dùng `alphablitFrom` blit 1 lần/ô (cache theo `(w,h)`).

---

## 1. Ràng buộc từ máy — vì sao các con số dưới đây là bắt buộc

| Sự thật kỹ thuật (đã kiểm trong code) | Hệ quả cho file bạn vẽ |
|---|---|
| Tab8C 1404×1872, DPI 300. KOReader ghi framebuffer **8bpp xám** cho mọi nét vẽ (`paintRect`); **chỉ ảnh** mới đẩy qua CBB và hiện màu | Asset phải là **ảnh xám**; asset màu sẽ ra xám. Đừng thiết kế dựa vào màu |
| `lodepng` decode: chỉ nhận **8-bit/component**; hỗ trợ system color type **0 (Grayscale)** và **4 (Grayscale+Alpha)**; palette ≤16 màu được coi là palette e-ink | Xuất **Grayscale 8-bit + alpha** (Photoshop: Mode → Grayscale, 8 Bits/Channel) |
| `bb:blitFrom()` **không scale**; `bb:scale()` chỉ nearest-neighbour | File phải đúng **kích thước pixel**; máy khác kích thước ô thì dùng 9-slice (§4.4) |
| `bb:alphablitFrom()` blend alpha 8-bit từng pixel; `ditheralphablitFrom()` rẻ hơn nhưng thô | Alpha thật chạy được, **nhưng** blend sinh mức xám ngoài palette + ghost khi refresh e-ink → ta **nướng** (bake) mọi nửa trong suốt |
| Ô kệ Tab8C hiện tại: **405×507 px**, margin 47, 3 cột × 3 hàng (đo trên máy) | Canvas chuẩn = 405×507; toạ độ tính từ góc trên-trái ô |

**Kết luận thiết kế:** không gradient mượt, không soft brush, không layer opacity, không FX. Mọi
"sáng/tối/mờ" phải là **mức xám cứng** hoặc **dither Bayer 4×4 1px**.

---

## 2. Định dạng file (bắt buộc — validator sẽ chặn nếu sai)

### 2.1 Thông số file
| Thuộc tính | Giá trị | Ghi chú |
|---|---|---|
| Định dạng | **PNG** | không JPG/WebP/PSD |
| Color mode | **Grayscale** | không RGB, không CMYK, không Indexed |
| Bit depth | **8 bit/channel** | không 16/32 |
| Alpha | **có** (Grayscale+Alpha, color type 4) | RGBA (type 6) vẫn chạy nhưng file to gấp đôi |
| Giá trị alpha | **chỉ 0 hoặc 255** | không 64/128/192 |
| ICC profile | **không nhúng** | Photoshop: bỏ tick "Embed Color Profile" |
| Interlace | **None** | |
| Metadata | tối thiểu | < 60 KB/file |
| Resolution | 300 ppi (chỉ để hiển thị) | không ảnh hưởng pixel |

### 2.2 Vì sao alpha phải 0/255
Blend alpha trên framebuffer 8bpp sinh giá trị lẻ (ví dụ 0xC8 × 0.28 → 0x8C), lệch palette và gây
ghost khi e-ink refresh từng phần. Bóng đổ/bóng tiếp xúc **đã nằm trên nền biết trước** (nền 0xF4,
mặt kệ 0xE4) nên cứ **bake** ra mức xám cứng + dither → alpha 255.

### 2.3 Bảng xám được phép (mọi pixel đặc)
`0x22 0x33 0x44 0x66 0x77 0x88 0xA0 0xAA 0xC8 0xE4 0xEE 0xF4` (+ `0x00`, `0xFF` nếu cần tuyệt đối).
RGB = (m, m, m). **Không** dùng mức khác (0x55, 0x99, 0xCC… đều bị validator báo lỗi).

### 2.4 Dither
- Chỉ **Bayer 4×4, ô 1×1 px**, chỉ ở **bóng** và **mép bóng**.
- Pattern kèm theo: `bayer4.png` (4×4 px). Photoshop: Edit → Define Pattern → chọn pattern → tô
  vùng cần dither bằng Paint Bucket (Pattern, opacity 100%, no anti-alias).
- Mặt phẳng (bìa, mặt trên, gáy, mép giấy, mặt kệ, lip): **tô đặc, không dither**.

---

## 3. Hướng sáng & phép chiếu (dùng chung cho mọi ô)

- **Sáng cố định từ trên-trái.** Mặt sáng nhất: mặt trên. Mặt tối nhất: mặt phải.
- **Góc nhìn xiên (oblique), cố định:** chiều sâu lùi vào trong = **+10 px sang phải, −6 px lên trên**
  (gọi là DX=10, DY=6). Mọi vật (sách, kệ, bìa hồ sơ, tab) dùng đúng một phép chiếu này.
- Quy ước mặt: **TRƯỚC** (bìa thật, do app vẽ, bạn để trống) · **TRÊN** (hình bình hành cao DY=6) ·
  **PHẢI** (hình bình hành rộng DX=10).
- Bóng đổ: lệch **+10 px phải, +6 px xuống**.

---

## 4. Kích thước & bố cục pixel (Tab8C, ô 405×507)

### 4.1 Canvas
| Asset | Kích thước | Ghi chú |
|---|---|---|
| `book_overlay.png` | **405 × 507** | overlay 1 ô sách; cửa sổ bìa trong suốt |
| `folder_overlay.png` | **405 × 507** | overlay ô thư mục (bìa hồ sơ) |
| `shelf_row.png` | **1404 × 70** | 1 hàng kệ chạy hết bề rộng màn; blit 3 lần/dựng |
| `shelf_bg.png` (tuỳ chọn) | **1404 × 1872** | nền + vignette; nếu không có, app dùng 0xF4 |

### 4.2 `book_overlay.png` — toạ độ từng lớp (gốc = góc trên-trái ô)

```
x0 = 39                     → mép trái khối sách (mặt trước 39 … 354 = 316)
spine   : x  39 …  63  (25 px)  y 80 … 501   ← gáy, 5 dải cứng
cover   : x  64 … 344 (281 px)  y 80 … 501   ← CỬA SỔ TRONG SUỐT (app vẽ bìa thật vào đây)
pages   : x 345 … 354  (10 px)  y 80 … 501   ← mép giấy, hình bình hành
top     : x  39 … 355 (324 px)  y 74 …  79   ← mặt trên, hình bình hành (lệch +10/−6)
bevel   : 1 px quanh khối sách (trên+trái sáng, phải+dưới tối)
```
- Đáy bìa **y = 501** (= mép trên kệ — sách đứng ở mép sau mặt kệ, điểm đỏ reddot 30/11).
  Đỉnh bìa **y = 80**, mặt trên **y = 74 … 79**, headroom 0 … 73 (tường trống 70 px tới bóng kệ
  trên — sách đặt TRÊN kệ, không bị kẹp).
- Khối rộng **316 px** (39 … 354, chưa kể bóng đổ tới 365), lề trái 39, lề phải 39.
- **Cửa sổ bìa phải là alpha 0 tuyệt đối** (không vẽ gì, không viền, không bóng lên trên).

### 4.3 `shelf_row.png` — 1404 × 70, từ trên xuống
| Dải | y | Màu | Ghi chú |
|---|---|---|---|
| Mặt trên kệ (nhìn từ trên) | 0 … 35 (36 px) | `0xE4` | 2–3 vân ngang **1 px** màu `0xD8`, thưa (cách ~9 px); vát 45° 8 px ở hai đầu, cap `0x88` |
| Line bắt sáng mép sau | 0 … 0 | `0xF4` | 1 px |
| Lip trước | 36 … 55 (20 px) | `0x88` | line `0xF4` 1 px ở y=36; line `0x44` 1 px ở y=55 |
| Bóng dưới kệ | 56 … 69 (14 px) | `0x77`→nền | dither Bayer 4×4 giảm dần; đổ lên hàng dưới |

- Sách **không** nằm trong asset; thứ tự đúng (HANDOVER-KE-SACH-20261130 §2 + điểm đỏ reddot
  30/11): app blit **kệ TRƯỚC** tại `cell_top + 501` (= đúng hàng đáy bìa), rồi blit
  **sách (bìa + overlay) SAU** đứng ở mép sau mặt kệ. Toàn bộ 36 px mặt kệ lộ phía trước sách;
  bóng tiếp xúc 502–505 nằm trên mặt kệ (hàng 1–4) nên vẫn hiện.
- Vị trí đặt: mép trên `shelf_row.png` = `cell_top + 501` (trùng đáy bìa — sách không bị chôn chân).
- Tràn xuống: 501+70 = 571 → lấn 64 px vào khe 47 px giữa 2 hàng, tức **lấn 17 px sang đầu hàng dưới** —
  vùng này là nền trống phía trên sách (mặt trên sách bắt đầu ở hàng 64 — đã đo trên preview:
  bóng kệ kết thúc 570, nền 571+, mặt trên sách hàng dưới từ 618 → **không chạm nội dung**).

### 4.4 (Dự phòng) bộ 9-slice cho ô khác kích thước
Máy khác có ô khác (A54: 312×510). Vì runtime chỉ scale nearest, ta cắt asset thành 9 mảnh và tile:
| Mảnh | Kích thước | Ghi chú |
|---|---|---|
| 4 góc | 24×24 | cố định |
| cạnh trên/dưới | 1×24 | lặp theo x (mặt trên, lip, bevel đều phẳng theo x) |
| cạnh trái/phải | 24×1 | lặp theo y (gáy, mép giấy phẳng theo y) |
| tâm | 1×1 | chỉ dùng cho nền |
Gửi kèm `slice-guide.png` (xem §7) đánh dấu vùng lặp được — tôi dựa vào đó để tile đúng.

---

## 5. Bảng màu & kích thước từng chi tiết

| Chi tiết | Kích thước | Màu / cấu trúc |
|---|---|---|
| Gáy (spine) | 10 px ngang, cao 490 | **5 dải cứng**: 3 px `0x44` · 3 px `0x77` · 2 px `0xAA` · 1 px `0x33` (rãnh) · 1 px `0xEE` (bắt sáng). Không gradient |
| Mặt trên sách | cao 6 px, bình hành +10/−6 | `0xEE`, line `0xF4` 1 px ở mép trước |
| Mép giấy | 10 px ngang, bình hành | nền `0xC8`, sọc ngang **2 px `0xA0` cách 2 px**, mép ngoài 1 px `0x66` |
| Bevel | 1 px, bo góc 2 px | trên+trái `0xF4` (alpha 255, không mờ); phải+dưới `0x22` |
| Bóng tiếp xúc | cao 4 px, rộng = bề rộng khối × 0.96 | `0x33` đặc; 2 hàng cuối dither |
| Bóng đổ | lệch +10/+6, dày 6–10 px | lõi `0x66`, mép ngoài dither 2 px sang nền `0xF4` |
| Bìa hồ sơ (thư mục) | 316×442 + tab | tab cao 14 px, vát 45° bên phải; thân `0xE4`, tab `0xEE`, bevel như sách, bóng như sách |
| Ruy-băng (tuỳ chọn, mặc định TẮT) | 12×28 | `0x33`, góc trên phải, chỉ khi ô đang đọc dở |
| Gloss (tuỳ chọn, mặc định TẮT) | — | không cần vẽ |

---

## 6. Quy trình làm trong Photoshop (từng bước)

1. **Tạo file**: 405×507 px, Resolution 300, **Color Mode: Grayscale**, **8 Bits/Channel**,
   **Background: Transparent**. (Menu Image → Mode → Grayscale trước khi New.)
2. **Guides** theo §4.2: 29, 39, 365, 375 (dọc) · 6, 12, 501 (ngang).
3. **Grid**: View → Show → Grid, Grid size 1 px, 1 subdivision.
4. **Công cụ duy nhất**: **Pencil** (B), size 1 px, hardness 100%, **không** anti-alias.
   Không dùng Brush mềm, Blur, Feather, Drop Shadow, Bevel&Emboss, Gradient.
5. **Chọn màu**: chỉ 12 mức ở §2.3. Đặt Swatches cho nhanh (mỗi mức 1 swatch, đặt tên = hex).
6. **Layer** (dưới → trên), mỗi layer đặt tên đúng số thứ tự:
   `01 cast shadow` → `02 top face` → `03 page edge` → `04 spine` → `05 bevel` → `06 contact shadow`.
   Không flatten cho tới bước xuất; giữ PSD để sau này sửa.
7. **Cửa sổ bìa**: Rectangular Marquee 326×490 tại (39,12) → **Delete** (layer nào đè vào thì xoá
   vùng đó). Kiểm bằng cách ẩn layer nền: ô vuông phải trong suốt hoàn toàn.
8. **Bóng**: tô khối bằng màu palette, sau đó chọn pattern `bayer4` và Paint Bucket (Pattern) cho
   phần mép cần dither. Không dùng Opacity < 100% cho layer.
9. **Xuất**: File → Export → **Export As…** → PNG, **Transparency ✓**, Interlaced ✗,
   **Embed Color Profile ✗**. (Hoặc Save a Copy → PNG.)
10. **Tự kiểm** bằng validator §7 — phải `SPRITE_OK`.

---

## 7. Validator + file mẫu kèm theo

Kèm trong `docs/reference/preview-ke-sach-20261129/assets-spec/`:

| File | Dùng để |
|---|---|
| `bayer4.png` | 4×4 px — Edit → Define Pattern để tô dither đúng chuẩn |
| `TEMPLATE-405x507.png` | khung ô + guide + nhãn toạ độ (mở làm Reference layer, **không xuất**) |
| `slice-guide.png` | vùng nào lặp được khi làm 9-slice cho máy khác |
| `check_sprite.py` | validator (chạy trong container, host không cần cài gì) |
| `EXAMPLE-book_overlay-405x507.png` | **asset mẫu đúng chuẩn** — mở lên xem cấu trúc; chạy validator phải ra `SPRITE_OK` |

Chạy validator:
```bash
docker run --rm -v /duong/dan/asset:/a:ro -v /data/reader/deploy/tools:/t:ro debian:stable-slim \
  bash -c 'apt-get update -qq >/dev/null && apt-get install -y -qq python3-pil >/dev/null && python3 /t/check_sprite.py /a/book_overlay.png --expect 405x507'
# kỳ vọng: SPRITE_OK exit=0

# đã chạy thử trên asset mẫu (30/11):
#   png       : 405x507, 8-bit, color type 4 (Grayscale+Alpha), interlace=0, iCCP=False
#   levels    : #22:836 #33:1841 #44:978 #77:1477 #88:11 #A0:6816 #AA:978 #C8:3798 #EE:3156 #F4:863
#   SPRITE_OK exit=0
```
Validator kiểm: kích thước, mode (L/LA), bit depth, tập alpha, mọi pixel đặc ∈ palette, kích thước
file, và in histogram để bạn đối chiếu.

---

## 8. Cách tôi tích hợp (giới hạn bạn cần biết trước khi vẽ)

1. Nạp PNG → `BlitBuffer` 8A (nếu alpha) → **cache theo (w,h)**; chỉ build lại khi ô đổi kích thước.
2. Mỗi hàng: blit `shelf_row.png` tại `y = cell_top + 501` **TRƯỚC** (1 lần/hàng).
3. Mỗi ô: blit ảnh bìa thật vào cửa sổ (64,80,281,422) **trước**, rồi `alphablitFrom(overlay,
   cell_x, cell_y)` **sau** (1 lần/ô) → bevel 1 px đè lên mép bìa, bóng tiếp xúc 502–505 nằm
   trên mặt kệ. Không cắt/không sửa ảnh bìa. Thứ tự chung: **kệ → bìa → overlay**.
4. Ô thư mục: blit `folder_overlay.png`, **không** vẽ FrameContainer bọc ngoài (đây là chỗ sửa lỗi
   viền đôi/lệch lên hiện tại).
5. Toàn bộ nằm trong `2-04-bookshelf.lua` (userpatch), không sửa file core KOReader.
6. Chi phí: 9 blit/ô (3 ô) + 1 blit/hàng → ~10 blit/khung hình; cache nên không phát sinh cấp phát.

---

## 9. Những điều KHÔNG được làm

- Không dùng RGB/màu (ra xám trên máy, mất công chỉnh).
- Không anti-alias, không blur, không opacity, không layer style, không gradient.
- Không dùng mức xám ngoài bảng 12.
- Không để alpha trung gian (1–254) ở bất kỳ pixel nào.
- Không vẽ gì trong cửa sổ bìa 326×490.
- Không đổi kích thước canvas; không để file có nhiều artboard/khung hình.
- Không nén JPEG, không xuất WebP, không xuất 16-bit.
- Không thiết kế theo màu gỗ — asset là xám; muốn kệ nâu sau này ta đổi cách vẽ kệ (RGB blit), không
  phải đổi asset sách.

---

## 10. Gửi lại cho tôi

1. 4 file PNG (+ PSD nguồn nếu tiện) đặt tên đúng như §4.1.
2. `sha256sum` từng file.
3. Ghi rõ: vẽ cho ô 405×507 (Tab8C) hay có kèm bộ 9-slice.
4. Tôi sẽ: chạy validator → ghép preview trên 9 bìa thật → gate `verify.sh --quick` → mới sửa Lua.
