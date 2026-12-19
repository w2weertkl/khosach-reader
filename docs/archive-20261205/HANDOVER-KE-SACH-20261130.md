# BÀN GIAO — Kệ sách "Kho Sách" (đợt 30/11/2026)

> Tiếp nối `HANDOVER-KE-SACH-20261129.md` (đợt 29/11: code kệ + gate + test máy lần 1).
> Hồ sơ khảo sát/quyết định: `docs/reference/KHAOSAT-KE-SACH-20261129.md` (**§8 = hồ sơ rút gọn
> đợt này: lỗi máy · số đo B1 · quyết định · lệch mockup · bẫy**).
> Đặc tả asset cho Photoshop: `docs/reference/DACTAC-SPRITE-KE-SACH-20261130.md`.
> Ảnh + asset + script: `docs/reference/preview-ke-sach-20261129/` (đã backup `sftp:backup/koreader/`).

---

## 1. Trạng thái một dòng

**Code Lua đã xong và đã verify trên máy** (kệ gỗ 20dp, bóng 8 dải, ẩn chrome, MyFakeCover, canh đáy bìa;
gate 2 nhánh exit 0; APK `V3.3.73` đang cài Tab8C).
**Phần asset 3D đổi hướng giữa đợt**: chủ dự án tự vẽ trong Photoshop theo đặc tả, opencode lo validator +
tích hợp. Đã có **2 bộ asset B1/B2** nhưng **preview còn 1 lỗi thứ tự blit** (sách trông nằm *sau* kệ) →
**chưa tích hợp vào Lua**.

---

## 2. VIỆC ĐẦU TIÊN CỦA PHIÊN SAU (bắt buộc, đã chẩn đoán xong)

### 2.1 Lỗi: kệ vẽ SAU sách → che 13 px đáy bìa + mất bóng tiếp xúc

Đo trên `preview-3d-04.jpg` (cột giữa ô):

| Vùng | Toạ độ trong ô | Thực tế |
|---|---|---|
| Đáy bìa | `y = 501` | chỉ thấy tới **488** |
| Mặt kệ bắt đầu (line `0xF4`) | `y = 489` | đúng 489 |
| Bóng tiếp xúc `0x33` | `y = 502–505` | **mất hoàn toàn** |
| Lip | `y = 519–536` | `0x88` ✓ |

→ Sách bị cắt đúng ở mép sau mặt kệ ⇒ đọc ra "sách nằm sau giá".

### 2.2 Nguyên nhân
`compose_b.py` (và **cả spec tôi viết**) blit `shelf_row.png` **sau** cùng. Nhưng lip (`519–536`) nằm dưới
đáy sách (`501`) nên không bao giờ giao nhau — chỉ **mặt phẳng** (`489–518`) ngang mức đáy sách.
⇒ Đúng phải là: **kệ TRƯỚC → bìa → overlay SAU**. Toạ độ asset **đúng**, **không cần vẽ lại PNG**.

### 2.3 Việc phải làm
1. `compose_b.py`: blit `shelf_row.png` tại `cell_top+489` **trước**, rồi bìa `(47,12,326,490)` + `book_overlay`.
2. Sửa tài liệu (nguồn gốc lỗi): `DACTAC-SPRITE-KE-SACH-20261130.md` §4.3/§5.3 + `KHAOSAT` §8.2 →
   ghi **"kệ trước – sách sau"** (cả trong Lua khi tích hợp).
3. Sinh lại `preview-3d-04*.jpg` (B1) và `preview-3d-05*.jpg` (B2) + zoom + vs-mockup.
4. **Nghiệm thu bằng số**: bìa thấy tới `501` · bóng tiếp xúc `502–505` hiện · mặt kệ còn thấy `506–518`
   (17 px trước mặt sách) · lip `519–536` nguyên · không còn khe trắng giữa đáy sách và kệ.
5. Chạy lại validator 8 file (asset không đổi → phải vẫn `SPRITE_OK`) + `verify.sh --quick` + `check-docs`.

### 2.4 Câu hỏi chờ chủ dự án (chưa chốt)
- Chọn **B1** (kệ `0xE4`/lip `0x88`, gáy `0x44…`) hay **B2** (kệ `0xC8`/lip `0x77`, gáy `0x33…` đậm hơn)?
- Có giảm **độ sâu mặt kệ** 30 → 24 px cho sách bớt "lún" không? (nếu có: đổi `shelf_row.png` + toạ độ `cell_top+489`)

---

## 3. Đã xong và đã verify (đừng làm lại)

### 3.1 Code Lua (bundle, gate xanh)
- `deploy/patches/2-04-bookshelf.lua`: kệ gỗ **20dp** + bóng **6dp ÷ 8 dải** + margin **20dp** + bevel 3dp;
  theme `["bookshelf_theme"]` (11 key); ẩn title bar/page info mặc định (`bookshelf_show_chrome`);
  `MyFakeCover` thay `FakeCover`; canh đáy bìa; lưới 3 cột (Tab8C 3×3=9 / A54 3×4=12).
- 4 lỗi thật đã sửa (chi tiết §8.1 KHAOSAT):
  1. **Thứ tự patch không phải alphanum** — `userpatch` dùng `natsort_cmp()` (chuỗi trước số) nên
     `2-rounded-folder-covers` chạy TRƯỚC `2-04` và bọc `MosaicMenuItem.update` → mất upvalue `FakeCover`.
     Fix: dò **đệ quy** upvalue (≤3 lớp).
  2. **`chrome_widgets` so `nil == nil`** → lần đầu `return` luôn, title bar/page info không bao giờ ẩn.
     Fix: chuẩn hoá `want = show_chrome and true or false`.
  3. **Bìa lơ lửng**: bìa nằm trong nhiều `CenterContainer` lồng nhau, `dimen` còn `nil` lúc `update()`.
     Fix: dò tới `FrameContainer` (`bordersize ~= nil`) rồi bọc `BottomContainer`.
  4. **Chia dải bóng** `band_h = floor(h/n)` cho 7 dải 1px + 1 dải 8px → đổi `floor(i·h/n)`.
- Marker: **`V1.3.73-bookshelf-20261129`** / **`V2.0.48-lite-bookshelf-20261129`** (khớp `stage-apk.sh`,
  `verify-lite.lua`, `STATE.md`, `docs/apk-registry.md`).

### 3.2 Gate + build + máy
```
stage-apk.sh → verify.sh --full:
  V1_SYNTAX_OK · MY_AI_VERIFY_OK · TTS 311/0 · WRITENOTE 357/0 · PASS FULL: 480 file
  VERIFY_LITE nhánh FULL 46/0 · V-PROTOTYPE 428 PASS 0 FAIL · CHECK_DOCS_OK · exit 0
LITE=1 stage → PASS LITE: 465 file · nhánh LITE 53/0 · exit 0
build-apk.sh full --sign → BUILD_RESULT=PASS (358MB) · Signer DN: CN=Kho Sach · exit 0
```
- APK thử: `deploy/apk/KhoSach-V3.3.73-bookshelf-20261129.apk` (sha `671476563f9e…`, registry §1b, đã SFTP).
- Tab8C (adb `9E0C3DC4`) đang chạy bản này; `/sdcard/ebooks` đã đẩy **31 file** (30 sách mẫu + 1 cũ).
- Test máy đã pass: ẩn chrome ✓ · 3×3=9 ✓ · MyFakeCover ✓ · bìa đứng trên kệ ✓ · tap mở sách ✓ ·
  `Patching failed` = 0 ✓.

### 3.3 Bộ đặc tả + validator (dùng cho Photoshop)
- `docs/reference/DACTAC-SPRITE-KE-SACH-20261130.md`: PNG **Grayscale 8-bit + alpha (color type 4)**,
  alpha **chỉ 0/255**, **12 mức xám** `22 33 44 66 77 88 A0 AA C8 E4 EE F4`, dither Bayer 4×4 **chỉ ở bóng**,
  toạ độ từng lớp, 9-slice cho máy khác, quy trình PS 10 bước.
- `deploy/tools/check_sprite.py` — validator (size/mode/bit depth/alpha/palette/iCCP/interlace/size).
- `docs/reference/preview-ke-sach-20261129/assets-spec/`: `bayer4.png`, `TEMPLATE-405x507.png`,
  `slice-guide.png`, `EXAMPLE-book_overlay-405x507.png` (pass validator).

### 3.4 Asset từ chủ dự án
- `assets-v3-user/` — bản gốc gửi 30/11 (định dạng ĐẠT, 5 lỗi hình học — xem §8.6 KHAOSAT).
- `assets-v3b/` (**B1**) + `assets-v3b-dark/` (**B2**) — đã sửa đủ 5 lỗi, **`SPRITE_OK` cả 8 file**.
  Toạ độ B: gáy `22–46` (25) · **bìa `47–372 × 12–501` = 326×490** · mép giấy `373–382` · mặt trên `6–11` ·
  contact `502–505` · bóng đổ `383–393` · kệ `1404×62` (mặt 30 / lip 18 / bóng 14 hàng đặc).

---

## 4. Quyết định đã chốt (không hỏi lại)

| Nội dung | Chốt |
|---|---|
| Kệ màu gỗ trên Tab8C | **Ra xám** (Boox chỉ đẩy ảnh qua CBB; `paintRect` ghi fb 8bpp). Đã chấp nhận, đi hướng khối 3D xám |
| Gáy / độ dày | **Phương án B**: gáy 25 px (giữ độ dày như mockup) |
| Ribbon trạng thái | **Giữ icon dogear** góc trên phải (không đổi sang bookmark đen) |
| Pill % | **Giữ pill đen** hiện tại (không thêm viền trắng) |
| Số cột | **3 cột** (mockup 4 nhưng spec chốt 3) |
| Nguồn asset | **Chủ dự án vẽ Photoshop**, opencode chỉ đặc tả + validator + tích hợp |
| Gloss / ruy-băng trong asset | **TẮT mặc định** (cờ bật sau) |

---

## 5. Còn tồn (chưa làm)

1. **Tích hợp asset vào Lua** (sau khi chốt B1/B2 + fix §2): thay khung viền bằng chuỗi `blitFrom`
   (kệ trước → bìa → overlay), cache theo `(w,h)`, ô ".." dùng `folder_overlay` (bỏ FrameContainer bọc ngoài),
   bump marker 2 nhánh + gate `--full` + test ghost/tốc độ trên Tab8C (mục tiêu ≤ +15% thời gian dựng kệ).
2. **Audit JSON spec** còn 2 mục: 6 icon dock (`search/history/collections/recent/tools/settings.svg`)
   thiếu trong `deploy/icons/`; asset `percent.badge.svg` hồng lệch mockup (đã chọn pill đen).
3. **Dock 6 icon** chưa vẽ (mới chừa 62dp).
4. **Test A54**: chưa test gì trên A54 cho đợt này (ô 312×510 → cần 9-slice).
5. **Long-press menu 18 nút**: chưa verify trên máy.
6. **Badge % + ribbon** chưa có trong asset (mockup có).
7. **Bìa bị kéo đúng 326×490** → lệch tỉ lệ ±1.5% so với bìa gốc (nếu muốn tuyệt đối phải cho overlay co giãn theo bìa).
8. Dọn dữ liệu test trên máy (`/sdcard/ebooks` 31 file) khi xong.

---

## 6. Bẫy đã vấp (đừng lặp)

- **`userpatch` sort bằng `natsort_cmp`**, không phải alphanum ASCII: `2--…` → `2-new-…` → `2-no-ota` →
  `2-percent-badge` → `2-rounded-folder-covers` → `2-00…` → `2-04-bookshelf` → `20-faded`.
  Hệ quả: cờ "TẮT LEGACY" (`patched_new_progress_bar`, `_new_status_icons`) **đặt sau khi patch đó chạy**
  → chỉ có tác dụng với `20-faded`.
- **CBB**: trên Tab8C `paintRect` ra **xám** (test `#FF0000` → 76), chỉ **ảnh** mới có màu.
- **Marker trùng = bootstrap không copy**: cài lại cùng marker thì `/sdcard/koreader` giữ bản cũ
  (đã vấp: sửa debug log mà máy không nhận). Sửa bundle → **bump marker** hoặc `adb uninstall` trước.
- **Cài mới**: `uninstall` → `install` → `appops set … MANAGE_EXTERNAL_STORAGE allow` →
  `pm enable org.koreader.launcher` (có lúc `enabled=3` = DISABLED_USER, `am start` báo "Activity does not exist").
- **Chụp màn hình**: `adb exec-out screencap -p` ra file hỏng ("capture"), phải
  `adb shell screencap -p /sdcard/x.png` rồi `adb pull`.
- **Crop bìa từ ảnh máy** dính vạch kệ/viền cũ → dùng bìa sạch trích từ epub (`covers/`) khi làm preview.
- **Validator**: vân gỗ `0xD8` ngoài 12 mức → dùng `0xC8`; alpha trung gian bị chặn.
- **Cửa sổ bìa phải đúng 326×490**: bản đầu của chủ dự án là 310 (gáy ăn vào) → blit bìa sẽ đè gáy.
- **Thứ tự blit** (lỗi hiện tại): kệ **trước**, sách **sau**.

---

## 7. Lệnh chuẩn

```bash
cd /data/reader
bash deploy/stage-apk.sh && bash deploy/verify.sh --full && bash deploy/check-docs.sh   # gate FULL
LITE=1 bash deploy/stage-apk.sh && bash deploy/verify.sh --full                          # gate LITE
bash deploy/build-apk.sh full --sign                                                    # build + ký
docker cp deploy/apk/<apk> sftp:/home/admin/backup/koreader/                            # backup BẮT BUỘC
# validator asset (host không có PIL):
docker run --rm -v /duong/dan:/a:ro -v /data/reader/deploy/tools:/t:ro debian:stable-slim \
  bash -c 'apt-get update -qq >/dev/null && apt-get install -y -qq python3-pil >/dev/null && python3 /t/check_sprite.py /a/book_overlay.png --expect 405x507'
```
Kỳ vọng gate: `V1_SYNTAX_OK` · `*_VERIFY_OK` · `V-PROTOTYPE 428 PASS` · `(FULL|LITE)_VERIFY_OK` ·
`CHECK_DOCS_OK` · exit 0.

---

## 8. Bản đồ file của đợt này

| Đường dẫn | Vai trò |
|---|---|
| `deploy/patches/2-04-bookshelf.lua` | patch kệ (đã sửa 4 lỗi + kệ gỗ/20dp/8 dải) |
| `docs/reference/DACTAC-SPRITE-KE-SACH-20261130.md` | **đặc tả asset cho Photoshop** (cần sửa §2.3 mục blit order) |
| `deploy/tools/check_sprite.py` | validator asset |
| `docs/reference/preview-ke-sach-20261129/` | toàn bộ ảnh preview + `assets-spec/`, `assets-v3-user/`, `assets-v3b/`, `assets-v3b-dark/` |
| `docs/reference/KHAOSAT-KE-SACH-20261129.md` | **§8 = hồ sơ rút gọn**: §8.1 lỗi máy + giới hạn CBB · §8.2 số đo sprite B1 hiện hành · §8.3 quyết định · §8.4 lệch mockup · §8.5 bẫy · §8.8 tích hợp Lua 3D |
| `docs/apk-registry.md` | §1b = bản thử `V3.3.73` |
| `HANDOVER-KE-SACH-20261129.md` | bàn giao đợt trước (lịch sử 29/11) |

---

## 9. Rollback

- **Code**: `tar xzf /data/reader-cache/snapshots/reader-kesach-20261129.tar.gz -C /data/reader/` →
  `stage-apk.sh` → `verify.sh --full` (snapshot marker `V1.3.68-fwink-20261127`).
- **Máy**: APK cũ `deploy/apk/KhoSach-V3.3.51-penfast-20261127.apk` (không xoá `/sdcard/koreader`).
- **Assets**: xoá `assets-v3b*` là sạch, không ảnh hưởng bundle (chưa tích hợp).
