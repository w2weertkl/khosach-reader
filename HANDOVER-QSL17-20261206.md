# HANDOVER — QSL17/F3: Ô 2 thời tiết + Ô 3 mô-đun + menu "Thêm" (06/12/2026)

> User chốt 06/12 (xem Tab8C thật): cột 1-ô 2 đang là Lịch là SAI — đúng ra ô 2 =
> thời tiết (bản đã chốt), ô 3 = ô tính năng thêm (hiện tại là Lịch). Ô 3 có thể
> chứa các tính năng thêm về sau. Thiết kế tuỳ chỉnh nằm trong
> **icon ▶ (tab Chức năng/VLC) > Thêm**.

## 1. Phạm vi (chốt)

1. Ô 2 (large) = Đồng hồ + thời tiết (bản đã chốt, không sửa nội dung).
2. Ô 3 (small) = ô mô-đun thay được, mặc định Lịch; gỡ nút "Đổi mô-đun".
3. Nút icon-only góc phải-trên ô 3 (`filter-44-light`, 44px) → mở danh sách đổi
   mô-đun ô nhỏ.
4. Menu "Thêm" trong tab ▶ (vlcplayer): radio Lịch/Đồng hồ/… (✓ = đang gán);
   LITE không có tab ▶ → rớt về tab tools (đúng pattern fallback VLC).
5. Lịch ô nhỏ: chữ TO ĐẬM rõ trên Tab8C (tháng 34 bold, T2..CN ≥18 bold,
   số ngày ≥22 bold fg), viền ô CHẤM "." thay line cứng, tháng/năm rõ.
6. Migration 1 lần trên máy cũ: store `{large=lich}` chưa có small →
   `large="dongho"`, `small="lich"`.

NGOÀI PHẠM VI: nội dung Đồng hồ/Lịch khác (giữ nguyên engine), A54, pen/voice mới.

## 2. Thay đổi code

| File | Đổi |
|---|---|
| `deploy/patches/2-10-qsl-panels.lua` | `DEFAULT_ASSIGN={large="dongho", small="lich"}`; registry `_panels` key `slot:id` (cùng module 2 ô không ghi đè nhau — bẫy QSL17) |
| `deploy/patches/2-11-qsl-view.lua` | build ô 3 = `build_slot("small")` + `_slot_geom_small`; vẽ icon góc (fallback rect "+"); onGesture: nút góc → chooser small, vùng ô 3 → forward module; `open_module_chooser(slot)`; `build_them_items()` + hook `qsl_them`; `migrate_assignments()` 1 lần |
| `deploy/settings/filemanager_menu_order.lua` | thêm `"qsl_them"` vào tab vlcplayer (sau syncbox) |
| `deploy/panels/lich/{manifest.lua,main.lua}` | slots += `"small"`, min `{300,300}`; tháng 34 bold; ngày `max(22, 0.52·cell)` bold fg; viền chấm tròn (`dot_rect` + `paintCircle`); chấm ghi chú tròn |
| `deploy/panels/dongho/manifest.lua` | slots += `"small"` (cho "Thêm" liệt kê) |
| `deploy/panels/{lich,dongho}/assets/icons/filter-44-{light,inv}.png` | icon nút góc ô 3 (copy từ `proto-giaodien/icons-modern/`) |
| `deploy/verify/verify-qsl-panels.lua` | QSL17: assign/ô nhỏ panel/nút góc/tap ô 3/Thêm 2 nhánh/Thêm gán/font+chấm/manifest small/migration; sửa case cũ (placeholder small, gán small, swap button) |
| `deploy/verify/verify-lite.lua` + `deploy/stage-apk.sh` | marker `*-qsl17-20261206`: FULL `V1.3.115` / LITE `V2.0.90-lite` / ELITE `V3.0.48-elite`; count +4 file icon (513/498/501 → 517/502/505) |

## 3. Bẫy gặp (ghi để đợt sau khỏi vấp)

1. **Closure Lua bắt biến vòng lặp**: 2 nút chooser cùng gán module CUỐI (`m.id`
   dùng chung) — phải `local mid = m.id` trong loop. Bắt bằng test host (bấm từng nút).
2. **Registry `_panels[id]` ghi đè**: cùng module (lich) ở 2 ô → state ô sau đè ô
   trước → `find_large_panel()` nil → tap ô lớn chết + tick đồng hồ đứng. Fix:
   key `slot..":"..id`. Trên máy: ô lớn trắng/xám nhưng ô nhỏ vẫn vẽ (widget giữ
   `content` riêng) — dễ nhầm là "chỉ lỗi tap".
3. **Stub luasettings dùng chung bị test QSL15(j) ghi đè** (fresh store mỗi open) →
   assign không lưu được + 6.3/6.4/6.5 fail dây chuyền. Fix: stub QSL15(j) dùng
   chung `ls_stores` theo path.
4. **Verify `build()` trước test UI**: test host phải `set_assignment` tường minh
   (mặc định đã đổi), không trông chờ store từ test trước.

## 4. Kết quả gate (host)

- `bash deploy/verify.sh --full` exit 0 ×3 nhánh: FULL/LITE/ELITE_VERIFY_OK ·
  QSL_VERIFY **170/0** (+22 case QSL17) · V-PROTOTYPE 370/0 · CHECK_DOCS_OK.
- Marker FULL `V1.3.115-qsl17-20261206` · LITE `V2.0.90-lite-qsl17-20261206` ·
  ELITE `V3.0.48-elite-qsl17-20261206`.

## 5. Kết quả build + test máy Tab8C (9E0C3DC4)

- Build ELITE: `BUILD_RESULT=PASS`, 0 dòng `^e: `,
  `KhoSachElite-V3.0.48-elite-qsl17-20261206.apk` (___ B, sha `___`).
- Cài: `adb uninstall` + cài mới (đúng luật, không install -r).
- Test: boot → ô 2 thời tiết + ô 3 Lịch · nút góc → chooser → đổi ô 3 ·
  tab ▶ > Thêm → radio Lịch/Đồng hồ ✓ đúng ô 3 · chữ Lịch to/đậm/chấm rõ ·
  tap ngày + ghi chú trong ô 3 · `adb logcat -d | grep -c 'Patching failed'` = 0.
- Ảnh: `sftp:…/giao-dien/qsl17-20261206/`.

## 6. QSL17b/c/d/e (06/12 — user báo lỗi sau test QSL17)

- **User chốt**: (1) **bỏ banner 7 kỳ quan** (xám/trống); (2) **lỗi chuyển ô 3**:
  dialog lúc hiện lúc không + trắng ô 3 sau chuyển (chỉ ô 3); (3) pha sau: tính năng
  lịch + thông báo lịch (nhập tay/bút/giọng nói).
- **QSL17b**: xoá banner + 7 PNG (`panels/lich/main.lua`, `\_layout banner_h=0`);
  verify QSL17b (bundle 0 PNG + nguồn sạch), count FULL/LITE/ELITE 510/495/498.
- **QSL17c**: dialog hiện **trễ 0.5s** (pattern QSL14, chống tap-ma đóng ngay) +
  `_chooser_pending` chống mở chồng + `switch_guard(mid, 1.5s)` chống double-rebuild
  (cả chooser lẫn Thêm). Test host: dialog chưa hiện ngay → hiện sau drain cb;
  chọn trùng <1.5s → chặn rebuild.
- **QSL17d (chẩn đoán)**: thêm log 1 lần/panel khi paint fail (trước đây CÂM) +
  case host (xám×2 + log×1, 3 fail → tự tắt + ô báo, budget ≥250ms).
- **QSL17e (fix gốc)**: log máy bắt được `paint quá thời gian (125ms > 100ms)` —
  paint Lịch (60+ TextWidget + 100+ paintCircle) vượt budget 100ms → tô xám, mà
  SlotWidget thay content = error_box **ngay lần đầu** → xám vĩnh viễn tới rebuild.
  Fix `2-10`: budget paint **100→500ms** + fail thoáng qua **giữ content** để lần vẽ
  sau thử lại (chỉ tô xám cố định khi đã tự tắt sau 3 lỗi liên tiếp).
- Gate `verify --full` exit 0 ×3 (QSL **179/0**, V-PROTOTYPE 370, CHECK_DOCS_OK).
  Build ELITE `KhoSachElite-V3.0.48-elite-qsl17e-debug-20261206.apk` (180.065.739 B,
  sha `0b7817705c02`). **Test Tab8C PASS cả 2 đường** (nút góc + ▶>Thêm, cả 2 chiều,
  kể cả bấm nhanh liên tiếp) · `Patching failed`=0.
- Bẫy mới (ghi để đợt sau khỏi vấp): (1) single adb tap → Tab8C fire **2 onGesture**
  (~10ms); (2) tap icon launcher lệch vị trí — trong app thì chuẩn; (3) `am start`
  fail ngay sau cài mới (dù pm path có) — phải bấm icon tay; (4) fail paint lần đầu
  KHÔNG được thay content (tự chữa ở lần vẽ sau).
