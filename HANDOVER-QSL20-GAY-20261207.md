# HANDOVER QSL20 — Gáy sách Newsstand (spike → nghiệm thu 07/12/2026)

> PLAN gốc: `docs/reference/PLAN-QUAN-LY-SACH-20261202.md` §8. User chốt NGHIỆM THU
> 07/12 ("đã đúng hoàn chỉnh"). APK mốc: `KhoSachElite-V3.0.65-elite-qsl20k-debug-20261207.apk`
> (sha `b01a98a663cc` — xem `docs/apk-registry.md` §1d), marker `V3.0.65-elite-qsl20k-20261207`.

## 1. Kết quả chốt (P2 + xỏ kim)

- Mép TRÁI mỗi ô sách: dải xuyên thấu rộng 1/12 khung, FULL chiều cao khung.
- Giữa dải, sát MÉP PHẢI: 1 cột chấm tròn Ø3 đen đậm, cách 6px (như khâu chỉ).
- Góc trái ô sách VUÔNG (giữ bo 2 góc phải) — `2--rounded-covers.lua` chỉ blit TR/BR.
- Áp mọi ô SÁCH, bỏ thư mục (`is_directory`), bỏ phản chiếu ngang (user bỏ).
- Tab8C 8 gáy (`sw=21 h=386`) · Samsung 7 gáy (`sw=20 h=371`) · `Patching failed`=0.

## 2. Đường đi + bẫy thật (đừng lặp)

| Vòng | Sai ở đâu | Bài học |
|---|---|---|
| QSL20a | Sửa nhầm stock `mosaicmenu.lua` (không vào bundle) | Can thiệp stock chỉ qua `deploy/patches/*.lua` runtime |
| QSL20c/d | Bọc `layout[1][1].paintTo` + vẽ ngay bằng dimen | `ch.layout` là **focus-layout**, item 225×153, "ảnh" 72×72 là icon — KHÔNG phải ô bìa. Ô thật = MosaicMenuItem trong `ch.item_group`, dimen live sau paint |
| QSL20e | Neo `item[1][1][1].dimen` (khung stock) + bọc `ch.paintTo` | Đúng hướng |
| QSL20f | `bb.dimRect` — index member không tồn tại trên BlitBufferRGB32 (ffi struct) NÉM LỖI, kể cả trong danh sách đối số pcall | Lấy member trong pcall riêng; dự phòng sọc 1px cách 1px |
| QSL20g | Vẽ chồng 2 lượt (overlay + grid) làm gáy đậm gấp đôi | Móc lượt vẽ của chính item (cùng pass tick % tiến độ) — vẽ đúng 1 lần/pass |
| QSL20h | Dải vuông lấn góc vát | — |
| QSL20i = P2 | Thụt đầu theo radius — user chê "đặt vào, không fit" | Chốt P2: góc trái vuông (bỏ TL/BL), dải full khung, không clip |
| QSL20j/k | Chấm giữa dải, xám | Chốt: chấm MÉP PHẢI + đen đậm |

## 3. File đổi (bundle)

- `deploy/patches/2--rounded-covers.lua`: bỏ khối TL/BL (giữ TR/BR); fix typo `fh - rh` → `fh - brh`.
- `deploy/patches/2-11-qsl-view.lua`: `ns_spike_book_items()` (walk `item_group`, bỏ dir) ·
  `ns_spike_wrap_item/grid` (bọc 1 lần, vẽ bù ô mới) · `ns_spike_extras(bb,item,D)`
  (neo `item[1][1][1]`, strip 1/12 + chấm khâu).
- `deploy/verify/verify-qsl-panels.lua`: case QSL20 (spine/dim/dither/ffi/multi/nil) — QSL **236/0**.
- Marker 3 nhánh qsl20k (`stage-apk.sh` + `verify-lite.lua` + STATE).

## 4. Gate mốc

`verify --full` exit 0 ×3 (ELITE 61 · FULL 54 · LITE 61 · V-PROTOTYPE 370 · CHECK_DOCS_OK).
Build ELITE PASS, 0 `^e: `. Stage cuối = ELITE.

## 5. Còn mở sau mốc

- Gáy xỏ kim: user đang chốt/bỏ dải nền vs chỉ-chấm (hiện giữ cả 2).
- Nền tảng step 2: Bảng giá CK (giả) + Cờ tướng (chờ mạng — user hẹn sau).
- Step 4: `panels/_template/` + checker + tài liệu 30 phút (user cần giải thích thêm — đã giải thích 07/12).
- Ô nhỏ "Sắp tới" full + Lịch cuộn tháng (§7.2).
- QSL20 log DIAG (`NS find/spine/ext`) còn trong patch — dọn khi đóng spike.
