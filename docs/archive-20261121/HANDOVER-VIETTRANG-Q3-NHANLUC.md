# HANDOVER — VIẾT TRÊN TRANG (viettrang): Q3 "NHẬN LỰC BÚT" (taper độ dày theo áp lực)

> ✅ **ĐÃ HOÀN THÀNH + TEST MÁY OK (2026-11-17) — file này giữ làm LỊCH SỬ KHẢO SÁT.**
> Code theo **AMENDMENT của `plan/koreader-viettrang-q3-speed-taper.md`** (phương án A
> pressure + LIVE thấy lực + hằng số đo tay) — KHÔNG code theo thiết kế nháp §4 bên dưới
> (đã bị đảo: speed→pressure, live-raw→live-thấy-lực). Bằng chứng: TIETHUAT **rev.5** §8 ·
> ADB-TEST **[V3.9]** · APK `KhoSach-V3.3.8-pressure-20261117.apk` (verify 304/0 ·
> 5.089 điểm `p` trong sidecar · test tay OK). Đợt tiếp theo: `HANDOVER-AIPROMPT-GIOITHIEU.md`.

> 2026-11-17 · **NHIỆM VỤ TIẾP THEO sau P3** (chủ dự án chốt: *"ta chuẩn bị tài liệu để
> handover sections đã đủ dài, lưu kết quả đã chốt > nhiệm vụ tiếp theo là nhận lực
> (ghi rõ điều đã khảo sát để sections khác rõ"*). **MỌI ĐIỀU KHẢO SÁT ĐÃ GHI Ở §2 —
> ĐỪNG ĐIỀU TRA LẠI.** Viết plan P3… không — plan **Q3** vào `/home/ad/.opencode/plan/`
> rồi CHỜ DUYỆT trước khi code (sửa ≥3 file + ranh giới core — TIETHUAT §10).
>
> Đọc kèm: `TIETHUAT-VIET-TREN-TRANG-20261116.md` **rev.4** (§2 hợp đồng P3 live-raw ·
> §4 smoothing · §7 API · §10 quy tắc) · `HANDOVER-VIETTRANG-P3-SMOOTHING.md` (P3 đã ĐÓNG)
> · `HANDOVER-VIETTRANG-CONET.md` §3 (bổ sung pressure) · `ADB-TEST.md ## [V3.7]` mục 6
> (số liệu đo) + `## [V3.8]` (P3 máy) · plan P3 `…-p3-mem-net-co.md` §1 (khảo sát).

## 1. MỤC TIÊU Q3 (nguyên văn + ngữ cảnh)

> *"phần nhận biết lực chưa hoạt động"* (2026-11-17, sau test P3) · yêu cầu gốc P3
> (2026-11-16): *"viết tay và bút… dùng bút có nhận lực thì làm sau nhưng cũng khảo
> sát sơ bộ"* — khảo sát sơ bộ **ĐÃ XONG (§2)** → giờ làm thật.

**Nghĩa:** nét dày/mảnh theo **áp lực bút thật** (bút nhấn mạnh → nét đậm, nhả nhẹ →
mảnh) — cảm giác "cọ/nib" như app viết tay. Đây là **dữ liệu per-point thay đổi** (khác
P3 chỉ đổi render) → đụng route/serialize (nhưng KHÔNG đổi schema version — xem §4).

**Hợp đồng P3 hiện hành (rev.4):** LIVE = RAW (phản hồi tức thì), COMMIT = settle.
Câu hỏi thiết kế trung tâm cho Q3: **taper thấy ngay lúc vẽ hay chỉ khi nhấc tay?**
→ quyết định phạm vi core (§5).

## 2. ĐÃ KHẢO SÁT XONG (2026-11-16/17) — số liệu, đường code, công cụ

### 2.1 SỐ LIỆU ĐO THẬT (Tab8C `9E0C3DC4` — 2 lớp độc lập, ADB-TEST [V3.7] mục 6)

| Lớp | Kết quả | Ý nghĩa |
|---|---|---|
| **Kernel** `getevent -lt /dev/input/event3` | thiết bị **`onyx_emp_Wacom I2C Digitizer`**: `ABS_PRESSURE 0–4095` — **934 mẫu min=0 max=4095** (full range) + `ABS_TILT_X/Y` ±63 + `ABS_DISTANCE` + `BTN_TOOL_BRUSH/TOUCH` | Bút EMR Wacom báo **lực thật** ở tầng kernel |
| **MotionEvent** (probe `AMotionEvent_getPressure`) | **0.0325 → 0.4945 → 0.6337 → 1.0000** (đổi theo lực, Android normalize 0–1); `touch_major=0` (EMR pen không có — bình thường) | **Android ĐÃ đưa pressure vào MotionEvent → đọc được từ Lua** |
| Ngón tay | `cyttsp5_mt` event4 có `ABS_MT_PRESSURE 0–255` (touch) | Finger pressure = touch size, KHÔNG phải lực — Q3 chỉ dùng bút |

→ **KẾT LUẬN: Q3 pressure KHẢ THI, có data thật.** Còn lại: đường đưa data vào slot
(§2.2) + thiết kế taper (§4).

### 2.2 ĐƯỜNG CODE — chỗ nào có, chỗ nào gãy (đọc source 2026-11-16, KHÔNG cần đọc lại)

1. **Bridge MotionEvent → EV_ABS = `koreader/base/ffi/input_android.lua`** (đây mới là
   parser touch Android — KHÔNG phải android.lua):
   - `genTouchDownEvent` (D77–87) phát `SLOT/TRACKING_ID/TOOL_TYPE/POSITION_X/Y` —
     **KHÔNG phát pressure**; `genTouchMoveEvent/MoveFrame` (D100–118) chỉ `SLOT/X/Y`.
   - **CHỖ GÃY DUY NHẤT cần sửa cho pressure vào slot.** Hàm đọc đã có sẵn:
     `android.lua:628–659` khai báo ffi `AMotionEvent_getPressure/getTouchMajor/
     getHistoricalPressure/…` → **gọi được từ Lua, KHÔNG cần C/Kotlin/NDK.**
   - `android.lib = ffi.load("libandroid.so")` (android.lua:1524) — **namespace userdata:
     ĐỌC symbol qua `__index` OK, GÁN field THẤT BẠI** (`missing declaration for
     symbol` — đo host bằng luajit; → KHÔNG thể monkey-patch `android.lib.X`,
     probe phải bọc bằng upvalue — §2.4).
2. **Tầng slot = `frontend/device/input.lua`:**
   - `handleTouchEv` (D1066–1111) chỉ cất `id/tool/x/y/timev`; `pressure_event`
     (D115, default nil) **chỉ dùng drop hover pen khi value==0** (D1089–93; Kobo gán
     ABS_MT_PRESSURE) — **không có nhánh cất pressure vào slot** → cần sửa nhỏ thứ 2.
   - `slot.timev` **ĐÃ CÓ mỗi frame SYN (D1098)** → speed-taper (phương án dự phòng)
     **KHÔNG cần core**.
   - `routeStylusEvents` (D487–525) truyền **nguyên bảng slot** vào stylus callback →
     slot có `pressure` thì plugin tự thấy, KHÔNG đổi API. ⚠️ Dòng log D509–512
     `tool=` **không in pressure** — đừng grep đó cho pressure.
3. **Plugin (`proto-viettrang/`):** `inputadapter.handle_slot` nhận `slot` — thêm
   `ev.pressure`/`slot.pressure` vào route points là đủ; `pagestore.route` lưu points
   `{x,y}` — muốn per-point pressure/width thì mở rộng record + **`serialize` (D271–277
   chỉ copy id/page/color/width/points) + `fromTable` (D341–349)** — `validate` (D296)
   **chỉ check `points.x/y` → field optional lọt qua, KHÔNG đổi SCHEMA_VERSION** (nhưng
   PHẢI ghi TIETHUAT §6 — handover CONET §3.3 nói đúng).
4. **Đoạn core phải build APK:** 2 file Lua `base/ffi/input_android.lua` + `frontend/device/input.lua`
   nằm trong bundle APK (filesDir — không ghi từ shell, không root) → **thuần Lua nhưng
   VẪN phải build lại APK** (không Kotlin/NDK). Ranh giới "không sửa core" của TIETHUAT
   §1/§9 → **phải chủ dự án duyệt riêng** (đã báo từ plan P3 §1.2).

### 2.3 PHƯƠNG ÁN (số đã đo, không phải phỏng đoán)

| | **A — pressure taper (đúng yêu cầu)** | **B — speed-taper (dự phòng, KHÔNG core)** |
|---|---|---|
| Nguồn lực | `slot.pressure` (0–1) — cần §2.2 sửa 2 file core + **build APK** | `slot.timev` ĐÃ CÓ — sửa plugin + serialize |
| Ý nghĩa | Bút nhấn → đậm (đúng "nhận lực") | Viết nhanh → mảnh, chậm → đậm (cảm giác gần, nhưng KHÔNG phải lực) |
| Lưu | per-point `p` (hoặc per-point `w` đã tính) — serialize/fromTable mở rộng optional | per-point `t` — như trên |
| Live thấy? | Xem §5 Q-C | Xem §5 Q-C |
| Sửa | 2 core + plugin + build APK (duyệt riêng) | plugin only (không core, không APK cho phần data) |

Khuyến nghị mặc định (khi viết plan): **A** (đã có data thật, đúng nghĩa lực) — B chỉ
nếu chủ dự án không muốn đụng core/APK lần này.

### 2.4 CÔNG CỤ ĐÃ CÓ SẴN (dùng lại, không viết lại)

- **`proto-viettrang/probe-pressure.lua`** — đo pressure KHÔNG sửa core: user-patch
  priority 2 bọc `motionEventHandler` qua **`debug.getupvalue("motionEventHandler")` trên
  `ffi/input_android.waitForEvent` + `debug.setupvalue`** (wrapper gọi handler gốc y hệt
  + đọc `android.lib.AMotionEvent_getPressure/…` — đọc symbol OK). Log bằng
  `logger.info` (`android.LOGI` KHÔNG hiện logcat). **ĐÃ XOÁ khỏi máy sau đo** — đẩy lại
  được bất cứ lúc nào (push → restart → vẽ → grep `VT_PROBE` → xoá). Syntax OK.
- **`getevent -lt /dev/input/event3`** — bằng chứng kernel (không cần restart, chạy
  nền `timeout 90 adb shell getevent -lt … > file`).
- **Thứ tự đọc log:** keep.log xoay nhanh khi vẽ → grep NGAY sau mỗi lượt (V3.7 mục 5).

### 2.5 BÀI HỌC ĐÃ GHI (không lặp)

- `ffi.load` namespace **không gán được field** (§2.2.1) — bọc bằng upvalue, không rawset.
- `AMotionEvent_*` cdef **read-only OK** — đừng sửa android.lua.
- Pressure log bằng `logger` (không `android.LOGI`).
- EMR pen: `touch_major=0`, `ABS_DISTANCE` có hover — dùng `pressure` là chính.
- Android normalize MotionEvent pressure 0–1 (kernel 0–4095 đã scale sẵn).

## 3. HIỆN TRẠNG SAU P3 (nền tảng để Q3 nhảy vào)

- 6 file plugin + `smoothing.lua`; verify **257 PASS** (`proto-viettrang/verify-viettrang.lua`).
- **Hợp đồng rev.4:** LIVE=RAW · COMMIT=smooth+cache (`_smooth_cache`, không vào JSON)
  · circle w≥5. Q3 taper sẽ thay đổi **cả live lẫn commit** tùy §5 Q-C.
- Route: points `{x,y}` per-stroke `width` (per-stroke, chốt DOWN). Q3 → per-point width.
- P2c/P2b/P0-P1 test máy ALL PASS · 3 gate xanh (257 · GATE_EXIT=0 · baseline 968/968).

## 4. HƯỚNG THIẾT KẾ NHÁP (biến thành plan Q3 rồi duyệt)

1. **Đưa pressure vào slot (core — 2 file):**
   - `input_android.lua`: ở `genTouchDownEvent` + `genTouchMoveEvent/MoveFrame` thêm
     `genEmuEvent(C.EV_ABS, C.ABS_MT_PRESSURE, math.floor(pressure * SCALE), timev)`
     với `pressure = android.lib.AMotionEvent_getPressure(event, i)`; SCALE dùng `ABS_MT_PRESSURE`
     đã biết (0–255 touch, nhưng slot chỉ cần giá trị float — **cách gọn: không scale,
     phát float value trực tiếp**, `handleTouchEv` thêm nhánh `elseif ev.code == C.ABS_MT_PRESSURE
     then self:setCurrentMtSlot("pressure", ev.value)` — ev.value đã tonumber sẵn).
     ⚠️ Phải kiểm `C.ABS_MT_PRESSURE` tồn tại trong `linux_input_h` (có — kobo dùng).
   - `input.lua`: thêm nhánh cất `pressure` (0) — **KHÔNG** dùng nhánh `pressure_event==0`
     drop-hover hiện có (chỉ Kobo set `pressure_event`; Android để nil → không conflict).
   - **Build APK** (stage → build → sign → V-PACK → M4) — user đã biết, duyệt riêng.
2. **Route + lưu per-point (plugin):** `inputadapter` đưa `slot.pressure` (clamp 0–1,
   fallback khi nil = không có data → giữ width đều) vào ev; `pagestore.route` thêm
   `p` per point (optional); `serialize/fromTable` copy `p` (validate bỏ qua field lạ →
   schema version giữ 1, ghi TIETHUAT §6).
3. **Taper (render):** width(point_i) = `width × lerp(PMIN, PMAX, norm(p_i))` — vẽ path
   từng đoạn với width đổi dần (thay `_render_smooth` stamp bằng per-segment width;
   circle r theo width đoạn cuối). Hằng khởi điểm đề xuất: `PMIN=0.35, PMAX=1.25 × width`,
   smooth pressure (moving avg 3) chống jitter. **Live:** xem §5 Q-C.
4. **Undo/erase:** `strokesNear` dùng `s.width` per-stroke hiện tại — với taper, reach
   nên theo width LỚN NHẤT của nét (tính 1 lần khi commit) — ghi vào plan.
5. **Perf:** per-segment width tăng loop — đo fps máy (P3 đã có tiền lệ đo + fix live-raw).

## 5. CÂU HỎI CHỐT KHI VIẾT PLAN Q3 (recommended trong ngoặc)

- **Q-A — Phạm vi:** A pressure (2 sửa core + APK — *recommended*, đã có data) hay B
  speed-taper (không core)? Cả 2 đều lưu per-point → sửa serialize.
- **Q-B — Live thấy lực không?** (i) *Live vẫn RAW như P3, taper settle khi commit*
  (nhất quán hợp đồng rev.4, phản hồi tối ưu — recommended) · (ii) Live thấy taper ngay
  (đẹp hơn nhưng mất "live = raw" → đụng perf đã fix, phải đo lại).
- **Q-C — Dữ liệu:** lưu per-point **`p`** (gốc, flexible) hay per-point **`w`** (đã
  tính, render đơn giản)? *Recommended `p`* (giữ raw, đổi được công thức taper sau).
- **Q-D — Range cảm biến:** pressure 0–1 nhưng bút thật hay chạm min ~0.03/max ~1.0 →
  cần normalize theo min/max observed (auto-calibrate per stroke) hay hằng `PMIN/PMAX`?
  *Recommended hằng trước, calibrate nếu chưa vừa tay.*
- **Q-E — APK:** build riêng M4 ngay sau code hay chờ gộp? (*chờ M4 duyệt riêng* —
  push plugin test được phần render với data giả; phần pressure THẬT chỉ chạy được khi
  APK có core mới → test máy đầy đủ SAU M4).

## 6. BẪY PHẢI GIỮ (P3 + CONET + AGENTS)

- Live=RAW (rev.4) — KHÔNG smooth live khi chưa đổi hợp đồng (Q-B ii cần duyệt).
- Cache key / `_smooth_cache` không vào JSON · serialize chỉ copy field tường minh.
- Rect dirty w,h ≥ 1 + margin maxgap/3 (P3) — per-point width → margin theo width lớn nhất.
- Lua: pattern không `|` · `local _ = require("gettext")` · vòng for `_i` · log chỉ mã.
- Không toast mới · fail-open pcall · 3 gate output thật + exit trước báo xong.
- Push chỉ test; APK = M4; backup `.bak-<ngày>` trước khi đè.

## 7. CHECKLIST KHI LÀM Q3

**Host:** taper theo p (p=0 → PMIN, p=1 → PMAX, monotonic) · p nil/NaN → width đều ·
serialize/fromTable round-trip `p` (file cũ KHÔNG có `p` vẫn load được — backward compat)
· live==contract theo Q-B · erase reach width lớn nhất · perf budget per-segment ·
**giữ nguyên 257 check P3**. **Máy (sau M4):** bút nhấn mạnh/thả nhẹ thấy rõ khác biệt ·
viết nhanh không lag (P3 regression) · nét cũ không `p` giữ nguyên · undo/xoá/lưu/reopen ·
`getevent` đối chiếu pressure với width vẽ (log tạm 1 dòng, xoá sau). Gates: prototype
+ 6 verify + baseline (CONET §6).

## 8. TÀI LIỆU THAM CHIẾU

- TIETHUAT **rev.4** (hợp đồng P3 · §4 smoothing · §7 API) · plan P3 §1 (khảo sát) ·
  `HANDOVER-VIETTRANG-P3-SMOOTHING.md` (P3 ĐÓNG — 257 PASS, máy "y chang Boox") ·
  `HANDOVER-VIETTRANG-CONET.md` §3 (bổ sung pressure) · ADB-TEST **[V3.7] mục 6** (số
  liệu 2 lớp + probe method) + **[V3.8]** (P3 máy) · `proto-viettrang/probe-pressure.lua`
  (công cụ đo lại bất cứ lúc nào) · `ref-smoothing/` (P3-REF 20 PASS).
- Backup SFTP: `sftp:/home/admin/backup/koreader/` — mọi file trên đã/đang backup
  (sha256 đối chiếu host↔sftp cuối phiên).

## 9. QUY TẮC CHO AGENT TIẾP THEO

1. Đọc STATE header mới nhất + file này + TIETHUAT rev.4 TRƯỚC khi sửa.
2. Viết plan Q3 vào `/home/ad/.opencode/plan/` — **CHỜ DUYỆT** (sửa ≥3 file + core + APK).
3. Đo trước, đừng đoán (kinh nghiệm V3 TTS) — pressure có data rồi, việc còn là thiết kế.
4. 3 gate output thật + exit · test máy log+file · ADB-TEST `## [V3.x]` mục mới cuối cùng.
5. Đổi hợp đồng (§2 TIETHUAT) → hỏi chủ dự án. APK = M4 duyệt riêng.
6. Cuối phiên: STATE header + nhật ký + backup SFTP file xuất (sha256 đối chiếu).
