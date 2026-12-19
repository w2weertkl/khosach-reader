# ĐẶC TẢ API Ô MÔ-ĐUN v1 (DACTAC-API-SLOT-V1)

> Ngày: 2026-12-04 · Bước 0 của `docs/reference/PLAN-QUAN-LY-SACH-20261202.md` (§ Nền tảng ô mô-đun).
> Phạm vi: tài liệu + khảo sát. KHÔNG sửa bundle/deploy, KHÔNG build APK, KHÔNG cài máy.
> Icon modern chốt làm chính 04/12: `proto-giaodien/icons-modern/` (144 PNG + `SHA256.txt`)
> + SFTP `giao dien/icons-modern-20261204/`.
> Wireframe chuẩn: `giao dien/wireframe-tab8c.png` (đã đo: đúng 1404×1872, gray8).

## 0. Số đo máy (mục 0)

`adb -s 9E0C3DC4 shell wm size / wm density` → **Physical size: 1404x1872, density 300**
(đo thật 04/12, máy đã cắm lại) — **khớp 100% wireframe** (đã xác minh decode PNG:
1404×1872 gray8). Mọi số §bố cục chốt trong PLAN-QUAN-LY-SACH giữ nguyên, không tỉ lệ lại.

## 1. Đã chốt — nhắc lại, không bàn lại

- Lõi cố định (lọc + lưới bìa) + **2 ô cùng 1 API**: ô lớn ~450×870 (mặc định Lịch),
  ô nhỏ ~450×300 (mặc định Sắp tới).
- Gói `panels/<id>/` = `manifest.lua` + `main.lua` + `assets/`.
- Vòng đời `init/paint/onTap/onTick/onHide`. Mọi lệnh mô-đun trong `pcall`;
  lỗi 3 lần liên tiếp → tự tắt mô-đun. Cấm chặn — mạng bất đồng bộ.
- UI: cấm animation, refresh từng phần, xám 3 mức `0x22/0x77/0xAA`, tap target ≥64px.

## 2. Đặc tả API v1

### a) Manifest (`panels/<id>/manifest.lua`, trả về 1 table)

| Key | Kiểu | Bắt buộc | Ghi chú |
|---|---|---|---|
| `id` | string `[a-z0-9-]{1,32}` | có | trùng tên thư mục; vd `lich` |
| `name` | string | có | tên hiển thị, vd `"Lịch"` |
| `version` | string `x.y` | có | vd `"1.0"` |
| `api` | integer | có | khóa `1` ở v1 (§f) |
| `slots` | array | có | con của `{"large","small"}`; vd `{"large"}` |
| `min_size` | `{w,h}` | không | px tối thiểu; màn hẹp không đủ → ô hiện nút "Đổi mô-đun" thay vì vỡ layout |
| `needs` | table bool | có | con của `{storage,network,pen,audio}`; thiếu key = false |
| `icon` | string | có | tên trong bộ modern (không đuôi, không cỡ), vd `"cal"`; nền tảng chọn cỡ gần nhất |

### b) Hợp đồng hàm (`main.lua` trả về table)

| Hàm | Bắt buộc | Ai gọi / khi nào | Tối đa |
|---|---|---|---|
| `init(ctx)` | có | nạp mô-đun / đổi mô-đun | 200ms (nặng → dời sang onTick đầu) |
| `paint(ctx, bb, x, y, w, h)` | có | khi ô dirty; chỉ vẽ trong rect được giao | 100ms |
| `onTap(ctx, x, y)` | có | chạm trong ô (tọa độ tương đối ô) | 100ms |
| `onTick(ctx, now)` | không | nhịp nền tảng (~1/phút + khi sự kiện) | 200ms |
| `onHide(ctx)` | không | ô bị thay / màn hình tắt | 100ms |
| `onEvent(ctx, name, data)` | không | sự kiện đã đăng ký (§c) | 100ms |

Quá thời gian → tính 1 lỗi (cộng dồn §e). Mọi lệnh bọc `pcall` phía nền tảng.

### c) `ctx` — những gì nền tảng trao cho mô-đun

- `ctx.slot` = `"large"|"small"`; `ctx.rect` = `{x,y,w,h}` (px thực sau layout thích ứng).
- `ctx.theme` = `{fg, mid, faint, line_solid=2, line_dotted="....",
  font="Be Vietnam Pro", font_mono=...}` — 3 mức xám **0x22/0x77/0xAA dạng
  `Color8`** (`QSL.color(n)`), vì `bb:paintRect` đời mới gọi `value:getColor8()`;
  truyền **số Lua** sẽ ném lỗi và bị `pcall` nuốt (bug ô trắng 04/12).
- `ctx.text(bb, x, y, text, opt)` → `(w, h)`: vẽ chữ trong rect. `opt = { size,
  face="cfont", color, bold, align="left"|"center"|"right", width }`; mô-đun
  KHÔNG tự `require` Font/TextWidget (nền tảng dùng TextWidget + cache face, trả
  kích thước để canh giữa). Thêm ở QSL7 cho Đồng hồ.
- `ctx.icon(name, size)` → đường dẫn PNG đã chọn cỡ gần nhất trong bộ modern
  (32/38/40/44 × {light, inv}); mô-đun KHÔNG tự ôm file icon.
- `ctx.store` — LuaSettings riêng `panels/<id>.lua` trong datadir (không đụng settings thật);
  `ctx.files(path)` — thư mục dữ liệu riêng `panels/<id>/`.
- `ctx.invalidate(rect)` — đánh dirty vùng rect; nền tảng **gom + giới hạn tần suất**
  (throttle ~250ms, gộp rect) rồi gọi `UIManager:setDirty(widget, "ui", region)` từng ô
  (cơ chế: `koreader/frontend/ui/uimanager.lua:659`).
- `ctx.defer(fn)` — việc nhẹ chạy sau vẽ (không blocking paint).
- Sự kiện: `date:selected`, `book:opened`, `filter:changed`. Mô-đun khai báo
  `events = {...}` trong manifest; nhận qua `onEvent`.
- Dịch vụ theo quyền (chỉ có khi `needs` khai báo): `ctx.net`, `ctx.pen`, `ctx.audio` (§d).
  `ctx.net.fetch_json(url, timeout, cb)` — chạy trong hàng `defer` (sau paint), timeout
  mặc định 4s; `cb(data)` khi OK, `cb(nil, lý_do)` khi lỗi. Mô-đun phải tự cache
  (vd Đồng hồ lưu `wx` 60') và hiện "—" khi lỗi — KHÔNG gọi mạng trong `paint`.
- Slot **co giãn theo chiều máy** (QSL7): `ctx.rect`/slot widget nhận `geo` động từ
  màn xem (dọc 450×870, ngang 540×~920); `QSL.build_slot(slot, id, geo)`.

### d) Dịch vụ pen / audio (tái dùng, bất đồng bộ)

- **Pen** (`needs.pen`): tái dùng `deploy/plugins/writenote.koplugin/strokes.lua`
  (lưu `strokes = {{color,width,points}...}`, sidecar JSON). Mô-đun KHÔNG tự khởi tạo
  canvas/engine; gọi `ctx.pen.capture(cb)` → nền tảng mở cơ chế vẽ sẵn có, trả nét qua
  callback + sidecar JSON trong `ctx.files`.
- **Audio** (`needs.audio`): tái dùng `deploy/plugins/voiceinput.koplugin/record.lua`
  (mic 16kHz mono PCM16 qua `AudioRecord`, JNI thuần) + `asr.lua` (sherpa-onnx offline,
  model 32MB ở `<datadir>/data/asr/`). Mô-đun gọi `ctx.audio.record(cb)` /
  `ctx.audio.transcribe(path, cb)`; nền tảng giữ trạng thái **"đang chuẩn bị"** vì
  engine tạo 5–7s block luồng chính — mô-đun chỉ hiện trạng thái, không tự init engine.

### e) Cô lập lỗi (nói thẳng giới hạn)

- Mọi lệnh mô-đun chạy trong `pcall`; lỗi → đếm; **3 lần liên tiếp → tự tắt**,
  ô hiện màn hình thay thế `"Mô-đun gặp lỗi"` + nút **Đổi mô-đun**.
- Mô-đun chỉ nhận bảng API giới hạn (`ctx` + whitelist hàm; xét `setfenv`/whitelist
  trong LuaJIT ở bước triển khai). **Ghi thẳng giới hạn: đây KHÔNG phải sandbox bảo
  mật thật** (Lua KOReader đơn luồng) — nguyên tắc "chỉ cài mô-đun bạn tin",
  ghi rõ trong tài liệu người dùng.

### f) Phiên bản

Khóa `api = 1` ở v1. Mô-đun khai `api` cao hơn nền tảng hỗ trợ → **từ chối nạp**,
thông báo rõ: `"Mô-đun <name> cần API v<n> (máy đang v1) — cập nhật app để dùng."`

### h) Ô bìa + gáy sách kiểu Newsstand (LÕI vẽ, không thuộc mô-đun slot)

> Nguồn: PLAN-QUAN-LY-SACH §8. Trạng thái: **ý tưởng + số DỰ KIẾN, CHƯA CHỐT** —
> số đo cuối cùng bàn sâu khi làm (spike ô bìa thật trên Tab8C đo tương phản),
> không khóa ở Bước 0.

- Gáy do **lõi** vẽ cho mọi ô bìa lưới (kể cả bìa giả MyFakeCover), mô-đun slot không vẽ gáy.
- Thứ tự vẽ BẮT BUỘC (bài học §9.1): nền → bìa → phản chiếu → gáy/chấm SAU CÙNG.
- Đề xuất (chưa chốt): phản chiếu = lật dọc nửa dưới bìa, xám ~30%, không blur thật
  (dither); gáy đặc = dải dọc trái rộng [3–4px] xám đậm [0x55] + [1px] sáng cạnh trong
  [0xDD]; biến thể xỏ kim = 1 cột chấm [2–3px], cách nhau [4–6px], cho phép 2 cột
  so le `"...." / ".___. "`.
- Điểm phải bàn khi làm: rộng gáy bao nhiêu px thì đọc được trên e-ink mà không nuốt
  bìa 240px; mức xám nào phân biệt được 3 lớp gáy/nền/chữ; mặc định gáy đặc hay xỏ kim;
  phản chiếu có áp bìa giả không; cao phản chiếu = ½ bìa có hợp bìa mosaic mọi tỉ lệ không.

### g) Phụ lục — 3 mô-đun thử (chỉ tài liệu, chưa code)

**1. `lich`** — `manifest{api=1, slots={"large"}, needs={storage=true}, icon="cal"}`.
Hàm: `init` (đọc store, đăng ký `date:selected`), `paint` (banner kỳ quan 450×190 +
lưới ngày ô 64×64, chấm ngày ≥64px), `onTap` (chọn ngày → phát `date:selected`),
`onEvent` (nhận `book:opened` để gợi ý?). Dữ liệu: `{ngày, hạn?, loại: chữ|nét|âm thanh,
nội dung/đường dẫn, đã xong}` trong store riêng.

**2. `bang-gia-ck`** — `manifest{api=1, slots={"large","small"},
needs={storage=true, network=true}, icon="chart"}`. Hàm đủ 5 + `onTick` (nhịp định kỳ,
dữ liệu GIẢ trước, làm tươi qua `ctx.invalidate` gom — không spam e-ink).

**3. `co-tuong`** — `manifest{api=1, slots={"large"},
needs={storage=true}, icon="knight"}`. Hàm đủ 5; `paint` vẽ tự do (quân/cờ),
`onTap` chọn/đi quân, `onTick` không dùng; `onHide` lưu ván vào store.

---

## §KHAOSAT-API-SLOT — kết luận 7 mục (3.1–3.7)

> Quy ước: ✅ LÀM ĐƯỢC · ⚠️ CÓ ĐIỀU KIỆN · ❓ CHƯA CHẮC. Bằng chứng = đường dẫn + dòng.

### 3.1 Chèn 2 ô vào bố cục (cột trái cạnh lưới mosaic) — ⚠️ CÓ ĐIỀU KIỆN

- Lưới bìa hiện tại: `koreader/plugins/coverbrowser.koplugin/mosaicmenu.lua`
  (`MosaicMenuItem:init` :304 · `update` :373 · `paintTo` :627 · `_recalculateDimen` :782 ·
  `_updateItemsBuildUI` :874); lớp cha `covermenu.lua:9`; `main.lua:685-688` bọc
  `FileChooser._updateItemsBuildUI` bằng MosaicMenu.
- Patch ép mosaic: `deploy/patches/2-03-v1-mosaic.lua` (ép `mosaic_image` qua
  `BookInfoManager`, không sửa FileManager).
- Container có sẵn: `koreader/frontend/ui/widget/container/` (`framecontainer.lua`,
  `centercontainer.lua`, `bottomcontainer.lua`…).
- **Ít xâm lấn nhất: dựng 1 màn layout mới** (cột trái = VerticalGroup các ô slot,
  cột phải = MosaicMenu hiện có bọc trong container) thay vì nhét ô vào FileManager.
  Rủi ro giữ nguyên từ đợt kệ sách (`HANDOVER-KE-SACH-20261130.md` §2–§3):
  bẫy `dimen=nil` (bìa lơ lửng — dò tới `FrameContainer` có `bordersize`), thứ tự patch
  natsort (§3.5), blit đúng thứ tự nền→bìa→overlay.

### 3.2 Làm tươi theo vùng riêng từng ô — ✅ LÀM ĐƯỢC

- `koreader/frontend/ui/uimanager.lua:659`
  `setDirty(widget, refreshtype, refreshregion, refreshdither)`; refreshtype có
  `"partial"/"ui"/"fast"/"a2"` (:222); tôn trọng gợi ý dither của widget dưới (:316–319);
  `_refresh` (:354).
- Mỗi ô là 1 widget riêng → `setDirty(slot_widget, "ui", rect)`. Nền tảng gom rect +
  throttle trong `ctx.invalidate` (không để mô-đun gọi UIManager trực tiếp).
- Giới hạn nói thẳng: ghost/độ tương phản chốt trên máy thật (§3b); giả lập chỉ chốt
  bố cục + tap-target.

### 3.3 ELITE sandbox + nhập mô-đun người dùng — ⚠️ CÓ ĐIỀU KIỆN

- ELITE đã chốt SAF thay All-files (`elite/KEHOACH-ELITE-20261201.md:63` quyết định #3;
  E5.3 copy-cache). Mô-đun người dùng (ngoài bundle) nạp từ sandbox/datadir qua
  SAF tree — cùng đường đã làm cho `ebooks`.
- Nhập = file `.zip` qua SAF → giải nén vào sandbox: **chưa có code unzip** trong
  bundle (cần thêm ở bước triển khai, dùng pure-Lua zip hoặc tiện ích sẵn).
- Android 11 + trình quản lý file truy cập `Android/data`: **bị chặn bởi scoped
  storage** — không đi đường đó; đi SAF tree grant như E5.3 (đã PASS A54).
- Điều kiện: xong unzip + UI "Nhập mô-đun"; Lịch-thử-API trong bundle thì không cần
  đường này.

### 3.4 Lịch trong bundle: marker nào bump — ✅ LÀM ĐƯỢC (quy trình có sẵn)

- Marker hiện tại: FULL `V1.3.86-s2s3r-20261204` · LITE `V2.0.61-lite-s2s3r-20261204` ·
  ELITE `V3.0.19-elite-20261204` (stage-apk.sh + STATE.md §1, đã xác minh qua check-docs); kiểm bởi `deploy/verify/verify-lite.lua`
  (đọc bundle đã stage) + `deploy/check-docs.sh` (§3 marker).
- Quy tắc AGENTS.md: file **chung** → bump marker **cả nhánh chứa nó** + sửa
  `verify-lite.lua` cùng lúc. Lịch-thử-API nằm trong bundle → coi như file chung,
  bump mọi nhánh chứa Lịch.
- **PHÂN BIỆT RÕ**: Lịch-thử-API **trong bundle** (bump marker, đi gate như code
  thường) vs mô-đun người dùng **ngoài bundle** (nạp từ sandbox, KHÔNG bump marker,
  KHÔNG qua stage-apk).

### 3.5 Tên + thứ tự patch nền tảng — ✅ LÀM ĐƯỢC

- Thứ tự patch = `natsort_cmp()` (`koreader/frontend/userpatch.lua:60-82`,
  alphanum human v4; `sort.natsort_cmp`, `table.sort(patches, …)` :82).
- Patch hiện có: `1-00…/1-01/1-02`, `2--…/2-00/2-02/2-03/2-06/2-new-…/2-percent/2-rounded…`,
  `20-faded…`. Đề xuất tên: **`2-10-qsl-panels.lua`** — sau mọi `2-0x`, trước `20-…`,
  không va chạm upvalue đã biết (`2-03` ép mosaic không bọc `update`; bẫy cũ là
  `2-rounded…` chạy trước `2-04` — HANDOVER §3.1).
- Rủi ro mất upvalue khi bọc `update()/paintTo()`: dò đệ quy ≤3 lớp như fix cũ (§3.1).

### 3.6 Chạy thử trên giả lập kodev — ⚠️ CÓ ĐIỀU KIỆN (lệnh sẵn, chưa build/chạy)

- `koreader/kodev` có sẵn; `kodev-run` hỗ trợ `-W/-H` cỡ màn hình
  (`kodev:416+`, mặc định 540×720). Chưa có build emulator trong repo
  (`koreader/koreader-emulator` vắng) → cần `EMULATE_READER=1 make` trước (toolchain
  nặng, chưa chạy ở bước 0).
- Lệnh mẫu cho ma trận §3b (chạy từ `koreader/`):
  `./kodev run -W 1536 -H 1856` · `./kodev run -W 1404 -H 1872` ·
  `./kodev run -W 1080 -H 2340` · `./kodev run -W 1872 -H 1404`
  (cửa sổ SDL lớn — scale 0.5 nếu màn host nhỏ; DPI giữ 160 mặc định).
- Đường lui khi hot-swap không ổn: koplugin + restart (ghi trong PLAN § Nền tảng).

### 3.7 Công cụ kiểm mô-đun — ✅ LÀM ĐƯỢC

- Tiền lệ: `deploy/tools/check_sprite.py` (validator sprite đợt kệ sách,
  HANDOVER §3.3) + `deploy/verify/verify-lite.lua` (pattern check host bằng lua5.1).
- Đề xuất: **`deploy/tools/check_panel.py`** (Python stdlib, chạy host):
  manifest đủ key + `api` số nguyên + `slots ⊆ {large,small}` + `icon` tồn tại trong
  `proto-giaodien/icons-modern/`; `main.lua` có đủ hàm bắt buộc, cấm global mới/
  `io.popen|os.execute|loadstring|require` ngoài whitelist (lỗi ghi rõ dòng);
  asset PNG gray-8bit, mỗi cạnh ≤ min(slot tương ứng). Ngôn ngữ: Python (khớp
  check_sprite.py, host không có Lua deps).

---

## §3b Ma trận 4 tỉ lệ + overlay-diff mẫu (Tab8C)

| # | Nhóm tỉ lệ | Đại diện W×H | Ví dụ máy | Kodev lệnh (`-W/-H`) |
|---|---|---|---|---|
| 1 | Cận vuông ~5:6 | 1536×1856 | Fold mở trong | `-W 1536 -H 1856` |
| 2 | Chữ nhật đứng 3:4 ★ | 1404×1872 | Tab8C, Boox Note X2 | `-W 1404 -H 1872` |
| 3 | Chữ nhật dài ~19.5:9 | 1080×2340 | A54 | `-W 1080 -H 2340` |
| 4 | Ngang wide 4:3 | 1872×1404 | Bigme B751 | `-W 1872 -H 1404` |

★ Tab8C là chuẩn vàng (đối chiếu wireframe). Giới hạn nói thẳng: giả lập chỉ chốt
bố cục + tap-target; tương phản/ghost chốt trên máy thật.

**Overlay-diff mẫu lần 1** (`docs/reference/overlay-slot-tab8c-mau1.png`):
wireframe decode (gray8, đúng 1404×1872) + guides spec đảo pixel (đường dọc
x=40/490/515/540/1364 + khung cột trái & vùng sách). Chưa có screenshot giả lập
(chưa build emulator — §3.6) nên đây là overlay **spec-trên-wireframe**, chưa phải
diff giả-lập-vs-wireframe thật.

| Điểm đo (y=100–1800) | Spec | Đo được | Lệch | Kết luận (>2px = fail) |
|---|---|---|---|---|
| Lề trái cột | 40 | 40 | 0px | PASS |
| Đường chấm ngăn | 515 | 515–517 (chấm 2px) | ≤2px | PASS (sát ngưỡng) |
| Mép trái vùng sách | 540 | 539–541 | ≤1px | PASS |
| Mép phải vùng sách | 1364 | 1364 | 0px | PASS |

Script đo (stdlib-only): `/tmp/opencode/overlay_mau1.py` (không đưa vào repo).

## Gate bước 0

- `bash deploy/verify.sh --quick` → exit 0.
- `bash deploy/check-docs.sh` → `CHECK_DOCS_OK`.
- sha256 file mới (§4).
- 1 dòng nhật ký STATE + DỪNG (không làm bước 1).
