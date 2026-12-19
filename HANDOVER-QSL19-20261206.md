# HANDOVER QSL18 + QSL19 (06/12/2026) — nút xoay 4 chiều + ghi chú nhiều dòng + Samsung A54

## 1. QSL18 — nút xoay 4 chiều trang chủ (marker `*-qsl18-*`)
- Nút nổi 46px góc đáy-phải (né bìa/`>`: sát mép 8px + nhấc 60px; icon vẽ đứng).
- Bấm → cycle Dọc→Ngang→Ngược dọc→Ngang ngược, đúng đường stock
  `UIManager:broadcastEvent(SetRotationMode)` + lưu `fm_rotation_mode` (nhớ chiều).
- Thoát sách khôi phục chiều trước khi mở (`_rot_before_read`); sách chưa lưu
  chiều riêng thì theo trang chủ (`_rot_at_open` chụp lúc chạm bìa + hẹn 0.3s),
  sách đã lưu chiều thì tôn trọng (user chốt).
- `reflow` bọc pcall + log (chống crash đường xoay).
- QSL18b: chụp chiều lúc chạm bìa (onShowingReader đã muộn vì doc rotation áp
  lúc init) · QSL18c: nút né bìa/`>` · QSL18d: Lịch nhiều dòng + bút chì + chữ 26
  Bold · QSL18e: font ghi chú 24→26.

## 2. QSL19 — Samsung A54 1080x2340 (marker `*-qsl19*`, auto-layout, không tên máy)
- Lưới: `narrow_grid` — portrait + `right_w<700` → ép `nb_cols/rows=2×4`
  (8 bìa), trả stock khi đóng; Tab8C giữ 3×3.
- Header: `HEADER_DROP` (19b chốt 30) hạ icon + nới dải (idempotent) + icon 72px.
- **Bug icon bấm trượt (bằng chứng log `qsl19diag` trên Samsung)**: icon vẽ tới
  `iy+sz=234` nhưng hit-zone chỉ tới `header_h=190` → nửa dưới icon rò xuống mở
  sách, user phải bấm chếch lên. Fix: hit theo đáy icon (`icon_y+size+pad`);
  test host tái hiện (tap thân icon mở menu, tap dưới đáy không oan).
- Offset mất mà overlay còn sống → tự dựng lại vùng sách thay vì forward mù.
- Hộp ghi chú: `tap_guard("snote", 1.5s)` chống double-choice (giả thuyết hộp
  treo: 2 dialog chồng, log sạch) + log show/chọn/đóng `choice`/`text_input`.
- Chấm header (user chốt): nhịp về giữa icon; hàng chấm dài lên trên đầu icon.
- Build diag `qsl19diag` chỉ để lấy log (log `qsl19diag:` đã gỡ ở bản final).

## 3. Bẫy gặp
1. `find(..., 1, true)` plain: viết `"pen-40"`, KHÔNG escape `"pen%-40"`.
2. `M.init(ctx)` định nghĩa chấm (1 tham số) — test gọi `M.init(fake_ctx)`.
3. `build()` gọi `layout_header` 2 lần → DROP cộng 2 lần nếu không cờ
   `_header_drop_applied` (base mới thì cho cộng lại).
4. `build_slot` nạp state riêng — test paint-fail phải lấy panel từ
   `widget.content`, không phải state `open_slot` trước đó.
5. Tap-ma: 1 tap adb → Tab8C fire 2 onGesture (~10ms); menu Thêm thì 1 lần.
6. `am start` fail ngay sau cài mới (bấm icon tay); picker SAF phải bấm tay;
   wireless Samsung xoay port liên tục (hỏi port mới mỗi lần).
7. paintTo thật trả nil → xét `okp`, không xét `r` (kẻo vẽ chồng PNG + khung).

## 4. Gate + build + test máy
- `verify --full` exit 0 ×3 (QSL **224/0**, V-PROTOTYPE 370, CHECK_DOCS_OK).
- Marker FULL `V1.3.125-qsl19d-20261206` · LITE `V2.0.100-lite-qsl19d-20261206` ·
  ELITE `V3.0.58-elite-qsl19d-20261206`.
- Build ELITE PASS 0 `^e: ` →
  `deploy/apk/KhoSachElite-V3.0.58-elite-qsl19d-debug-20261206.apk`
  (180.057.547 B, sha `f0aa7fb216ac`).
- **Tab8C PASS** + **Samsung A54 PASS — CHỐT giao diện A54** (06/12): lưới 2×4
  khít · 4 icon bấm ăn · chấm nhịp giữa icon + hàng chấm dài trên icon · ghi chú
  nhiều dòng/to đậm/bút chì/lưu tự đóng · `Patching failed`=0.
- Còn mở: góc bìa mất 1 góc khi thoát ra lưới (chưa có bằng chứng hình — chờ
  chụp) · pha nhắc lịch + thông báo (nhập tay/bút/giọng nói).
