# FIX TỔNG THỂ — tích luỹ lỗi + fix trước khi build (2026-12-19 →)

> **Nguyên tắc làm việc** (Admin chốt19/12): gom **TẤT CẢ** lỗi còn tồn → chẩn đoán từng lỗi có
> bằng chứng (log/pixel/số thật, không suy đoán) → sửa toàn bộ → **verify --full + build MỘT lần**
> cuối cùng. Vướng ràng buộc kỹ thuật → hỏi chuyên gia trước khi build (luật standing).
> Máy test: **Tab8C (USB)** · Xiaomi Note11 (`192.168.1.59:37481`, đang vướng `USER_RESTRICTED`
> chờ bật "Cài đặt qua USB") · Lenovo (wireless, port đổi từng lần).
> Mẹo kỹ thuật đã có: screenshot qua `/sdcard` rồi pull (`exec-out` bị prefix "capture from screenshot!"
> trên BOOX) · vòng log Tab8C đang chạy → `/tmp/opencode/logs/tab8c-20261219.log`.

---

## FIX-01 — Sọc dọc giữa màn hình ở chế độ Danh sách / sau khi chuyển chế độ

**Trạng thái**: ✅ TEST MÁY PASS 19/12 (Admin test Tab8C + log `NS ext SKIP list-mode dw=1404`, hết sọc) · build fix20261219
**Máy repro**: Tab8C — màn hình chính QSL → chuyển chế độ (lưới / danh sách) → sọc dọc gần giữa.

### Dữ kiện (bằng chứng thật —3 nguồn khớp nhau)

1. **Pixel** (`tab8c-socdoc2.png`1404×1872, chụp19/12): sọc **x=649–656** (46% ngang), **y157–1848**
   (gần trọn chiều cao) · màu **xám `0x88` + chấm đen**, pattern nét đứt (174 đoạn).
2. **Log máy**: `qsl-view: NS spine ox=649,1608 sw=8 h=156 (fallback QSL9f)` · `NS wrap item` ·
   `NS find visited=213 books=8` (8 = đúng số dòng sách trong ảnh).
3. **Đối chiếu code** (`deploy/patches/2-11-qsl-view.lua`) — khớp TỪNG SỐ:
   ```
   dòng list: dw≈1356 dh=156 → item[1][1][1] (khung bìa stock) KHÔNG có (chỉ đúng mosaic)
   → fallback QSL9f (dòng ~503-511): ow=105 oh=156
     ox = dm.x(24) + floor((1356−105)/2) = 649      ✓ khớp log/pixel
     sw = floor(105/12) = 8                          ✓
     scx (chấm xỏ kim) = 649+8−2 = 655, step6, Ø3 ĐEN ✓
   → dimRect band (mờ→xám0x88 khi flatten) + chấm đen mỗi dòng → nối thành sọc dọc
   ```

### Nguyên nhân

`ns_spike_extras` (tính năng **gáy xỏ kim QSL20** — chỉ dành cho **bìa trong lưới/QSL**) chỉ chặn
`dw,dh ≥100` → **dòng list (1356×156) cũng lọt** → fallback "tính bìa ảo căn giữa dòng" → vẽ
band+chấm **giả** ở giữa màn cho MỖI dòng. Lưới có khung bìa thật (`item[1][1][1]`) thì đúng;
**list / trạng thái sau chuyển chế độ là hỏng**.

### Fix đề xuất (2 gate, trước khối fallback QSL9f trong `ns_spike_extras`)

```lua
-- Gate1: list mode → bỏ (gáy = tính năng bìa lưới; dòng list không có bìa thật)
if (QSLView.view_mode or "qsl") == "list" then return end
-- Gate2: hình dạng "dòng" (rộng ≥2× cao) → không phải ô bìa → bỏ (phòng các mode khác)
if dw >= dh * 2 then return end
```

- QSL/lưới giữ nguyên (ô bìa `dw<2×dh` → fallback vẫn vẽ khi thiếu khung) · không đụng đường
  khung thật (fx path) · không đụng code khác.
- **Không sửa gì trước** — chờ gom fix → lúc build: bump marker3 nhánh + verify-lite ×3 +
  `verify --full` + build3/3 + cài Tab8C + **test chuyển qsl↔lưới↔danh sách** + chụp màn hình
  dò lại pixel **x649–656 phải trắng** (kèm kiểm qsl divider x465 vẫn hiện — không regression).

### Bài học kinh nghiệm (ghi cho fix sau)
- `exec-out screencap -p` trên BOOX bị prefix chữ → dùng `shell screencap /sdcard` + pull.
- Read tool thỉnh thoảng trả nhầm ảnh (cache) → **verify bằng pixel/python** là nguồn chắc nhất.
- Log QSL (`NS spine`, `qsl-dot diag`) là bằng chứng số hạng nhất — chụp logcat ngay khi repro.

---

## FIX-02 — Mất mục "✒ Chức năng bút" trong tab ▶ ở THƯ VIỆN (trong sách vẫn có)

**Trạng thái**: ✅ TEST MÁY PASS 19/12 (Admin test Tab8C: tab ▶ thư viện có "Chức năng bút") · build fix20261219
**Máy repro**: Tab8C — thư viện → bấm tab ▶ (Chức năng) → không thấy mục bút · vào sách → thấy.

### Dữ kiện (bằng chứng code —3 chỗ)

1. **Plugin đăng ký VÔ điều kiện** — `proto-viettrang/viettrang.koplugin/main.lua:548-552`:
   ```lua
   menu_items.viettrang_quick = {
       text = _("Chức năng bút"),
       sorting_hint = "vlcplayer",        -- → tab ▶
       sub_item_table = build_pen_menu(self),
   }
   ```
   + comment dòng466: *"nhánh 'Chức năng bút' — **luôn có** — kể cả khi nút bị ẩn"* → plugin KHÔNG gate.
2. **Reader order CÓ** — `deploy/settings/reader_menu_order.lua:22`: `"viettrang_quick"` (sau `tts_main`) → trong sách hiện ✓.
3. **Filemanager order THIẾU** — `deploy/settings/filemanager_menu_order.lua:40-55`, tab `vlcplayer`
   liệt kê `live/pick/stream · ambient_main · ambient_timer · tts_main · syncbox · qsl_them · ---- · help`
   — **không có `viettrang_quick`** → MenuSorter ẩn khỏi thư viện = **NGUYÊN NHÂN**.

### An toàn khi bấm ở thư viện (đã kiểm — KHÔNG crash)

- `toggle_writing` (`main.lua:235`): fail → `logger.warn` + return → im lặng, không lỗi.
- `undo_last` (`:427`) / `clear_page` (`:446`): `_current_page()` nil → **toast "Không xác định được trang hiện tại."** → notify nhẹ, đúng tinh thần "thấy nhưng không dùng được".

### Fix đề xuất — 1 dòng (đã duyệt)

```lua
-- deploy/settings/filemanager_menu_order.lua, tab vlcplayer — thêm SAU "tts_main":
        "viettrang_quick",  -- ✒ Chức năng bút (FIX-02: giống reader, thấy ở thư viện)
```
- Vị trí **trùng reader order** (sau TTS → trước SYNC) → đồng nhất2 ngữ cảnh.
- File trong **bundle** → build phải **bump marker 3 nhánh + verify-lite ×3** (ghi nhớ cho build tổng thể).

### Gate test khi build

1. Thư viện → tab ▶ → **hiện "✒ Chức năng bút"** · bấm3 mục con → không crash (toggle im lặng, undo/clear toast).
2. Trong sách → tab ▶ → **vẫn có** (không regression) · reader order không đổi.
3. `verify --full` exit 0 (đã grep: không có test hardcode FM tab này).

---

## FIX-03 — Đọc cụm ngoại ngữ khi chạm (AI Học Anh/Trung) + nạp Piper en/zh cho Elite

**Trạng thái**: ✅ TEST MÁY EN PASS 19/12 (chạm cụm đọc ok) · ✅ FIX03tune đã code+build+install Tab8C (giữ vị trí cuộn sau đọc: `virtual_line_num` thay `getCurrentRatio` không tồn tại; warmup Piper lúc mở cửa sổ) · ⏳ chờ Admin test lại vị trí + tốc độ chạm đầu
**Nguồn**: kế hoạch cũ `docs/reference/PLAN-STUDY-TAP-PHRASE-20261202.md` (02/12, CHƯA CODE,3 câu chờ chốt)
+ khảo sát lại19/12. Scope: cửa sổ kết quả **AI: Học tiếng Anh/Trung** (patch `patches-elite/2-07` = elite-only).

###4 quyết định đã chốt (Admin19/12)

1. **Phạm vi gạch chân**: **mọi cụm EN/ZH trong cả4 mục** (+ bản dịch nếu AI trả về) — không chỉ mục2.
2. **Chạm → đọc**: **chỉ cụm ngoại ngữ** bằng giọng `en`/`zh` (không đọc nghĩa Việt).
3. **Underline**: **liền, đen1px**, cách baseline1–2px (dễ thấy e-ink, dễ vẽ).
4. **Giọng Elite**: **THÊM Piper `en` + `zh` vào bundle Elite** (+138MB → APK ~290MB) — offline
   chắc chắn mọi máy, không phụ thuộc Google TTS.

### Dữ kiện khảo sát19/12 (khớp kế hoạch cũ)

- Hiện trạng: prompt `ai_prompts.lua:71 study` (text thuần, không marker) · `ai_window` =
  `ScrollTextWidget` (chỉ cuộn, **không underline/tap inline**) · `AIActions.readAloud(ui,text,lang)`
  đã sẵn (`ai_actions.lua:258`) · nút ▶ Đọc hiện đọc **cả bài**.
- **Elite thiếu Piper en/zh — ĐÚNG lo ngại Admin**: `stage-apk.sh:270-277` `CUT=1` (LITE+ELITE) bỏ
  `en`(75MB)+`zh`(63MB) → `try_piper` fail `missing_model` → fallback `try_system` (Android TTS,
  phụ thuộc máy; thiếu giọng → `lang_missing_data`). espeak-ng-data chỉ là phonemizer, KHÔNG phải backend đọc.
- Fallback đã kiểm: `tts_piper.lua:174-197` (`missing_model`/`missing_espeak_data`) ·
  `main.lua:481-500` (`try_system` từ chối rõ `lang_missing_data/lang_unsupported`).

### Phạm vi code (P0–P4 theo plan02/12,_adjust theo4 quyết định)

- P0 spike `TextBoxWidget:getCharPosAtXY` + vẽ underline đè (1 màn test) · P1 marker prompt
  (`⟦EN|…⟧`/`⟦ZH|…⟧`) + parser (test10 đoạn EN/ZH, parse100%) · P2 widget `PhraseTapTextWidget`
  (underline + tap → phrase + giữ scroll ratio khi `reinit`) · P3 nối `readAloud(text, lang)` per-phrase
  + **bundle Elite**: tách `CUT` trong `stage-apk.sh` — **LITE giữ cut**, **ELITE copy thêm `data/tts/en`
  + `data/tts/zh`** (cp -r cả thư mục — zh có `lexicon.txt/*.fst`; CREDITS đã có en CC BY4.0/zh CC0 ✓) ·
  **grep verify-lite có assert "en/zh VẮNG" không** (bẫy kiểu J52) · P4 gate máy.
- Files đụng: `my_ai/{ai_prompts,ai_window,ai_actions}.lua` + `patches-elite/2-07` + `stage-apk.sh`
  → **bump marker3 nhánh + verify-lite ×3** (đã là quy tắc build tổng thể).

### Gate FIX-03

- Host: parser10/10 · stub `readAloud` nhận đúng `lang` · widget không crash text rỗng/marker sai ·
  `verify --full` exit0.
- Máy: tap20 cụm EN/ZH → **logcat `kind=piper lang=en/zh`** (KHÔNG rơi `missing_model`) · miss-rate tap ·
  cuộn/xoay không lệch gạch chân · regression `▶ Đọc` cả bài + Ghi chú · `Patching failed=0` ·
  APK elite ghi rõ ~290MB.

### Rủi ro (từ plan cũ, giữ nguyên)

AI trượt marker → fallback text thuần + retry prompt · tọa độ underline lệch khi cuộn/font đổi (P0 đo
trước) · tap cụm1–2 từ trên e-ink khó trúng → miss = bỏ qua, không crash.

---

## FIX-04 — Nút xoay4 chiều ở trang chủ vỡ nét (QSL18)

**Trạng thái**: ✅ TEST MÁY PASS 19/12 (Admin test Tab8C — anh xác nhận 3 fix pass gồm nút xoay) · build fix20261219
**Máy repro**: Tab8C trang chủ → nút nổi góc dưới-phải46px (`QSL18`).

### Nguyên nhân (code thật — `2-11-qsl-view.lua:574-613` `paint_rot_button`)

- Vòng cung = **chấm Ø4 đặt15°/bước, bán kính chỉ13px** (46/2−10) → ~21 chấm thô, khoảng cách không
  đều → **răng cưa/vỡ nét** ✓ khớp phản ánh.
- Viền =4 `paintRect`3px **vuông sắc** · mũi tên =2 `paintRect` thô (8×4+4×10) lệch kiểu ·
  toàn bộ `floor(rad·cos)` không antialias → khối trên e-ink.

### Phương án đã chốt — SVG icon mới qua pipeline sẵn + giữ khung bo góc

1. **Thiết kế `deploy/icons/rotate.svg`** (viewBox46): viền **bo góc** (radius≈10, stroke≈2.5–3,
   `#222222` — trùng palette0x22 hiện dùng) · **vòng cung đặc ~300°** (stroke≈3.5, rad≈15 — to hơn
   hiện tại) + **mũi tên tam giác chuẩn** đầu cung · đơn sắc đen trên trắng (e-ink friendly, không gradient).
2. **Nối code**: dùng `svg_widget()` — **tiền lệ production** `2--rounded-covers.lua:26` (đang bo góc
   bìa) → thay khối primitives trong `paint_rot_button` bằng blit SVG · **fallback**: SVG thiếu/lỗi →
   giữ nguyên vẽ primitives cũ (pcall, không crash — quy tắc sắt patch).
3. `deploy/icons/` đã được `stage-apk.sh:290` copy cả thư mục → tự vào bundle · file mới → **marker
   đã nằm trong plan build tổng thể** · hit-test `rot_button_hit` **không đổi** (chỉ đổi cách vẽ) ·
   giữ `ROT_EDGE=8/ROT_LIFT=60` (không đè bìa/">").

### Gate FIX-04

- Host: `QSL_VERIFY` (236 case) exit0 · test load SVG + **thiếu file → fallback primitives không crash**.
- Máy: screenshot góc dưới-phải → **vòng cung đặc mịn, hết chấm thô** (so pixel trước/sau) · bấm xoay
  0→1→2→3→0 vẫn broadcast `SetRotationMode` ✓ ·4 chiều đúng góc.
- `verify --full` exit0 · `Patching failed=0`.

---

## FIX-05 — *(đang chờ Admin báo lỗi)*

## FIX-06 — *(…)*
