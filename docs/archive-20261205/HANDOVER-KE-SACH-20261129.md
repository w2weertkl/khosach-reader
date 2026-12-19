# BÀN GIAO — Kệ sách SVG cho trang chủ thư viện Kho Sách

> Ngày: **2026-11-29** · Phiên: thiết kế + code giao diện kệ sách (đợt sau khome).
> **ĐÃ ĐÓNG ĐỢT** — mọi việc làm tiếp theo ở `HANDOVER-KE-SACH-20261130.md` + `KHAOSAT-KE-SACH-20261129.md` §8.
> Hồ sơ: `docs/reference/KHAOSAT-KE-SACH-20261129.md` (§8 = hồ sơ rút gọn).
> Snapshot rollback: `/data/reader-cache/snapshots/reader-kesach-20261129.tar.gz`.

## 1. ĐÃ XONG (code nằm trong bundle, KHÔNG sửa file core KOReader)

| File | Trạng thái |
|---|---|
| `deploy/patches/2-04-bookshelf.lua` | **MỚI ~560 dòng** — trọng tâm đợt này (xem §2) |
| `deploy/patches/2-percent-badge.lua` | Đã sửa — pill % **góc dưới phải**, nền đen/chữ trắng, complete→"100%", nil→ẩn |
| `deploy/patches/2--rounded-covers.lua` | Đã sửa — neo `target.dimen.x/y` (bottom-align) + fix bug `rh→brh` |
| `deploy/patches/1-00-v1-defaults.lua` | Đã sửa — +`start_with`/`home_dir` chế độ **default_only** (chỉ chèn khi thiếu) |
| `deploy/stage-apk.sh` · `verify/verify-lite.lua` | Marker 2 nhánh: FULL **`V1.3.73-bookshelf-20261129`** · LITE **`V2.0.48-lite-bookshelf-20261129`**; count **480/465** |
| `docs/reference/KHAOSAT-KE-SACH-20261129.md` · `docs/INDEX.md` · `STATE.md` | Đã cập nhật |

**Nội dung 2-04-bookshelf** (đúng 2 lưu ý kỹ thuật của chủ dự án):
- **Bottom-align**: wrap `MosaicMenuItem:update` → `CenterContainer→BottomContainer` (bìa đứng trên giá).
- **`MyFakeCover`** thay `FakeCover` qua `userpatch.replaceUpValue`: cùng khung kệ, tiêu đề
  BeVietnamPro-SemiBold + tác giả Light, **pcall→fallback cfont**; metadata thắng, thiếu → tên file tách `_-`.
- Gáy gradient 4 stop interpolated · **thanh kệ** `paintRect` nối liền cả hàng · **ribbon góc trên phải**
  theo status (thay dogear core — tắt `do_hint_opened`) · **fade** sách complete (thay `20-faded`).
- **Tắt 3 patch legacy qua cờ idempotent của chính chúng** (KHÔNG sửa file chúng):
  `patched_new_progress_bar` / `patched_new_status_icons` / `patched_faded_finished` —
  xoá 3 dòng cờ `-- TẮT LEGACY:` trong 2-04 là bật lại.
- Lưới động: 3 cột portrait, hàng = `round((avail+margin)/(cell_w×1.55+margin))` clamp 2..5
  → **Tab8C 3×3=9 (cell_h=222 log = đúng spec)** · **A54 3×4=12 (cell_h=288 log)**.
- **Ẩn title bar + page info mặc định** — cờ bật lại: thêm `["bookshelf_show_chrome"] = true`
  vào `settings.reader.lua`.
- **Theme**: màu tập trung trong `THEME` đầu file + override qua `settings.reader.lua`:
  `["bookshelf_theme"] = { plank_bevel=…, shadow_near=…, badge_bg=…, spine_stops=… }`
  (đổi theme → mở lại app, **không cần build**).

## 2. ⚠️ GATE — ĐÃ CHẠY LẠI 29/11, **CẢ 2 NHÁNH XANH** (giữ mục để tra lịch sử)

> **CẬP NHẬT 29/11 (phiên sau): ĐÃ XONG.** `stage-apk.sh` → `verify.sh --full` → `check-docs`:
> FULL **480 file**, `VERIFY_LITE nhánh FULL 46/0`, `V-PROTOTYPE 428 PASS/0 FAIL`, `CHECK_DOCS_OK`,
> **exit 0**; LITE (`LITE=1 stage`) **465 file**, `nhánh LITE 53/0`, **exit 0**; stage lại FULL.
> Kèm: bổ sung **§5.2 "Theme"** vào doc KHAOSAT + sửa comment ví dụ `spine_stops` sai trong patch.

Lịch sử trung thực:
1. Gate lần 1 (`stage` + `verify.sh --full` FULL **exit 0** + LITE **exit 0** + `check-docs` OK) —
   chạy **SAU** patch đầu tiên → output thật đã dán ở STATE.md mục 5.
2. **Sau đó code bị sửa thêm** (24h cuối phiên): sửa công thức số hàng `1.25/floor→1.55/round`
   (fix A54 lòi 5 hàng/15 sách), thêm **đổ bóng fade 4 dải + contact shadow** (theo mockup),
   thêm **THEME override**, badge màu theo theme.
   → Chỉ chạy được `luac5.1 -p` (SYNTAX_OK). **Bundle đang stage vẫn là bản CŨ.**

**Việc người kế phải làm đầu tiên:**

```bash
bash deploy/stage-apk.sh          # FULL;  LITE=1 bash deploy/stage-apk.sh cho nhánh LITE
bash deploy/verify.sh --full      # kỳ vọng exit 0 — nếu verify-lite fail count → kiểm lại số file
bash deploy/check-docs.sh
# Nếu verify-lite báo sai count/marker → 2 chỗ: deploy/verify/verify-lite.lua + STATE.md dòng gate
```

Nếu sửa gì thêm trong bundle → **bump marker cả 2 nhánh + verify-lite + STATE** (AGENTS quy tắc 1).

## 3. CHƯA LÀM (chưa bắt đầu)

1. **Preview render cho chủ dự án xem** (câu hỏi "kệ sách mới có đẹp không, có đổ bóng như mockup
   chưa"): ✅ **XONG 29/11** — `docs/reference/preview-ke-sach-20261129/` (`preview-tab8c.jpg` 3×3,
   `preview-a54.jpg` 3×4, `preview-shelf-strip.jpg` zoom dải kệ, `preview-vs-mockup.jpg` so mockup,
   + `mockup.webp` + `render*.py`; thêm `preview-wood-*.jpg` (phương án A) và `preview-wood2-*.jpg`
   (phương án B giả lập)); kết luận + **7 điểm lệch** ở §8 doc KHAOSAT. **Chốt 29/11:** kệ **gỗ nâu
   ĐÃ ÁP DỤNG làm mặc định** (phương án A, gate 2 nhánh exit 0), **giữ icon dogear**, **giữ pill % đen**;
   phương án **B** (kệ 20dp + bóng 8 dải) mới là giả lập — chưa sửa code.
2. **Audit JSON spec còn 1 phần** (câu 3 của chủ dự án — phần 1 "UI/đổ bóng" đã fix vào code):
   - `bottom_dock` trong spec: **6 icon `search/history/collections/recent/tools/settings.svg`
     THIẾU trong `deploy/icons/`** (đã verify) — dock sẽ làm sau (chủ dự án chốt: dock chưa cần
     nghiên cứu, chỉ chừa chỗ — `DOCK_L=54+8` trong code đã chừa).
   - `badges.progress.asset = percent.badge.svg` (SVG hồng `#e9afaf`) **lệch mockup** (pill đen) —
     code chọn mockup, cần ghi chú hồi đáp vào JSON hoặc hỏi chủ dự án.
   - Spec `slot.aspect=0.75` vs ô thực tế 0.81 (Tab8C) / 0.65 (A54) — ô theo cell, bìa letterbox
     trong ô; cần ghi chú trong doc.
   - `spine.crease_line_width=1` → code gộp vào stop cuối `#141312` (chưa có line riêng 1px) — OK nhưng ghi rõ.
3. **Build APK**: ✅ **XONG 29/11** — `build-apk.sh full --sign` **PASS** (358MB, `CN=Kho Sach`);
   bản thử `deploy/apk/KhoSach-V3.3.73-bookshelf-20261129.apk` (sha `671476563f9e`, registry §1b),
   **đã cài Tab8C**.
4. **Test máy thật** (Tab8C + A54) — ✅ **TAB8C MỘT PHẦN 29/11** (xem §8.1–8.2 KHAOSAT + ảnh
   `device-tab8c-shelf-07.jpg`): ẩn chrome ✓ · 3×3=9 ✓ · MyFakeCover ✓ · bìa đứng trên kệ ✓ ·
   tap mở sách ✓ · `Patching failed` 0 ✓; **A54 CHƯA TEST**; long-press menu 18 nút **chưa test**.
   Checklist đầy đủ ở §7 doc KHAOSAT:
   mở app → vào thẳng `/sdcard/ebooks` · kệ + gáy + ribbon + pill % · A54 đúng 12 sách ·
   Tab8C đúng 9 · sách chưa mở không pill · EPUB thiếu bìa → placeholder Be Vietnam Pro ·
   PDF không bìa → render trang 1 · **tap mở sách** · **long-press mở menu 18 nút** ·
   bật lại title bar bằng cờ settings · `logcat | grep -c 'Patching failed'` = 0.
5. **Đẩy ~30 sách mẫu** (đủ thể loại/định dạng — chủ dự án chốt, KHÔNG cần toàn bộ 20.862):
   chọn 30 từ `/data/DavidNguyen/SachTongHop` (10 epub + 10 mobi/azw3 + 10 pdf, trộn truyện/triết/kinh tế…)
   → `adb push` vào `/sdcard/ebooks` → mở 1 lần cho extract bìa nền → đủ test.
6. **Docs bổ sung vào KHAOSAT**: ✅ mục "Theme" **ĐÃ THÊM 29/11** (§5.2 — 11 key + mặc định +
   lưu ý offset `spine_stops` phải là số); còn kết quả audit JSON (§3 trên), kết quả preview.
7. **Backup SFTP**: APK mới + sha256 → `docker cp … sftp:/home/admin/backup/koreader/` (bắt buộc).

## 4. CÂU HỎI CHỦ DỰ ÁN CÒN CHỜ TRẢ LỜI (đợt trước)

1. ~~Đổ bóng như mockup~~ → **đã code** (fade 4 dải + contact shadow) + ✅ **preview 29/11**
   `docs/reference/preview-ke-sach-20261129/` — còn chờ chủ dự án **chốt 3 điểm** (tông gỗ kệ /
   kiểu ribbon / pill % viền trắng) ở §8 doc KHAOSAT.
2. ~30 sách mẫu → đã chốt phương án (§3.5), chờ đẩy khi test.
3. JSON đầy đủ chưa → audit dở (§3.2), còn 2 câu 5–6:
5. **Tap sách có mở không?** → Theo code: `MosaicMenuItem:onTapSelect` (mosaicmenu.lua:767) giữ
   nguyên, **không bị patch đụng tới** → vẫn mở sách. **Chưa verify trên máy.**
6. **Long-press mở gì?** → `onHoldSelect` (mosaicmenu.lua:772) giữ nguyên → vẫn gọi
   `FileManager:onFileHold` → hộp thoại KOReader có sẵn (Đổi tên/Xóa/Bía sách/Thông tin sách/…
   — 18 nút, hồ sơ ở plan khome §3.8). **Chưa verify trên máy.**

## 5. BẢM (đừng lặp)

- KHÔNG sửa file core KOReader (`koreader/frontend`, `mosaicmenu.lua`…) — mọi thay qua userpatch.
- Patch legacy bị tắt bằng **cờ idempotent của chính chúng** — đừng sửa file legacy để tắt.
- Thứ tự patch (alphanum): `2--rounded-covers` → `2-03` → **`2-04`** → `2-new-collections-star`
  → `2-percent-badge` → `20-faded` — đổi tên file sẽ đổi thứ tự wrap, cẩn thận.
- `userpatch.getUpValue`/`replaceUpValue` dựa vào tên local trong file core — KOReader upgrade
  → upvalue name đổi là patch hỏng âm thầm (có `logger.warn` fallback, xem log khi test).
- NanoSVG không vẽ `<text>` → mọi chữ phải bằng widget font KOReader.
- Đổi file bundle → bump marker **cả 2 nhánh** + verify-lite + STATE cùng lúc (bẫy 29/11).

## 6. LỆNH CHUẨN

```bash
cd /data/reader
bash deploy/stage-apk.sh && bash deploy/verify.sh --full && bash deploy/check-docs.sh   # gate
bash deploy/build-apk.sh full --sign        # build (df ≥2GB, GRADLE_USER_HOME có sẵn)
docker cp deploy/apk/<apk> sftp:/home/admin/backup/koreader/                            # backup BẮT BUỘC
```
