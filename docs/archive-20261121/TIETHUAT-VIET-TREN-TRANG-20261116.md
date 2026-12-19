# TIẾU CHUẨN KỸ THUẬT — "Viết trên trang" (viettrang) — P0 + P1 PDF

> Cập nhật 2026-11-17 (**rev.5 — Q3 NHẬN LỰC**): tài liệu CHUẨN cho tính năng —
> mọi sửa đổi phải bám mục này (phần "Quy tắc sửa đổi" ở cuối). Kế hoạch gốc:
> `plan/koreader-viettrang-p0-p1.md` (đã duyệt) · plan Q3: `plan/koreader-viettrang-q3-speed-taper.md`
> (**AMENDMENT**: Q-A=A pressure · Q-B'=LIVE thấy lực · hằng số đo tay chủ dự án).
> **Q3 nhận lực ĐÃ CODE + GATE HOST (2026-11-17)** — §2 hàng "Q3 nhận lực" · §4 pipeline ·
> §6 field `p`/`v` · §7 API `taper`. §8 bằng chứng máy bổ sung sau cài APK + test bút.
> Trạng thái trước: P0+P1 test tay ALL PASS · P2b + P2c test tay PASS (2026-11-16) ·
> P3 làm mượt (rev.4) test máy PASS — **LIVE=RAW của rev.4 đã bị rev.5 thay ở hàng Q3**.

## 1. Mục đích & phạm vi

Viết/vẽ trực tiếp lên trang sách (kiểu BOOX): nút bút chì bật/tắt, vẽ bằng **bút lẫn
ngón tay**, nét tự lưu theo trang. **Phạm vi đã nghiệm thu: PDF trang cố định (P0+P1).**
EPUB/PRC, page_scroll, KOpt crop = CHƯA làm (§9).

**ĐÃ sửa 2 file core (Q3 nhận lực — chủ dự án duyệt 2026-11-17, AMENDMENT plan Q3):**
`koreader/base/ffi/input_android.lua` (phát `ABS_MT_PRESSURE` float 0–1 ở down + move/historical)
+ `koreader/frontend/device/input.lua` (nhánh cất `slot.pressure`, **guard
`pressure_event ~= ABS_MT_PRESSURE` → Kobo byte-identical**) → **build APK riêng**
(V1.3.17-pressure-20261117). Phần còn lại chỉ dùng API public sẵn có
(`registerViewModule`/`registerTouchZones`/`registerStylusCallback`/`addToMainMenu`);
baseline: diff chỉ `input.lua` (cố ý, core Q3) + file upstream đã biết.

## 2. Hợp đồng UX (đã chốt với chủ dự án — không đổi không báo)

**P0/P1 + AMENDMENT P2b (2026-11-16): nút bút = CÔNG TẮC TỔNG của cả tính năng.**
*"Chức năng bút mở trong menu; khi có bút thì có thể xoá và chỉnh kích thước.
Tắt bút là tắt tính năng vẽ (gồm cả bút – tẩy – chỉnh kích thước – tính năng con)."*

| Trạng thái | Hành vi |
|---|---|
| Mặc định mỗi khi mở sách | **ĐỌC** (`writing=false, tool="pen"`); `button_visible` nhớ theo preference toàn cục |
| Bật viết (menu hoặc nút bút) | nút **TỰ hiện**; `writing=true, tool="pen"` — luôn thấy cách thoát |
| Nút bút **sáng** (nền đen) | tính năng **ĐANG BẬT** (đèn nguồn — bất kể tool pen/eraser) |
| Nút bút **tối** (nền trắng, viền đen) | đang tắt: nút chỉ để bật |
| Bấm nút bút khi đang bật | **TẮT HẲN** cả tính năng (kể cả đang tẩy) — gỡ zone, trả nguyên đọc sách |
| Nút tẩy (dưới nút bút) + thanh cỡ 5 ô (trái nút bút) | **tính năng CON — chỉ hiện/hoạt động khi `writing=true`** |
| Bấm nút tẩy (khi đang bật) | chuyển `tool` bút↔tẩy; tẩy **sáng** khi `tool=="eraser"`; bấm lại → về bút |
| Thanh cỡ khi tool=pen | 5 ô độ dày {1,3,5,7,9} (mặc định 3) — chấm đặc tỉ lệ; bấm ô = áp ngay + lưu global |
| Thanh cỡ khi tool=eraser | 5 ô bán kính tẩy {5,10,15,22,30} (mặc định 10) — vòng tròn rỗng tỉ lệ |
| Ô đang chọn | khớp CHÍNH XÁC giá trị hiện tại → đảo màu (nền đen, glyph trắng); giá trị lẻ (spin) → không ô nào sáng |
| **P2c — thanh thu gọn** | chọn cỡ xong → thanh **THU GỌN còn 1 ô chip** sát trái nút bút (nền đen, glyph cỡ HIỆN TẠI — tỉ lệ theo giá trị thật kể cả giá trị lẻ); **bấm chip → mở lại 5 ô**; đổi tool bút↔tẩy → mở lại; tắt bút → lần bật sau mở rộng (reset) |
| **Toast (P2c — tránh xếp chồng notification)** | CHỈ toast: bật/tắt bút · "Đã xoá N nét." (cuối contact) · lỗi. **Đổi cỡ + đổi tool KHÔNG toast** — feedback thị giác: chip glyph · nút tẩy sáng · thanh đổi hình (chấm↔vòng). *Lý do: Notification của KOReader xếp chồng (`_shown_list`) — bấm nhanh → nhiều dòng hướng dẫn chồng lên = lỗi "chữ hướng dẫn đầy màn hình" 2026-11-16* |
| Chế độ tẩy (`writing && tool=="eraser"`) | chà ngón/bút → **xoá TRỌN nét** cắt vòng tròn tẩy; không tạo nét mới |
| **P3 — NÉT MƯỢT (rev.4 — LIVE phần đã bị rev.5 thay, xem hàng Q3)** | ~~LIVE = RAW~~ **đã đổi ở Q3** · **COMMIT (nhấc tay) = nét "settle" sang MƯỢT 1 lần** (RDP ε=2px màn → Catmull-Rom centripetal → bo tròn đầu/góc khi w≥5) + cache. Nét CŨ đã lưu tự mượt (render-time, KHÔNG đổi dữ liệu JSON). Tham số: `SMOOTH_EPS=2.0`, `SMOOTH_MAX_SUB=10`, circle r=floor(w/2)≥2 — không thêm setting/menu |
| **Q3 — NHẬN LỰC (chủ dự án duyệt 2026-11-17 — AMENDMENT: phương án A + LIVE thấy lực, kiểu NeoReader)** | **LIVE (đang kéo) = hình THÔ (không RDP/CR/circle — giữ perf P3) NHƯNG width theo LỰC thấy NGAY** (nhấn mạnh → đậm ra ngay · nhả → mảnh); **COMMIT = smooth + taper** khi nhấc tay. Nguồn per-point: **`p` = áp lực MotionEvent 0–1** (2 file core mới — Tab8C đo 0.0325→1.0) **ƯU TIÊN**; fallback **`v`** = speed px/s (khi chưa có APK/pressure). `mult = PMIN + (PMAX−PMIN)×clamp(p_eff)` · hằng **`PMIN=0.5 · PMAX=1.25 · V_SLOW=1000 · V_FAST=4000`** (đo tay chủ dự án: speed p25=992/p90=3609; PMIN cũ 0.35 bị test "quá mảnh" → đổi) · smooth3 window=3 chống jitter · **CHỈ bút** (ngón = không taper, width đều) · nét cũ không `p`/`v` → render GIỐNG HỆT trước Q3 · không thêm setting/menu |
| Ngòi tẩy vật lý (TOOL_ERASER) | luôn xoá khi `writing=true` (kể cả mode bút); tắt bút → không làm gì |
| Ẩn nút khi đang bật | = **tắt viết luôn** (reason `also_stopped_writing`, tool về pen) — không bao giờ kẹt |
| Tắt viết | gỡ toàn bộ zone + khôi phục stylus callback cũ → **trả nguyên** đọc sách |
| Chạm nhẹ (tap, 1 điểm) khi vẽ | **không** tạo chấm oan (nét <2 điểm bị bỏ) |
| Lưu nét vẽ | **tự động từng nét**, atomic (§6) |
| Lưu xoá | **MỘT lần khi kết thúc contact** (nhấc tay) + notify "Đã xoá N nét." (§6) |
| Menu | nhánh **"Chức năng bút"** 6 mục (kể cả khi nút ẩn): Bật/tắt viết · Hiện nút bút nổi · Độ dày nét vẽ (N) [spin 1–10] · Cỡ nét xoá (N) [spin 4–40] · Hoàn tác nét cuối · Xoá nét trang này. 2 mục spin **chỉ enabled khi đang viết** |

## 3. Kiến trúc (plugin riêng — không đụng core)

`proto-viettrang/viettrang.koplugin/` (push vào `/sdcard/koreader/plugins/`):

| File | Vai trò | Host test |
|---|---|---|
| `mode.lua` | state machine thuần: `fresh/setWriting/toggleWriting/setTool/pickSize/toggleBar/setButtonVisible/buttonAppearance/toSettings/fromSettings` — writing + button_visible + **tool (pen/eraser)** + **bar_expanded (P2c)** | ✅ |
| `pagestore.lua` | dữ liệu nét theo TRANG + route input + sidecar JSON atomic + **tẩy: `point_seg_dist/strokesNear/removeStroke`** | ✅ |
| `inputadapter.lua` | chiếm input khi bật viết: stylus token + 9 touch zone `overrides` + **cụm nút/thanh cỡ/chip (DOWN-only, kind pen·erase·size·bar) + nhánh tẩy (ngón/bút/ngòi vật lý)** | ✅ |
| `viewlayer.lua` | view module: vẽ nét (lưu + đang vẽ) + **cụm 2 nút 56px + thanh 5 ô / chip 1 ô** (`cluster_rects/hit_ui/selected_cell/circle_points/pen_dot_d/eraser_rr`) | ✅ phần thuần |
| `smoothing.lua` **(P3)** | MỚI thuần: `rdp(pts,eps)` (iterative, **Q3: mang `p`**) · `catmull_rom(pts,max_sub)` (centripetal α=0.5, **Q3: interp `p` tuyến tính**) · `smooth` — làm mượt nét COMMITTED (render-time, không đổi dữ liệu) | ✅ |
| `taper.lua` **(Q3)** | MỚI thuần: hằng `PMIN/PMAX/V_SLOW/V_FAST/WINDOW` · `sanitize_p/sanitize_v` · `p_from_v` · `mult` · `apply` (nguồn `p` ưu tiên `v`, carry+smooth3) · `max_mult` · `stroke_wmax` | ✅ |
| `main.lua` | lifecycle, menu 6 mục, autosave, **cỡ nét/cỡ tẩy global + erase_at/on_erase_end**, repaint, wiring deps | syntax + máy thật |
| `../verify-viettrang.lua` | gate host (**304 check** — P0/P1 117 + P2b + P2c + P3 39 + **Q3 47**) | — |

**API core đã dùng (đúng contract, không khác):**
- `ReaderView:registerViewModule(name, widget)` → `widget:paintTo(bb,x,y)` gọi **SAU cùng**
  trong `ReaderView:paintTo` → nét nằm trên nội dung trang.
- `InputContainer:registerTouchZones/unRegisterTouchZones` + `overrides` → `DepGraph:addNodeDep(zone_của_họ, zone_của_mình)`
  → serialize ra **mình trước**; gỡ bằng `removeNode` (node mình không có deps → xoá sạch, không để sót).
- `Input:registerStylusCallback/unregisterStylusCallback` — token kiểu writenote:
  lưu `prev`, chỉ khôi phục nếu callback hiện tại **vẫn là của mình** (không đè bên khác).
- Menu: `ReaderMenu:registerToMainMenu` + `sorting_hint="more_tools"` → submenu **"Công cụ khác"** trong tab 🔨.
- Lifecycle (được gọi qua `WidgetContainer:propagateEvent`): `onReaderReady` (nạp file + sync) ·
  `onPageUpdate` (đóng nét dở) · `onCloseWidget`/`onCloseDocument` (gỡ stylus + lưu nốt) · `onSuspend` (lưu).

## 4. Hệ thống tọa độ & repaint (NGUỒN GỐC biến thiên — đọc kỹ trước khi sửa)

- **Nét LUÔN lưu tọa độ TRANG** qua `view:screenToPageTransform` (PDF: chia zoom, trừ offset;
  reflow: identity + `page = trang hiện tại`). Không lưu tọa độ màn → giữ được khi zoom/xoay.
- Vẽ: mỗi điểm → `view:pageToScreenTransform(page, {x,y,w=1,h=1})` → điểm ngoài khung trả
  `nil` → **bỏ điểm** (đoạn đứt ở mép — chủ đích). Độ dày nét khi vẽ = `stroke.width × zoom`
  (`state.zoom`, reflow = 1).
- **Repaint vùng bẩn**: bbox điểm ± (width/2+2) tọa độ TRANG → transform →
  `UIManager:setDirty(view.dialog, "partial", Geom)` — không repaint toàn màn khi vẽ.
- Nét **đang vẽ** (chưa nhấc tay) do `viewlayer` vẽ kèm từ `adapter:active_strokes()` →
  thấy nét NGAY khi kéo; **P3 (hợp đồng mới): LIVE vẽ RAW y hệt bản cũ — KHÔNG smooth
  trong lúc vẽ** (phản hồi tức thì; đo: smooth mỗi frame = delay khi viết nhanh).
- **P3 — render mượt CHỈ cho nét COMMITTED** (rev.4): `smoothing.lua` (RDP ε=2px màn
  → Catmull-Rom centripetal α=0.5) + `paintCircle` bo đầu/góc khi w≥5. Pipeline chạy
  **1 lần/nét** với cache per-stroke (`_smooth_cache`, key `#pts:zoom:ox:oy` — field
  KHÔNG vào JSON: serialize chỉ copy id/page/color/width/points). Nét CŨ tự mượt.
  **Lý do ε=2:** ε=1 ĐO KHÔNG khử jitter ±1px xen kẽ (deviation 2>ε). Margin dirty
  thêm `ceil(maxgap/3)` cho overshoot spline (đo worst 0.1215×maxgap — phủ 100%).
  **Drop điểm ngoài khung vẫn TRƯỚC smooth** ("đứt ở mép" giữ nguyên — cong mép sát
  khung có thể khác nhẹ, chấp nhận).
- **Xoay máy:** transform dùng chung `state` với render → nét gần đúng; biến thiên đo được
  = **méo nhẹ (floor của `transformByScale`, `+0.001`) — user nghiệm thu: trong tolerance
  chấp nhận** (2026-11-16). Không có hệ tọa độ riêng cho xoay.
- **Q3 — NHẬN LỰC (rev.5):** `input_android.lua` phát `ABS_MT_PRESSURE` (float 0–1, down +
  move/historical — `AMotionEvent_getPressure/getHistoricalPressure`) → `input.lua` cất
  `slot.pressure` (nhánh SAU drop-hover + **guard Kobo** — thiết bị khác byte-identical) →
  `routeStylusEvents` truyền nguyên slot (không đổi API) → `inputadapter` ghi **`p`**
  (clamp 0–1, NaN→nil) + **`v`** (speed fallback: `dist_screen/dt`, dt = Δfts/1e6) cho điểm
  vừa append (điểm ĐẦU có `p` không `v`; append bị filter → prev không update; ngón =
  gesture → không `p`/`v`). **LIVE:** `Taper.apply` → `draw_segments_tapered` (width lerp
  từng điểm — HÌNH THÔ, không circle/cache — thấy lực NGAY). **COMMIT:** apply → `rdp`
  (mang `p`) → `catmull_rom` (interp `p` TUYẾN TÍNH — không dùng CR weights cho scalar) →
  cache `{key,verts,path,tapered}` → `_render_smooth_tapered` (circle theo width đỉnh).
  Nguồn data: **`p` ƯU TIÊN**, thiếu dùng `v`; không có → `apply=false` → render y hệt cũ.
  Margin/erase dùng `stroke_wmax` = `width × max_mult` (không data → `max_mult=1` → GIỐNG CŨ).
- Bẫy đã biết (đừng vi phạm): rect0×0 → `notIntersectWith` trả `true` → `pageToScreen`
  trả `nil` → rect dirty **phải w,h ≥ 1**; `Geom` cần cả `w/h` khi transform.

## 5. Sở hữu input (không kẹt — thiết kế 3 tầng)

```
KHI writing=false + button_visible=false → KHÔNG đăng ký gì (đọc sách nguyên bản)
KHI writing=true hoặc nút đang hiện   → enable():
  1. 9 zone fullscreen (touch/pan/pan_release/tap/swipe/hold/hold_pan/hold_release/double_tap)
     overrides = MỌI zone đang có trên ui._zones (loại zone của mình, sort ổn định,
     quét TẠI LÚC enable) → handler mình luôn đứng trước mọi zone đọc sách.
  2. Stylus callback: lọc tool ∈ {PEN=1, ERASER=2, HIGHLIGHTER=3} — ngón lọt qua
     routeStylusEvents → trả false → gesture fallback.
     Bút: NUỐT trọn khi đang viết (không lật trang bằng bút).
```
- **Điểm bắt đầu nét:** `touch` (ngón) / stylus DOWN (bút). Chuyển `pan` → kéo dài;
  `pan_release`/`swipe`/`tap`/`hold_release` → đóng. Nét đã vẽ xong → commit (≥2 điểm).
- **Id đổi giữa chừng** (mất UP): route `restart`/manual-up → nét cũ **vẫn được commit**.
- **Cụm nút + thanh cỡ là vùng cấm (P2b):** contact bắt đầu TRONG cụm → nuốt toàn bộ
  (kể cả trượt ra); action **chỉ 1 lần ở DOWN**: `hit_ui` → "pen" (toggle_writing =
  công tắc tổng) / "erase" (toggle_eraser = chuyển tool) / "size",i (pick_size).
  Bút trên cụm cũng action được. Nút tẩy + thanh chỉ hit khi `writing=true`.
- **Nhánh tẩy (P2b, trước nhánh vẽ):** `writing=true` và (tool=="eraser" hoặc ngòi
  TOOL_ERASER) → mỗi frame DOWN/MOVE gọi `erase_at(page,x,y,radius_chốt_DOWN)`;
  KHÔNG tạo route/nét; UP → `on_erase_end(count)`. `writing=false` → ngòi tẩy trả
  false (đọc bình thường). Đổi tool giữa chừng → `page_changed()` đóng nét/contact dở.
- **Width/radius chốt tại DOWN** (`get_width`/`get_eraser_radius`) — đổi cỡ giữa
  nét không ảnh hưởng nét đang vẽ; nét cũ giữ độ dày đã lưu (per-stroke).
- **Lỗi → fail-open:** handler bọc `pcall` → lỗi trả `false` (trả lại đọc sách) +
  log mã `handler:`/`stylus:` — không crash, không kẹt. `erase_at` lỗi cũng pcall
  riêng (count không tăng, contact vẫn kết thúc bình thường).
- `page_changed` → `route cancel` + kết thúc contact xoá (không giữ dở qua trang).
  `disable()` → cancel mọi route + `on_erase_end` mọi contact xoá dở.

## 6. Dữ liệu & an toàn (không bao giờ mất/nhầm bản cũ)

- **Vị trí:** `DataStorage:getDataDir()/pagestrokes/<document_id>.json`.
  `document_id` = doc_settings key riêng **`viettrang_document_id`** (gen `hex-hex-hex`,
  regex `^[%w%-_]+$`) — theo sách trong `.sdr`, KHÔNG phụ thuộc tên file, KHÔNG trộn với
  `notes/<id>.json` của writenote.
- **Ghi (atomic, mỗi nét):** serialize → `.tmp` cùng thư mục → đọc lại → `decode` (pcall) →
  `validate` → **khớp document_id** → `os.rename`. Bất kỳ bước nào lỗi → `remove(tmp)`,
  **giữ nguyên file cũ**, báo mã lỗi. File cuối ≤5MB.
- **Đọc:** `version~=1` / JSON hỏng / id lệch / quá lớn → **lỗi RÕ, không trả store nửa vời,
  KHÔNG ghi đè** → state `blocked`: vẫn vẽ được trong RAM nhưng **từ chối save** +
  notify 1 lần *"File nét của sách này bị hỏng — nét mới sẽ KHÔNG được lưu."*
- **Giới hạn (LIMITS):** ≥2px giữa 2 điểm · ≤5000 điểm/nét · ≤500 nét/trang · ≤20000 trang.
- **Field per-point Q3 (OPTIONAL — schema version GIỮ 1):** điểm có thể mang **`p`**
  (lực 0–1) và/hoặc **`v`** (speed px/s). `serialize`/`fromTable` copy `points` theo
  **reference** → JSON tự mang field (KHÔNG sửa serialize — đính chính handover Q3 §2.2.3);
  `validate` reject `p`/`v` không phải number → `bad_point` (file CŨ không field vẫn load —
  backward compat). Lưu tại capture (sanitize — NaN không bao giờ vào JSON).
- **Preference toàn cục:** `viettrang_button_visible` · **`viettrang_stroke_width`
  (1–10, mặc định 3)** · **`viettrang_eraser_radius` (4–40, mặc định 10)** — ghi qua
  `G_reader_settings`, clamp khi đọc. Trạng thái viết + tool **không** lưu — fresh
  mỗi cuốn sách.
- **Xoá (P2b):** `strokesNear` (khoảng cách điểm→ĐOẠN ≤ r + width/2 — không lọt nét
  khi ngón nhanh điểm thưa) → `removeStroke` theo **identity table** (không cần id —
  tương thích file cũ chưa có id, KHÔNG đổi schema). Repaint bbox từng nét bị xoá.
  **Save MỘT lần khi kết thúc contact** (`on_erase_end`) — lệch chủ đích so autosave
  từng nét vẽ: crash/force-stop giữa lượt chà mất lượt xoá đó (nét cũ an toàn atomic);
  đổi lấy đỡ ghi flash mỗi frame. `page_changed`/`disable` cũng kết thúc contact xoá.
- **Log:** chỉ mã lỗi/đếm — **không bao giờ** log nội dung sách/điểm vẽ (verify bắt pattern).

## 7. Cấu trúc file & API nội bộ (hợp đồng giữa các file)

```
main.lua        sở hữu state (Mode) + store (Pagestore) + adapter + layer
                + cache _width/_radius (setting global)
  deps.adapter  = { ui, input, view, get_state, store(fn), on_commit(page),
                    on_dirty(page, rect_trang), hit_ui(x,y)→"pen"/"erase"/"size",i,
                    toggle_writing, toggle_eraser, pick_size(i),
                    get_width, get_eraser_radius, erase_at(page,x,y,r)→count,
                    on_erase_end(count), notify, log_err }
  deps.layer    = { get_state, get_store(fn), active_strokes(fn),
                    get_width, get_eraser_radius, button_size?, log_err }
inputadapter    :enable()/:disable() idempotent · :handle_slot(slot)→bool ·
                  :handle_gesture(ges_type, ges)→bool · :active_strokes() ·
                  :page_changed() (đóng nét dở + kết thúc contact xoá)
viewlayer       :paintTo(bb,x,y) (pcall bọc trong) · statics thuần:
                  cluster_rects(dims,size,writing,expanded) ·
                  hit_ui(x,y,dims,size,writing,expanded)→"pen"/"erase"/"size",i/"bar" ·
                  selected_cell(values,current) · circle_points(cx,cy,r,n) ·
                  pen_dot_d(v)/eraser_rr(v) (P2c, clamp 4–30/3–17) ·
                  current_pages(view) · stroke_points_screen(view,page,stroke) —
                  **Q3: mang theo `p`+`v` (thiếu là taper chết)** ·
                  draw_segments(bb,pts,w,color) (rasterizer cũ — glyph + LIVE không data) ·
                  **draw_segments_tapered(bb,pts,w,color) (Q3 — width lerp p từng điểm)** ·
                  **draw_stroke(bb,pts,w,color) (P3 — pipeline mượt đầy đủ)** ·
                  **_render_smooth(bb,verts,path,w,color) (P3 — path + circle ≥r2)** ·
                  **_render_smooth_tapered (Q3 — circle theo width đỉnh)** ·
                  _paint_stroke(...[,is_active]) — **is_active: có data → tapered (Q-B',
                  thấy lực NGAY), không data → RAW; committed: smooth+cache+taper** ·
                  hằng PEN_WIDTHS/ERASER_RADII/BUTTON_SIZE/BAR_CELL/BAR_GAP/BTN_GAP ·
                  SMOOTH_EPS=2.0 · SMOOTH_MAX_SUB=10 (P3)
smoothing       rdp(pts,eps) · catmull_rom(pts,max_sub) · smooth — **Q3: carry/interp `p`**
taper **(Q3)**  sanitize_p (0 hợp lệ, clamp, NaN→nil) · sanitize_v · p_from_v · mult ·
                  apply(pts)→bool (p ưu tiên v · carry · smooth3 · gắn mọi điểm) ·
                  max_mult(pts) · stroke_wmax(stroke) ·
                  hằng PMIN=0.5 PMAX=1.25 V_SLOW=1000 V_FAST=4000 WINDOW=3
pagestore       addStroke/getStrokes/undoLast/clearPage/countAll ·
                  point_seg_dist/strokesNear( **Q3: reach = r + stroke_wmax/2** )/removeStroke ·
                  newRoute/route(action,ev) · serialize/validate(**Q3: check p/v number**)/fromTable ·
                  save/load(dir,id,store,fs,codec)
inputadapter    :enable()/:disable() idempotent · :handle_slot(slot)→bool ·
                  :handle_gesture(ges_type,ges)→bool · :active_strokes() · :page_changed() ·
                  **_point_speed(rec,slot) (Q3 — dt Δfts/1e6 → px/s)**
mode            fresh/isValid/setWriting/toggleWriting/setTool/pickSize/toggleBar/
                  setButtonVisible/buttonAppearance/toSettings/fromSettings ·
                  TOOLS={pen,eraser} · DEFAULT.bar_expanded=true (P2c, KHÔNG persist)
```
- Zone id **bắt đầu bằng `viettrang_`** (9 cái, `OWN_IDS` loại khỏi overrides).
- API cũ `button_rect/button_hit` **đã xoá hẳn** (P2b) — thay bằng cluster_rects/hit_ui.
- Mọi sửa file này → **chạy lại verify** (§10).

## 8. Nghiệm thu (BẰNG CHỨNG THẬT — phân code-vs-machine)

**Host P0/P1 (2026-11-16):** `lua5.1 proto-viettrang/verify-viettrang.lua` →
**`V-PROTOTYPE: 117 PASS, 0 FAIL`, EXIT=0** (mode · route · atomic save 6 bước lỗi ·
JSON hỏng không ghi đè · zone override · stylus token không đè bên khác · bút-trên-nút toggle
1 lần · round-trip screen→page→screen zoom1.5 ≤1px · pcall fail-open · log chỉ mã).
Gate dự án: `V1_SYNTAX_OK` + 6 verify (225+357) `GATE_EXIT=0`; baseline 968/968 md5 khớp.

**Host P2b (2026-11-16, sau code thanh cỡ + tẩy):** verify nâng cấp →
**`V-PROTOTYPE: 191 PASS, 0 FAIL`, EXIT=0** (+74 check: mode tool/công tắc tổng ·
cluster layout/hit_ui boundary · width/radius chốt DOWN · cụm nút DOWN-only cả 2 kênh ·
chế độ tẩy ngón/bút/ngòi vật lý · strokesNear khoảng cách đoạn + reach width/2 ·
removeStroke identity · save xoá cuối contact · fail-open erase_at). Gate dự án
6 verify `GATE_EXIT=0`; baseline 968/968 (diff chỉ file upstream đã giải thích).
**P2b CHƯA test máy** (ADB trống lúc code — chờ cắm Tab8C, checklist plan P2b §4).

**Máy Tab8C — P2b test tay (2026-11-16, người dùng thao tác):**
- Push 6 file md5 host↔máy **6/6 khớp** (bản cũ đã backup `.bak-20261116` trên máy) ·
  boot sạch `Patching failed=0`, `FATAL=0`, `RD loaded plugin viettrang` đúng datadir.
- **Smoke test từ xa (adb, ngón):** bật bút → chọn ô cỡ 4 → nét mới `width:7` trong
  JSON (nét cũ giữ `width:3`) · tẩy: chà → đúng nét width-7 bị xoá, 3 nét P1 còn nguyên
  (57/90/75 điểm, `version 1`) · tắt bút → tap vùng nút tẩy = **hành vi đọc sách**
  (trang cuối → dialog `end_document`) · 0 lỗi Lua.
- **Test tay (báo cáo chủ dự án):** ① vẽ bút + ngón **OK cả EPUB lẫn PDF**, thoát vào
  lại **chữ hiện đúng vị trí** ② **11 mục checklist OK, không lỗi** ③ hiện tượng nhỏ:
  lúc muốn xoá có *"chữ kiểu như hướng dẫn đầy màn hình lặp lại"* — không tái hiện được.

**Root cause hiện tượng ③ (đo được, không đoán):** KOReader `Notification` **xếp chồng**
(`notification.lua:65 _shown_list` — toast mới đẩy xuống dưới, timeout 2s) → burst toast
trong 2s = nhiều dòng chữ hướng dẫn chồng lên nhau. Nguồn burst: toast đổi mode
("CHẾ ĐỘ XOÁ: chà lên nét để xoá…") + toast đổi cỡ ("Độ dày nét: N") khi bấm nhanh.
**Fix P2c:** bỏ 2 loại toast này (feedback thị giác: chip glyph · nút tẩy sáng · thanh
đổi hình) — giữ toast bật/tắt bút + "Đã xoá N nét." + lỗi.

**Host P2c (2026-11-16 — thanh thu gọn):** verify **`V-PROTOTYPE: 218 PASS, 0 FAIL`,
EXIT=0** (+27: mode pickSize/toggleBar/reset · chip 1 ô + hit "bar" · pen_dot_d/eraser_rr
clamp · adapter "bar" DOWN-only cả 2 kênh). Gate 6 verify `GATE_EXIT=0`; baseline 968/968.
**P2c đã push máy (4 file md5 4/4 khớp) + restart boot sạch — chờ test tay thu gọn.**

**Máy Tab8C `9E0C3DC4` (2026-11-16, test tay — ALL PASS):**
- Push6 file md5 host↔máy khớp · `Plugin loaded viettrang` ·
  `RD loaded plugin viettrang at /storage/emulated/0/koreader/plugins//viettrang.koplugin` ·
 0 lỗi Lua (`Patching failed`=0, không `attempt to` thật).
- Test tay đầy đủ: menu *Chức năng bút*4 mục · nút nổi hiện/bật-sáng · **vẽ ngón + bút
  (nét hiện ngay khi kéo)** · tắt viết → lật trang/bôi đen bình thường · undo/clear ·
  reopen sách **nét còn nguyên** · **xoay máy: nét gần đúng, méo nhẹ — chấp nhận**.
- Kinh nghiệm log/screenshot máy: `ADB-TEST.md` mục **`## [V3.6]`** (screencap đóng băng theo
  refresh, chứng minh switch tab bằng log, tọa độ điều hướng).

**Host P3 (2026-11-16/17 — làm mượt nét):** verify **`V-PROTOTYPE: 257 PASS, 0 FAIL`,
EXIT=0** (218→257 = +39: rdp bài học ε=2 · catmull-rom qua đúng điểm/không tự cắt ·
draw_stroke circle tọa độ nguyên r≥2 · **H2 nét cũ nguyên xi + không vào serialize** ·
margin dirty maxgap/3 · H4 drop-ngoài-khung trước smooth · perf budget + determinism ·
**P3live: nét live = RAW y hệt draw_segments cũ, không cache**). Gate 6 verify
`GATE_EXIT=0`; baseline 968/968 (diff chỉ file upstream). Reference implementation +
experiment: `proto-viettrang/ref-smoothing/` — **P3-REF 20 PASS, 0 FAIL** (overshoot
worst 0.1215×maxgap/1203 case; stamps 5000đ: 30866 vs 30950 thô; smooth ~40ms host
→ cache per-stroke bắt buộc).

**Máy Tab8C P3 (2026-11-16/17 — push + test):** push 3 file md5 3/3 · boot sạch0 lỗi
Lua. **Báo cáo test đầu:** mượt thấy rõ ✔ nhưng **viết nhanh bị delay** (smooth O(n)/frame
cho nét sống) → fix theo hướng chủ dự án: **LIVE=RAW (y hệt BOOX), COMMIT=settle khi nhấc
tay**, circle chỉ w≥5 → push lại viewlayer. **Test lại: "phản hồi rất tốt y chang như
Boox"** ✔ settle mượt ✔. Chi tiết: `ADB-TEST.md ## [V3.8]`. Q3 nhận lực: khảo sát xong
(V3.7 mục 6 — pressure MotionEvent 0.03→1.00 + kernel Wacom 0–4095) → `HANDOVER-VIETTRANG-Q3-NHANLUC.md`.

**Host Q3 nhận lực (2026-11-17 — AMENDMENT: A pressure + LIVE thấy lực):** verify
**`V-PROTOTYPE: 304 PASS, 0 FAIL`, EXIT=0** (257→304 = +47: `sanitize_p` (0 hợp lệ) ·
`p_from_v` theo hằng mới · apply **ưu tiên `p` > `v`** · capture `slot.pressure`→`point.p`
+ `v` speed (dt=0→nil, prev không update khi filter, ngón không data) · round-trip
validate `p`+`v` · **LIVE thấy lực ngay (Q-B')** width đa dạng · 0 circle · cache.tapered ·
margin/reach conditional — không-data GIỐNG CŨ · smoothing carry/interp `p`).
Gate 6 verify `GATE_EXIT=0` (225+357) · baseline diff = **`input.lua` (core Q3 — CỐ Ý)**
+ file upstream đã biết (không lệch nào khác).
**APK `KhoSach-V3.3.8-pressure-20261117.apk`:** build `BUILD_EXIT=0`, `grep -c '^e: '` = 0 ·
sign **`CN=Kho Sach` `2ac4328f…`** · V-PACK: marker `V1.3.17-pressure-20261117` ·
`koreader.7z` chứa **cả 2 core file md5 khớp host** (`input.lua 783fa401…` ·
`input_android.lua a8a5b764…`) · deploy bundle 451 file **`BUNDLE_IDENTICAL_OK`** · 0 leak ·
**`version.txt` bump** để cửa `Assets.isNewBundle` trip (không bump → "Skip installation"
giữ core cũ = pressure chết — đọc `Assets.kt:112-137` trước khi cài).
**Máy Tab8C Q3 (2026-11-17 — TEST OK, chủ dự án xác nhận "đã test ok"):** cài APK
V3.3.8-pressure (`adb install -r` 8.8s) → bootstrap **`Found new package revision
…-2026-11-07-q3_android` → `update installed in2792ms`** (core mới vào filesDir — đã đọc
`Assets.kt:112` trước: không bump version → "Skip installation" giữ core cũ; bump phải
dùng GẤT NỐI vì regex `_([a-z][^_]*)` của `getCurrentPlatform`) · deploy bundle
`V1.3.14 → V1.3.17` (copied=450 skipped=1) · boot sạch `Patching failed=0`, 0 lỗi Lua ·
push plugin 4/4 md5 khớp. **Bằng chứng lực thật trong sidecar: 5.089 điểm mang `p`**
(sample `0.031→0.121→0.152…` — bút vừa chạm vừa nhấn, width=5) + **test tay: LIVE thấy
lực NGAY khi kéo · settle mượt khi nhấc · nét mảnh nhất vẫn thấy được → OK.**
Chi tiết: `ADB-TEST.md ## [V3.9]`.

## 9. Ranh giới đã biết (chưa làm — cần bằng chứng/duyệt riêng)

1. **EPUB/PRC (P2 theo plan gốc):** tọa độ reflow = identity theo trang hiện tại — đúng khi
   không zoom/scroll giữa chừng; chính sách *"thử theo trang cũ + CẢNH BÁO"* **chưa cài thông báo**.
2. **page_scroll (PDF cuộn):** transform theo `page_states` chạy được nhưng chưa test thật.
3. **KOpt crop/reflow** chưa có guard riêng.
4. **Xoay:** méo nhẹ trong tolerance (§4) — nếu cần chính xác hơn phải nâng cách làm (chưa duyệt).
5. **Vùng cấm mép phải (P2b mở rộng):** contact bắt đầu trong cụm 2 nút 56px + thanh
   cỡ ~244px (khi viết) bị chặn/action thay vì vẽ — dải cấm rộng hơn khi thanh hiện
   (đánh đổi UX lấy thanh cỡ ngay cạnh nút; chấp nhận).
6. ~~Ngòi tẩy `TOOL_ERASER` vẽ như bút~~ **P2b đã sửa: ngòi tẩy = xoá khi đang bật**
   (host verify pass; chờ test máy xác nhận).
7. **Cursor tẩy live** (vòng tròn theo đầu tay/bút): chưa làm — e-ink nhấp nháy;
   bản sau nếu chủ dự án muốn. Xoá từng phần nét / màu nét: chưa làm (schema giữ nguyên).

## 10. Quy tắc sửa đổi (bắt buộc)

1. Sửa ≥3 file → viết plan vào `/home/ad/.opencode/plan/` TRƯỚC, chờ duyệt.
2. Chạy **cả 3 gate** trước khi báo xong, dán output thật + exit code:
   verify prototype (117) · gate 6 verify dự án (pipefail) · baseline md5
   (`find koreader/frontend koreader/spec deploy -type f -print0 | sort -z | xargs -0 md5sum`
   so với `/tmp/opencode/baseline-viettrang-20261116.md5` — mọi lệch phải giải thích được).
3. Test máy: log + file làm bằng chứng (ảnh Tab8C stale — xem ADB-TEST V3.6);
   ghi kinh nghiệm mới vào `ADB-TEST.md` mục `## [V3.x]`.
4. Đổi hợp đồng UX (§2) → hỏi chủ dự án trước. Không đưa prototype vào APK khi chưa duyệt.
5. Cuối phiên: cập nhật `STATE.md` (header + nhật ký); file xuất backup
   `sftp:/home/admin/backup/koreader/`.
