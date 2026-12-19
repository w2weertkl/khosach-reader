# HANDOVER — VIẾT TRÊN TRANG (viettrang): "LÀM MỀM NÉT CỌ VẼ" (P3 làm đẹp)

> 2026-11-16 · Bàn giao khi **dừng phiên P2c** để sang đợt làm đẹp nét vẽ.
> Đọc kèm (bắt buộc): `TIETHUAT-VIET-TREN-TRANG-20261116.md` (rev.3 — CHUẨN, §10 quy
> tắc sửa đổi) · `ADB-TEST.md` mục `## [V3.6]`, `## [V3.7]` · plan
> `/home/ad/.opencode/plan/koreader-viettrang-p2b-thanh-co-net-xoa.md` (P2b + AMENDMENT
> + §8 P2c) · `STATE.md` header (27). Không code gì trước khi viết plan P3 vào
> `/home/ad/.opencode/plan/` và được duyệt (TIETHUAT §10.1 — sửa ≥3 file).

## 0. TẠM DỪNG — việc CHƯA xong của phiên trước (làm NGAY khi quay lại)

1. **P2c (chip thu gọn + bỏ toast) đã push + boot SẠCH nhưng CHƯA test tay** — chủ dự
   án dừng trước khi báo kết quả. Test 6 mục (bản đầy đủ ở STATE header (27)):
   bật bút → 5 ô → bấm ô → **thu 1 chip** → bấm chip → **mở 5 ô** · tẩy: 5 vòng tròn →
   chọn → chip vòng · **không còn toast chữ hướng dẫn** khi đổi cỡ/chuyển mode · tắt
   bút → bật lại → thanh mở 5 ô · vẽ/xoá/undo regression. Ghi nhận vào ADB-TEST `## [V3.7]`.
   - Push P2c = 4 file (`mode/viewlayer/inputadapter/main.lua`) md5 4/4 khớp; PID sau
     restart = 6521; sách `fixture-p1.pdf` trang 6; **setting máy: width=7, radius=15**
     (từ smoke test P2b — người dùng thấy lệch thì chỉnh qua menu).
   - Rollback nếu P2c lỗi: 6 file `.bak-20261116` nằm NGAY trong
     `/sdcard/koreader/plugins/viettrang.koplugin/` (pluginloader chỉ đọc `*.koplugin/`
     → `.bak` vô hại) — copy đè lại + restart.
2. **Log:** keep.log đang chạy nền (`-r 2048 -n 3`); **xoay rất nhanh khi test vẽ** —
   grep NGAY sau mỗi lượt, đừng để 1 phút (đã mất log 1 lần — ADB-TEST V3.7 mục 5).
3. Device: Tab8C `9E0C3DC4` **USB only** (không wireless debug). ADB từng mất giữa phiên
   → `adb kill-server/start-server` không cứu → chờ cắm lại cáp (V3.7 mục 4).

## 1. MỤC TIÊU ĐỢT MỚI (nguyên văn chủ dự án)

> *"cần làm mềm nét cọ vẽ để nó uyển chuyển và đẹp hơn khi viết tay và bút"*

"Làm mềm" có thể gồm 4 lớp (hỏi chủ dự án chốt phạm vi trước khi plan — đây là
**hợp đồng UX mới → phải duyệt**, TIETHUAT §10.4):

| # | Lớp | Mô tả | Phụ thuộc |
|---|---|---|---|
| Q1 | **Làm mượt ĐƯỜNG** (bớt răng cưa, rung tay) | lọc jitter + uốn cong mượt (spline) — nét "uyển chuyển" | thuần Lua, host test được |
| Q2 | **Bo tròn góc/capped** (mũi vuông → tròn) | góc gấp và 2 đầu nét tròn thay vì vuông vức | thuần (đã có `circle_points`) |
| Q3 | **Độ dày biến thiên (feel cọ)** | đầu nét mảnh → giữa nét đậm (taper) theo **áp lực bút** hoặc **tốc độ** | pressure = CHƯA rõ có data (§3) · tốc độ cần timestamp trong route |
| Q4 | **Anti-alias xám** | viền mượt bằng xám (e-ink Tab8C có xám) | rủi ro dither/refresh e-ink — Khuyến nghị hoãn |

**Khuyến nghị mặc định (nếu chủ dự án nói "tùy em"):** làm Q1+Q2 (render-time, không
đụng dữ liệu) → đo trên máy → Q3 theo pressure nếu có data, không thì speed-taper →
Q4 hoãn.

## 2. HIỆN TRẠNG CODE — vẽ nét đang chạy như thế nào (đ facts, đọc code 2026-11-16)

**Sampling (lưu):** `pagestore.lua` route `"move"` — thêm điểm khi
`dist(điểm_trước, điểm_mới) ≥ min_point_dist=2` (LIMITS), **không có max gap, không
lọc jitter, không lưu thời gian/áp lực** → tọa độ thô touchscreen nguyên xi vào JSON.
≤5000 điểm/nét, ≤500 nét/trang.

**Rendering (hiện):** `viewlayer.lua`
- `stroke_points_screen(view,page,stroke)` → transform từng điểm sang tọa độ màn
  (`pageToScreenTransform`; **điểm ngoài khung trả nil → bị bỏ** — "đứt ở mép" chủ đích).
- `draw_segments(bb, pts, w, color)` (`viewlayer.lua` ~DÒNG 150) — giữa 2 điểm nối
  bằng **bước interpolation `steps = max(|dx|,|dy|)` rồi stamp ô vuông `w×w`**
  (`paintRect(x-half, y-half, w, w)`) → **width đồng nhất, KHÓP VUÔNG, 2 ĐẦU VUÔNG**.
  Đây chính là thứ cần "làm mềm".
- Độ dày: `w = stroke.width × zoom` (state.zoom; reflow=1) — width per-stroke (đơn vị trang).
- **Nét ĐANG VẼ** vẽ live từ `adapter:active_strokes()` (raw route) → commit xong
  pixel phải Y HỆT (hợp đồng §2/§4 TIETHUAT: "nét thấy ngay khi kéo; commit xong pixel
  y hệt → không nhấp nháy") — **bất kỳ smoothing nào PHẢI cho live == committed.**
- Repaint vùng bẩn: bbox điểm ± (width/2+2) tọa độ TRANG → transform → `setDirty partial`
  (rect **w,h ≥ 1** — bẫy rect0×0 §4).

**writenote (plugin kinh doanh riêng):** `deploy/plugins/writenote.koplugin/canvas.lua:252,265`
— **cùng kỹ thuật ô vuông** → cũng chưa mượt. Nếu làm lib smoothing **thuần**, sau này
dùng chung được (ngoại lệ — không tự ý sửa writenote, cần plan riêng).

## 3. ĐIỀU TRA ĐÃ LÀM (đừng điều tra lại)

1. **KOReader core KHÔNG có sẵn spline/smoothing:** grep `spline|catmull|smoothPath|
   simplif` trên `koreader/frontend` = 0 thư viện nào (chỉ comment "simplified") →
   **tự viết, đặt trong plugin, thuần Lua host-test được.**
2. **Áp lực bút trên Android/BOOX = CHƯA XÁC ĐỊNH (phải kiểm máy trước):**
   - `platform/android/luajit-launcher/assets/android.lua` có hằng
     `AMOTION_EVENT_TOOL_TYPE_STYLUS=2/ERASER=4` (dòng 191-195) +
     `AINPUT_MOTION_RANGE_TOUCH_MAJOR=4` (dòng 228) — **KHÔNG có AXIS_/pressure** ở tầng Lua.
   - `frontend/device/input.lua` có parse `ABS_PRESSURE` (dòng 1396) + `pressure_event`
     (dòng 115, default nil) nhưng đường Android đi qua MotionEvent → **chưa thấy pressure
     được đưa vào slot.** `slot.tool` thì CÓ (đã chứng minh — P2b/P2c dùng thật).
   - **Cách kiểm nhanh trên máy (làm trước khi thiết kế Q3):** bật log verbose, bút stylus
     vẽ, grep log dòng `tool=` (input.lua:510 in `slot` khi stylus) — xem có field
     `pressure`/`touch_major` không; hoặc thêm log tạm 1 dòng trong adapter (host không
     thấy, phải máy) → **có data → Q3 pressure; không → Q3 speed-taper hoặc bỏ Q3.**
   - Đưa pressure qua (nếu thiếu) = sửa tầng input Android (có thể phải build lại APK) —
     **ranh giới "không sửa core" cần chủ dự án duyệt riêng.**
3. **Tốc độ (speed-taper) cần thời gian:** route hiện KHÔNG lưu timestamp — nếu chọn
   speed thì phải thêm `t` vào ev khi route (pagestore — schema: thêm field optional
   vẫn validate được vì validate không reject field lạ? **KIỂM TRA:** `validate` chỉ
   check `points` — field khác trong stroke bị bỏ khi serialize (`serialize` chỉ copy
   id/page/color/width/points → **timestamp sẽ MẤT khi lưu** nếu không sửa serialize).
   → Quyết định: timestamp chỉ dùng runtime (live taper) hay lưu cả (taper ổn định sau
   reopen)? Lưu = sửa serialize + fromTable + verify round-trip (schema version giữ 1
   vì validate không strict — nhưng PHẢI ghi nhận trong TIETHUAT §6).

> **BỔ SUNG 2026-11-16 (phiên P3 — khảo sát sơ bộ pressure ĐÃ XONG phần code):**
> chi tiết trong plan **`/home/ad/.opencode/plan/koreader-viettrang-p3-mem-net-co.md` §1**.
> Tóm tắt: ① chỗ gãy = `koreader/base/ffi/input_android.lua` (bridge MotionEvent→EV_ABS
> chỉ phát X/Y/TOOL_TYPE, **vứt pressure**); ② `AMotionEvent_getPressure/getTouchMajor`
> **đã có sẵn trong ffi cdef** (android.lua:628–659) → đọc được từ Lua, không cần C/Kotlin;
> ③ `input.lua` không cất pressure vào slot (pressure_event chỉ để drop hover) → Q3 cần
> 2 sửa core nhỏ + build APK (duyệt riêng); ④ **đính chính mục 3.2 ở trên:** grep log
> `tool=` sẽ không bao giờ thấy pressure (dòng log không in field đó) — probe đúng cách =
> user-patch TẠM bọc `android.lib.AMotionEvent_getPointerId` (file
> `proto-viettrang/probe-pressure.lua` đã viết sẵn, syntax OK) + `getevent -lp`;
> ⑤ `slot.timev` ĐÃ CÓ mỗi frame SYN (input.lua:1098) → speed-taper không cần core.
> **ADB phiên đó trống → chưa đo máy; probe chờ cắm cáp.**

## 4. HƯỚNG THIẾT KẾ ĐỀ XUẤT (bản nháp — biến thành plan P3 chính thức rồi duyệt)

**Ưu tiên: smoothing TẠI THỜI VẼ (render-time), KHÔNG đổi dữ liệu:**
- Module thuần MỚI `smoothing.lua` (hoặc statics mới trong viewlayer — tách module cho
  sạch, host test độc lập): `rdp(points, epsilon)` (Ramer-Douglas-Peucker, ε≈1–2 đơn vị
  trang — bỏ jitter/điểm thừa) + `catmull_rom(points, subdivisions)` hoặc `midpoint_smooth`
  (uốn cong qua midpoint — rẻ hơn) + `round_caps` (2 đầu nét = `circle_points` bán
  kính w/2; góc gấp: stamp tròn ở đỉnh OR midpoint smoothing đã bo góc).
- **Áp DỤNG 1 LẦN cho CẢ `active_strokes` (live) lẫn nét đã commit** — cùng input →
  cùng output → **giữ nguyên hợp đồng "live == committed pixel"** + **nét CŨ (file P1
  đã lưu) tự động đẹp theo** (không migration, không đổi schema, không đổi file).
- Vẽ: thay `draw_segments` bằng bản đã smooth (giữ `draw_segments` làm rasterizer bên
  trong — nó đã làm tốt việc stamp theo bước).
- Dirty rect: bbox của **control points** (Catmull-Rom nằm trong lồi các điểm gốc →
  bbox gốc + margin width/2+2 vẫn phủ; RDP chỉ BỎ điểm → bbox co lại — an toàn).
  **Bẫy:** smoothing phải tính TRƯỚC khi bỏ điểm ngoài khung (điểm điều khiển ngoài
  khung cần cho đoạn lọt vào khung — nếu cắt trước, cong mép sẽ sai; chấp nhận "đứt ở
  mép" như hiện tại thì vẫn OK nhưng ghi rõ).
- **Đo hiệu năng:** nét 5000 điểm × subdivision(8) = 40k stamp/paintRect mỗi repaint
  vùng nhìn thấy → **PHẢI đo fps vẽ thật trên Tab8C**; nếu chậm: giới hạn subdivision
  theo zoom/độ dài đoạn, hoặc RDP trước (giảm điểm mạnh), hoặc vẽ live ít mượt hơn
  (live = midpoint 1 pass, commit = full) — **NHƯNG live ≠ committed = vi phạm hợp đồng**
  → nếu chọn phương án này phải xin duyệt đổi §2/§4.
- E-ink: giữ đen/trắng trước; xám AA (Q4) chỉ thử ở mức `COLOR_GRAY` 1-2 nấc, xem
  refresh có nhấp nháy/dither không trên máy thật.

**Không đụng:** mode.lua (không đổi UX), inputadapter (trừ khi thêm timestamp/pressure),
core KOReader, schema (trừ khi lưu timestamp — xem mục 3.3), pagestore LIMITS.

## 5. BẪY ĐÃ BIẾT — chớ vi phạm (từ TIETHUAT + AGENTS + 2 phiên P2b/P2c)

- Lua: pattern **không có `|`** · `_()` gettext **phải** `local _ = require("gettext")`,
  vòng for viết `_i` (không shadow `_`) · `lfs.dir` trả 2 giá trị · font face đúng sizemap.
- Rect dirty **w,h ≥ 1** + `Geom` đủ w/h khi transform (rect0×0 → `notIntersectWith`
  trả true → `pageToScreen` nil → mất repaint).
- Xoay: transform floor (`+0.001`) — méo nhẹ đã được chủ dự án **nghiệm thu trong
  tolerance**; smoothing ĐỪNG làm méo nặng thêm (so sánh ảnh xoay trước/sau).
- Live == committed (hợp đồng) — test host PHẢI assert điểm render live y hệt commit.
- `stroke_points_screen` hiện DROP điểm ngoài khung — nếu smooth trước/drop sau thì
  phải test đoạn vượt mép (2 test: điểm điều khiển ngoài khung + trong khung).
- **3 gate bắt buộc trước khi báo xong** (output thật + exit): prototype verify ·
  6 verify dự án pipefail · baseline md5 968/968 (file lệch duy nhất đã biết =
  `font-test-sample-default.template` upstream).
- Push chỉ để TEST; bản xuất APK = M4 (stage→build→sign→V-PACK) **chờ duyệt riêng**.
- Log chỉ mã/đếm — KHÔNG log tọa độ/nội dung (verify bắt pattern).
- Notification KOReader **xếp chồng** (root cause lỗi P2b) — không thêm toast cho việc
  lặp (đổi cỡ/mode đã bỏ toast ở P2c — đừng hồi phục).

## 6. LỆNH VERIFY (copy-paste — host, không cần máy)

```bash
# Gate prototype (kỳ vọng: V-PROTOTYPE: NNN PASS, 0 FAIL / PROTOTYPE_EXIT=0)
docker run --rm -v "$PWD/proto-viettrang":/p -v /tmp/opencode:/t -w /p alpine:latest \
  sh -c 'set -o pipefail; apk add --no-cache lua5.1 lua5.1-lpeg >/dev/null && \
  lua5.1 /p/verify-viettrang.lua | tail -2'; echo "PROTOTYPE_EXIT=$?"

# Gate 6 verify dự án (kỳ vọng: V1_SYNTAX_OK + 6 OK / GATE_EXIT=0)
docker run --rm -v "$PWD/deploy":/w -v /tmp/opencode:/t -w /w alpine:latest sh -c \
  'set -o pipefail; apk add --no-cache lua5.1 lua5.1-lpeg >/dev/null && \
  luac5.1 -p patches/*.lua settings.reader.lua settings/*.lua plugins/my_ai.koplugin/*.lua \
  plugins/my_ai.koplugin/settings.lua.example plugins/vlcplayer.koplugin/*.lua \
  plugins/ambientsound.koplugin/*.lua plugins/tts.koplugin/*.lua plugins/writenote.koplugin/*.lua \
  && echo V1_SYNTAX_OK && lua5.1 /w/verify/verify-my-ai.lua | tail -1 && \
  lua5.1 /w/verify/verify-vlcplayer.lua | tail -1 && lua5.1 /w/verify/verify-v1defaults.lua | tail -1 && \
  lua5.1 /w/verify/verify-ambientsound.lua | tail -1 && lua5.1 /w/verify/verify-tts.lua | tail -1 && \
  lua5.1 /w/verify/verify-writenote.lua | tail -1'; echo "GATE_EXIT=$?"

# Baseline (kỳ vọng: diff chỉ 1 dòng '>' font-test-sample-default.template)
cd /home/ad/reader && find koreader/frontend koreader/spec deploy -type f -print0 | \
  sort -z | xargs -0 md5sum > /tmp/opencode/now.md5 && \
  diff /tmp/opencode/baseline-viettrang-20261116.md5 /tmp/opencode/now.md5; echo "diff=$?"
```
- JSON lib test = `/tmp/opencode/json.lua` (+`json/`) — mất thì lấy lại từ
  `koreader/build/common/` (cùng runtime APK, LuaJSON 1.3.5).
- Baseline reference = `/tmp/opencode/baseline-viettrang-20261116.md5` (tmp có thể bị
  xoá — nếu mất: chạy lại `find … | md5sum` và so với bản backup SFTP/`STATE (23)`).

## 7. PUSH + TEST MÁY (quy trình đã chạy 2 lần — làm lại đúng vậy)

```bash
ADB=~/bin/platform-tools/adb; $ADB devices -l     # 9E0C3DC4 device
# backup bản cũ NGAY trong plugin (có ngày, theo quy tắc file):
$ADB shell 'cd /sdcard/koreader/plugins/viettrang.koplugin && for f in *.lua; do \
  [ -f "$f.bak-20261116" ] || cp "$f" "$f.bak-20261116"; done'
# push từng file rồi md5 host↔máy (6/6 hoặc 4/4 khớp mới được đi tiếp)
# log nền TRƯỚC khi restart (crashReport tự logcat -c → mất log):
$ADB shell "rm -f /sdcard/keep.log*; nohup logcat -v time -f /sdcard/keep.log -r 2048 -n 3 >/dev/null 2>&1 &"
# restart (xin đồng ý chủ dự án trước — đã có tiền lệ đồng ý trong phiên P2b/P2c):
$ADB shell am force-stop org.koreader.launcher
$ADB shell am start -a android.intent.action.VIEW \
  -d "file:///sdcard/Download/testfix-pdf-epub-20261115/fixture-p1.pdf" -t application/pdf \
  -n org.koreader.launcher/.MainActivity
# boot sạch = Patching failed 0 + RD loaded plugin viettrang đúng datadir + 0 attempt-to thật
```
- Test vẽ bằng **bút thật + ngón** (adb không inject được stylus — chủ test tay).
- Ảnh Tab8C **stale theo loại refresh** (V3.6) → bằng chứng = log + file JSON/md5;
 判 stale = so giờ footer ảnh với `adb shell date`.
- Tọa độ cluster Tab8C (1404×1872): pen (1344,876,56,56) · erase (1344,940,56,56) ·
  thanh 5 ô y=882 x=1100/1148/1196/1244/1292 · chip (1292–1336? — chip = ô phải nhất
  x=`1404-56-4-8-44`=1292..1336, y=882..926) — xem ADB-TEST V3.7 mục 1.

## 8. CHECKLIST TEST CHO ĐỢT LÀM ĐẸP (đề xuất — plan P3 sẽ chốt)

**Host:** rdp gom đúng điểm (ε) · catmull/midpoint đi qua đúng path (endpoint đúng) ·
round cap 2 đầu · **live == committed (assert pixel/điểm y hệt)** · nét CŨ (points mẫu
P1) render mượt mà không đổi points · dirty rect phủ hết nét mượt (w,h≥1) · điểm điều
kiên ngoài khung · jitter thật (chuỗi ±1px) mượt · perf: stroke 5000 điểm < ngân sách
paintRect (assert số ô vẽ) · giữ nguyên toàn bộ 218 check cũ.
**Máy:** nét mượt thấy rõ bằng mắt (ngón + bút, zoom 1× và zoom lớn) · live không nhấp
nháy/không "nhảy hình" lúc nhấc tay · xoay máy (méo không worse) · undo/xoá/lưu/reopen
giữ mượt · fps vẽ tay không lag (nét theo kịp ngón) · regression: 11 mục P2b + 6 mục P2c.

## 9. TÀI LIỆU THAM CHIẾU

- `TIETHUAT-VIET-TREN-TRANG-20261116.md` **rev.3** — chuẩn (§2 hợp đồng P2b+P2c ·
  §4 tọa độ/repaint · §5 input · §6 dữ liệu · §7 API · §8 bằng chứng · §9 ranh giới ·
  §10 quy tắc sửa).
- Plan P2b + §8 P2c: `/home/ad/.opencode/plan/koreader-viettrang-p2b-thanh-co-net-xoa.md`
  (đã duyệt; plan P2 cũ `…-p2-xoa-kiuthuoc.md` = LỖI THỜI).
- `ADB-TEST.md ## [V3.6]` (push + test tay P0/P1) · `## [V3.7]` (P2b test tay + root
  cause notification + P2c + bẫy ADB/keep.log).
- `KHAOSAT-VIET-TREN-TRANG-20261115.md` — khảo sát gốc (§ có nhắc **Ink MuPDF** —
  đường nét native cấp thấp, CHƯA gọi/verify — chỉ chọn nếu Q1+Q2 render-time không đạt).
- Backup SFTP: `sftp:/home/admin/backup/koreader/` — TIETHUAT · plan P2b · ADB-TEST ·
  README-proto (sha256 khớp host↔sftp 2026-11-16).

## 10. QUY TẮC CHO AGENT TIẾP THEO

1. Đọc STATE header mới nhất + file này + TIETHUAT TRƯỚC khi sửa.
2. Sửa ≥3 file → **plan vào `/home/ad/.opencode/plan/` trước, chờ duyệt.**
3. 3 gate output thật + exit trước khi báo xong; test máy = log + file, ghi `## [V3.x]`
   vào ADB-TEST (mục mới ở CUỐN CÙNG).
4. Đổi hợp đồng UX (§2) → hỏi chủ dự án. Không đưa vào APK khi chưa duyệt (M4).
5. Cuối phiên: STATE header + nhật ký + backup SFTP file xuất.
