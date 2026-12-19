# proto-viettrang — "Viết trên trang" (P0+P1 PDF · P2b/P2c cỡ nét/tẩy · P3 mượt · Q3 nhận lực · S2 thu nhỏ ngón)

Bản prototype tính năng viết/vẽ trực tiếp lên trang sách (giống BOOX):
nút bút chì bật/tắt, vẽ bằng **bút lẫn ngón tay**, nét lưu tự động theo trang.
**P2b/P2c (2026-11-16, test tay PASS):** thanh cỡ 5 ô cạnh nút bút + tẩy có thanh riêng
+ thanh thu gọn chip. **P3 (2026-11-16/17, test máy PASS):** nét COMMITTED làm mượt
(RDP ε=2 → Catmull-Rom centripetal → bo tròn đầu/góc w≥5) + cache per-stroke.
**Q3 NHẬN LỰC (2026-11-17 — AMENDMENT plan: phương án A + LIVE thấy lực):** width theo
**áp lực bút `p` 0–1** (2 file core `input_android`+`input.lua` + APK V1.3.17) thấy **NGAY
khi kéo** (kiểu NeoReader), fallback speed `v`; COMMIT = smooth + taper.
**S2 THU NHỎ NGÓN (2026-11-26 — chủ dự án duyệt; vòng2: 2× làm VỠ nét khi viết
nhiều → đổi giảm ~10% = ×0.9; **CHỐT 2026-11-26**):** nét **NGÓN** khi nhấc tay tự
**co10% quanh điểm chạm đầu**, **width GIỮ NGUYÊN** + **làm mượt**: LIVE smooth3
paint-only (dữ liệu RAW) · COMMIT pre-smooth → RDP → CR. **Thư pháp:** ghi `v`
(tốc độ px/s) cho từng điểm ngón → `Taper.apply` (chậm→đậm ×1.25, nhanh→mảnh ×0.5
— "vẽ nhanh nét mỏng giả lập bút"). Cờ `state.shrink` **tự bật mỗi lần mở pen**
(không persist settings), tắt được từ menu *"Thu nhỏ10% + mượt + thư pháp (ngón)"*.
**Chỉ id `viettrang-finger` — nét bút nguyên xi.**
Đoạn đầu nét nhảy ~110px (`PAN_THRESHOLD`) **chưa xử lý** — đợt sau (GĐ1 đo2026-11-26).
**S3 HOÃN CỤM (2026-11-26 — chủ dự án duyệt):** nhấc tay → nét vào **pending, CHƯA
render** (vẫn vẽ thô) · mọi hoạt động reset hẹn giờ · **nghỉ0.3s** (`IDLE_FLUSH`) và
không còn nét đang vẽ → **render cả cụm** (thu nhỏ+mượt), mỗi nét **tách riêng**
(không gộp). `page_changed`/tắt viết/tẩy/undo/xoá trang → render nốt trước.
**FIX:** nhả tay trong vùng cụm nút/thanh cỡ khi đang vẽ → trước đây bị nuốt, nét kẹt
tới lần chạm sau mới render; nay đóng nét bình thường.

- Kế hoạch: `plan/koreader-viettrang-p0-p1.md` · `…-p2b-thanh-co-net-xoa.md` ·
  `…-p3-mem-net-co.md` · **`…-q3-speed-taper.md` (AMENDMENT = code theo phần này)**.
  Plan P2 cũ LỖI THỜI HƯỚNG UI.
- Tiêu chuẩn kỹ thuật: `TIETHUAT-VIET-TREN-TRANG-20261116.md` **rev.5** (§2 hợp đồng Q3).
- Tài liệu triển khai: `HANDOVER-VIETTRANG-P3-SMOOTHING.md` · `HANDOVER-VIETTRANG-Q3-NHANLUC.md`
  (khảo sát xong) · TTS NeoReader tách đợt: `HANDOVER-TTS-BOOX.md`.
- Trạng thái: P0+P1+P2b+P2c+P3 **test máy PASS** · **Q3 NHẬN LỰC ĐÓNG (2026-11-17):
  code + gate host (verify 304) + APK V3.3.8-pressure cài Tab8C + TEST OK** (LIVE thấy
  lực · 5.089 điểm `p` trong sidecar). Đợt tiếp theo: tinh chỉnh prompt AI + phần giới
  thiệu nhà tài trợ → `../HANDOVER-AIPROMPT-GIOITHIEU.md`. Cấm tự push/build khi chưa
  được chủ dự án đồng ý (Q3 đã được duyệt riêng).

## Cấu trúc

| File | Vai trò | Host test? |
|---|---|---|
| `_meta.lua` | tên plugin "Viết trên trang" | — |
| `mode.lua` | state machine: writing / button_visible / **tool pen·eraser** (công tắc tổng) / **bar_expanded** (P2c) / **shrink** (S2 — tự bật khi mở pen) | ✅ |
| `pagestore.lua` | nét theo tọa độ TRANG + sidecar JSON atomic + **strokesNear/removeStroke (tẩy)** | ✅ |
| `inputadapter.lua` | chiếm input: stylus token + 9 zone override + **cụm nút/thanh cỡ/chip + nhánh tẩy** + dirty margin **maxgap/3 (P3)** + **`shrink_points`/`step_down_width` trong `_commit` (S2)** + **`pending`/`flush_pending`/`bump_idle` (S3)** | ✅ |
| `viewlayer.lua` | view module: vẽ nét (**LIVE raw · COMMIT smooth+cache — P3**) + **`smooth3` LIVE/COMMIT nét ngón (S2)** + cụm 2 nút/thanh 5 ô/chip | ✅ (phần thuần) |
| `smoothing.lua` **(P3)** | **MỚI** thuần: `rdp` (iterative, ε=2, **Q3: mang `p`**) · `catmull_rom` centripetal (**Q3: interp `p` tuyến tính**) · `smooth` | ✅ |
| `taper.lua` **(Q3)** | **MỚI** thuần: hằng `PMIN/PMAX/V_SLOW/V_FAST` · `sanitize_p/v` · `p_from_v` · `mult` · `apply` (`p`> `v`, carry+smooth3) · `max_mult` · `stroke_wmax` | ✅ |
| `main.lua` | lifecycle, menu "Chức năng bút" (7 mục — thêm **S2 thu nhỏ10%+mượt+thư pháp (ngón)**), autosave, **cỡ nét/cỡ tẩy global**, repaint, **hẹn giờ idle0.3s (S3)** | syntax only |
| `../ref-smoothing/` | reference implementation + experiment (P3-REF **20 PASS**) | ✅ |
| `../probe-pressure.lua` | công cụ đo pressure TẠM (user-patch upvalue-hook — Q3) | — |
| `../verify-viettrang.lua` | test host toàn bộ logic trên (**370 check**) | — |

**Q3 đã sửa 2 file core KOReader** (duyệt riêng 2026-11-17): `base/ffi/input_android.lua`
(phát `ABS_MT_PRESSURE`) + `frontend/device/input.lua` (cất `slot.pressure`, guard Kobo) —
còn lại chỉ dùng API có sẵn:
`registerViewModule` · `registerTouchZones/unRegisterTouchZones` ·
`registerStylusCallback/unregisterStylusCallback` · `addToMainMenu` ·
sự kiện `ReaderReady/PageUpdate/CloseWidget/CloseDocument/Suspend`.

## Hợp đồng UX (đã chốt — P0/P1 + AMENDMENT P2b)

1. Mặc định **ĐỌC** mỗi khi mở sách. **Nút bút = CÔNG TẮC TỔNG**: bật từ menu
   *Chức năng bút → Bật/tắt viết* hoặc chạm nút bút; bấm nút bút khi đang bật →
   **TẮT HẲN cả tính năng** (bút + tẩy + thanh cỡ — mọi tính năng con).
2. Nút **hiện** ≠ đang viết. Bật viết → nút **tự hiện**; ẩn nút khi đang bật =
   tắt viết luôn (không bao giờ kẹt).
3. Nút bút **sáng** (nền đen) = tính năng ĐANG BẬT (bất kể tool); **tối** = tắt.
4. **Nút tẩy** (dưới nút bút) + **thanh cỡ 5 ô** (trái nút bút) = tính năng CON,
   **chỉ hiện khi đang viết**. Nút tẩy chuyển bút↔tẩy (sáng khi tool=eraser).
   Thanh cỡ: bút → độ dày {1,3,5,7,9} (mặc định 3); tẩy → bán kính {5,10,15,22,30}
   (mặc định 10). Bấm ô = áp ngay + lưu global; ô khớp giá trị hiện tại đảo màu.
5. **Chế độ tẩy**: chà ngón/bút lên nét → xoá TRỌN nét cắt vòng tròn tẩy
   (khoảng cách điểm→đoạn ≤ r + width/2); không tạo nét mới. **Ngòi tẩy vật lý**
   luôn xoá khi đang bật (kể cả mode bút); tắt bút → ngòi tẩy không làm gì.
6. Tắt viết → **trả nguyên** hành vi đọc sách cũ (zone + stylus callback gỡ sạch).
7. Chạm nhẹ (tap, 1 điểm) khi vẽ → **không** tạo chấm oan; tự động lưu từng nét.
   Xoá: save **một lần khi kết thúc contact** (nhấc tay) + notify "Đã xoá N nét."

Menu nhánh "Chức năng bút" (6 mục): Bật/tắt viết · Hiện nút bút nổi ·
**Độ dày nét vẽ (N)** [SpinWidget 1–10, chỉ enabled khi đang viết] ·
**Cỡ nét xoá (N)** [SpinWidget 4–40, chỉ enabled khi đang viết] ·
Hoàn tác nét cuối · Xoá nét trang này.

## Dữ liệu

- `DataStorage:getDataDir()/pagestrokes/<document_id>.json` — id lấy từ
  doc_settings key riêng `viettrang_document_id` (per sách, trong `.sdr`).
- Ghi: `.tmp` cùng thư mục → đọc lại + validate + khớp id → `os.rename`.
  Bất kỳ bước nào lỗi → xoá tmp, **giữ nguyên bản cũ**; file hỏng/version lạ
  → chặn ghi tiếp + báo người dùng (không bao giờ ghi đè).
- Preference toàn cục: `viettrang_button_visible` (hiện/ẩn nút) ·
  **`viettrang_stroke_width`** (1–10, mặc định 3) · **`viettrang_eraser_radius`**
  (4–40, mặc định 10). Trạng thái viết + tool LUÔN fresh mỗi cuốn sách.
- Schema version=1 KHÔNG đổi (width per-stroke sẵn có; tẩy gỡ theo identity
  table — không cần id, tương thích file cũ).

## Chạy test (host, không cần máy)

```bash
cd /home/ad/reader && docker run --rm -v "$PWD":/w -v /tmp/opencode:/t -w /w \
  alpine:latest sh -c 'apk add --no-cache lua5.1 lua5.1-lpeg >/dev/null && \
  lua5.1 proto-viettrang/verify-viettrang.lua; echo "EXIT=$?"'
# kỳ vọng: V-PROTOTYPE: 370 PASS, 0 FAIL / EXIT=0
```

JSON lib = LuaJSON 1.3.5 từ `/tmp/opencode/json.lua` (+ `json/`) — **cùng runtime
APK**; mất thì phục hồi từ `koreader/build/common/`.

## Ranh giới đã biết (chưa làm — cần bằng chứng/duyệt riêng)

- **Thư pháp/smooth3 hiện CHỈ cho NGÓN** (duyệt + chốt 2026-11-26). **GHI CHÚ: có thể
  áp cùng cơ chế cho viết bằng BÚT** — nhưng bút đang giữ hợp đồng P3/Q3 (LIVE=RAW +
  taper theo lực `p` đã nghiệm thu); áp smooth3 LIVE cho bút = **đổi hợp đồng P3** →
  phải được chủ dự án duyệt riêng trước khi code (chưa làm).

- **EPUB/PRC**: tọa độ reflow = identity theo trang hiện tại — đúng khi
  không zoom/scroll; chính sách "thử theo trang cũ + CẢNH BÁO" **chưa cài
  thông báo** (plan P0-P1 §0.5).
- **page_scroll (PDF cuộn liên tục)**: transform theo `page_states` chạy được
  nhưng chưa test thật; KOpt crop/reflow chưa có guard riêng.
- **Nét live khi repaint**: nét đang vẽ vẽ lại từ active route — crash giữa
  chừng thì nét dở bị bỏ (không lưu dở — chủ đích). Xoá: crash giữa lượt chà
  mất lượt xoá đó (save cuối contact) — nét cũ an toàn atomic.
- **Vùng cụm nút + thanh cỡ**: contact **bắt đầu** trong cụm (2 nút 56px +
  thanh ~244px khi viết) bị nuốt/action thay vì vẽ — dải cấm vẽ mép phải rộng
  hơn khi thanh hiện (đánh đổi UX, chấp nhận).
- **Cursor tẩy live** (vòng tròn theo tay): chưa làm (nhấp nháy e-ink) — bản sau.
- **Xoay**: méo nhẹ floor transform — user nghiệm thu trong tolerance (P1).

## Lệnh Verify (bắt buộc trước khi báo xong)

Gate của dự án (6 verify) + gate prototype + baseline md5 — xem `AGENTS.md`
và `TIETHUAT-VIET-TREN-TRANG-20261116.md` §10. Cả ba phải xanh; sau đó cập
nhật `STATE.md`.
