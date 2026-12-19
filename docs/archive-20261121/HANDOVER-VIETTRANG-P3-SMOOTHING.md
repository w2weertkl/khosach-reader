# HANDOVER — P3 "LÀM MỀM NÉT CỌ VẼ": TÀI LIỆU TRIỂN KHAI CHO AGENT VIẾT CODE

> 2026-11-16 · **P3 ĐÃ XONG + TEST MÁY PASS (2026-11-17) — FILE NÀY GIỮ LÀ TÀI LIỆU
> THAM CHIẾU/ĐIỀU CHỈNH. NHIỆM VỤ TIẾP THEO = Q3 NHẬN LỰC → `HANDOVER-VIETTRANG-Q3-NHANLUC.md`.**
>
> **KẾT QUẢ ĐÃ CHỐT (output thật):** code theo spec dưới + **HỢP ĐỒNG MỚI rev.4**
> (chủ dự án duyệt 2026-11-16 sau báo cáo perf *"viết nhanh bị delay"*): **LIVE = RAW
> như bản cũ** (không smooth lúc vẽ — test lại: *"phản hồi rất tốt y chang như Boox"*),
> **COMMIT = settle sang mượt 1 lần** (RDP ε=2 → CR centripetal → circle w≥5) + cache.
> Verify cuối: **V-PROTOTYPE 257 PASS, 0 FAIL `PROTOTYPE_EXIT=0`** · 6 verify (225+357)
> `GATE_EXIT=0` · baseline **968/968** (diff chỉ file upstream) · push md5 khớp · boot
> sạch 0 lỗi · **P2c test tay PASS 6/6** · **probe pressure đo xong** (MotionEvent
> 0.03→1.00 + kernel Wacom 0–4095 → Q3 khả thi). ADB-TEST `[V3.7]` (P2c+probe) +
> `[V3.8]` (P3) · TIETHUAT **rev.4** · plan P3 đã amendment (ε=2, cache bắt buộc).
>
> **NẾU SỬA LẠI:** hợp đồng H1 "live==committed" (dưới) **ĐÃ THAY** theo rev.4 (live raw)
> — verify check H1 đã đổi theo · circle chỉ r≥2 (w≥5) · ε=2 (ε=1 KHÔNG khử jitter — đo).
> Spec dưới vẫn đúng cho phần còn lại.

> 2026-11-16 · **Plan P3 ĐÃ DUYỆT** (chủ dự án: "duyệt theo recommended"; phiên này
> chủ dự án chọn **KHÔNG code vội — khảo sát thêm + viết tài liệu để agent khác viết
> code được chuẩn** → file này là kết quả). Agent sau: **code theo spec này, KHÔNG
> phải điều tra lại** — mọi thứ đã đọc code + đo đạc thật trên host.
>
> Plan gốc (đã duyệt): `/home/ad/.opencode/plan/koreader-viettrang-p3-mem-net-co.md`
> (Q1 mượt đường + Q2 bo tròn; Q3 pressure ĐỢT SAU — khảo sát code xong, xem §6;
> Q4 xám AA HOÃN). Đọc kèm: `HANDOVER-VIETTRANG-CONET.md` (§0 việc treo P2c · §5 bẫy ·
> §6 lệnh gate · §7 quy trình push) · `TIETHUAT-VIET-TREN-TRANG-20261116.md` rev.3
> (§2 hợp đồng · §4 tọa độ/repaint · §10 quy tắc sửa) · `ADB-TEST.md` [V3.6]/[V3.7].
>
> **Reference implementation ĐÃ TEST 20/20 PASS** (`proto-viettrang/ref-smoothing/` —
> copy từ thực nghiệm host, xem §3). Gate phiên bàn giao: V-PROTOTYPE **218 PASS, 0 FAIL**
> `PROTOTYPE_EXIT=0` · `V1_SYNTAX_OK` + 6 verify (225+357) `GATE_EXIT=0` · baseline
> **968/968** (diff chỉ `font-test-sample-default.template` upstream đã biết).
> **Chưa sửa file plugin nào** — code P3 bắt đầu từ trạng thái sạch này.

## 0. Việc phải làm theo thứ tự

1. **Cắm Tab8C → P2c test tay 6 mục TRƯỚC** (việc treo §0 CONET handover — chip thu gọn
   5→1→5, tẩy chip vòng, hết toast chữ, tắt/bật reset thanh, vẽ/xoá/undo regression).
   Ghi `## [V3.7]` ADB-TEST. Rollback P2c: `.bak-20261116` ngay trong plugin trên máy.
2. **Probe pressure** (chủ dự án ĐÃ ĐỒNG Ý 2026-11-16 — cùng lượt cắm máy, restart 1 lần):
   `proto-viettrang/probe-pressure.lua` → push `/sdcard/koreader/patches/2-99-pressure-probe.lua`
   → vẽ bút 3 nét mạnh + 3 nhẹ → grep `VT_PROBE` NGAY → **xoá patch khỏi máy sau đo**.
   Chi tiết + cách đọc kết quả: plan P3 §1.3. Kết quả quyết định Q3 đợt sau (§6).
3. **Code P3 theo spec §2–§5 file này** (5 file trong `proto-viettrang/`, không core).
4. 3 gate output thật + exit → push máy (md5 từng file, backup `.bak-<ngày>` mới) →
   restart (xin đồng ý — tiền lệ P2b/P2c) → checklist máy §7 → `## [V3.8]` ADB-TEST.
5. TIETHUAT **rev.4** (§4 thêm smoothing + công thức margin + cache; §7 API mới; §8 bằng
   chứng) + README proto + STATE header + nhật ký + backup SFTP (sha256 đối chiếu).
6. KHÔNG đưa vào APK (M4 duyệt riêng). KHÔNG đụng core/schema/UX §2.

## 1. Hợp đồng BẤT BIẾN (vi phạm = fail, verify phải assert)

| # | Hợp đồng | Nguồn |
|---|---|---|
| H1 | **live == committed pixel**: nét đang vẽ (active_strokes) và nét đã commit render GIỐNG HỆT | TIETHUAT §2/§4 |
| H2 | **Không đổi dữ liệu**: points trong JSON nguyên xi; schema version=1; serialize/fromTable không sửa; nét CŨ tự đẹp nhờ render-time | plan D2 |
| H3 | Dirty rect tọa độ TRANG, **w,h ≥ 1**, phủ hết nét mượt (margin mới §2.3) | TIETHUAT §4 |
| H4 | Drop điểm ngoài khung như cũ ("đứt ở mép" đã nghiệm thu) — smooth SAU drop, ghi rõ hạn chế cong mép | TIETHUAT §4, plan §3.4 |
| H5 | **Glyph UI không smooth**: nút bút/tẩy, thanh cỡ, chip vẫn `draw_segments` thường | plan §2 |
| H6 | `draw_segments` GIỮ NGUYÊN API + hành vi (rasterizer bên trong + glyph + 3 check cũ) | verify 1106–1118 |
| H7 | Log plugin chỉ mã/đếm — không tọa độ/nội dung (verify bắt pattern) | TIETHUAT §6 |
| H8 | Không toast mới (Notification xếp chồng — P2c đã bỏ toast đổi cỡ/mode) | TIETHUAT §2 |
| H9 | Transform/zoom/xoay không đổi (floor +0.001; méo nhẹ đã nghiệm thu — không worse) | TIETHUAT §4 |
| H10 | fail-open: paintTo bọc pcall sẵn; smoothing lỗi không crash/kẹt | TIETHUAT §5 |

## 2. Spec từng file (5 file — tất cả trong `proto-viettrang/`)

### 2.1 `viettrang.koplugin/smoothing.lua` — MỚI, thuần Lua, không require ffi

**Copy nguyên văn reference đã test** `proto-viettrang/ref-smoothing/smoothing_ref.lua`
(§3) — chỉ đổi header comment thành module doc của plugin (`@module viettrang.smoothing`)
và tên bảng cục bộ nếu muốn (giữ nguyên API). API:

```lua
Smoothing.rdp(pts, eps) -> pts'          -- iterative, explicit stack (5000 điểm không tràn)
Smoothing.catmull_rom(pts, max_sub) -> path  -- centripetal α=0.5, Barry-Goldman,
                                             -- ĐI QUA mọi điểm, snap endpoint chính xác,
                                             -- điểm trùng → fallback tuyến tính (không NaN)
Smoothing.smooth(pts, eps, max_sub) -> path  -- = catmull_rom(rdp(pts,eps), max_sub)
```

Tham số khởi điểm (D7 — chỉnh sau test máy, KHÔNG thêm setting/menu):
- **`EPS = 2.0` px MÀN HÌNH** — ⚠️ **bài học đo được: ε=1 KHÔNG khử jitter ±1px xen kẽ**
  (deviation khỏi chord = 2px > ε → RDP giữ TOÀN BỘ 201 điểm; ε=2 gom còn 2 đầu;
  jitter random ±1 ε=2 gom ≤6/301; hook thật 5px vẫn GIỮ). Đừng hạ ε=1 "cho chắc".
- **`MAX_SUB = 10`**, subdivision/đoạn = `clamp(ceil(chord/2), 2, 10)`.
- ε=0 → rdp giữ nguyên (đã test); pts 0/1/2 phần tử → không crash (đã test).

### 2.2 `viettrang.koplugin/viewlayer.lua` — THÊM renderer mượt + cache, giữ phần còn lại

Hằng mới: `Viewlayer.SMOOTH_EPS = 2.0` · `Viewlayer.SMOOTH_MAX_SUB = 10`.
Require đầu file: `local Smoothing = require("smoothing")` (cạnh `require("pagestore")`).

**2 static MỚI (host-test được, bb stub chỉ cần paintRect + paintCircle):**

```lua
-- Renderer lõi: path đã smooth + verts sau-RDP → stamp + cap/join tròn.
function Viewlayer._render_smooth(bb, verts, path, w, color)
    Viewlayer.draw_segments(bb, path, w, color)   -- rasterizer CŨ, giữ nguyên
    local r = math.floor(w / 2)                   -- w=1 → r=0 → bỏ circle (cap vuông 1px,
    if r >= 1 then                                -- khỏi phình đầu nét mảnh)
        for _, v in ipairs(verts) do
            -- TỌA ĐỘ NGUYÊN (floor(v+0.5)) — paintCircle/setPixelClamped/getPixelP
            -- dùng pointer arithmetic → LuaJIT CẮT số thực (không round); truyền
            -- float = lệch pixel khó lường. Cùng convention draw_segments.
            bb:paintCircle(math.floor(v.x + 0.5), math.floor(v.y + 0.5), r, color)
        end
    end
end

-- Pipeline đầy đủ (live + committed cùng đi qua đây → H1 by construction).
function Viewlayer.draw_stroke(bb, pts, w, color)
    if type(pts) ~= "table" or #pts == 0 then return end
    w = math.max(1, math.floor(w or 1))
    local verts = Smoothing.rdp(pts, Viewlayer.SMOOTH_EPS)
    local path = Smoothing.catmull_rom(verts, Viewlayer.SMOOTH_MAX_SUB)
    Viewlayer._render_smooth(bb, verts, path, w, color)
end
```

`paintCircle` đã kiểm: `base/ffi/blitbuffer.lua:2004` — `paintCircle(x,y,r,c,w)`,
**w=nil → w=r → ĐẶC** (inner radius 0); r=0 → return sớm; setPixelClamped tự kẹp mép.
Không cần tự viết fill circle.

**Sửa `_paint_stroke`** (dòng ~283): sau khi có `pts` (đã transform + offset) và `w`:

```lua
-- CACHE bắt buộc (đo được: smooth 5000 điểm ~40ms host Lua5.1; paintTo render lại
-- MỌI nét mỗi repaint → không cache = trả giá RDP+CR mỗi frame cho mọi nét).
-- Key theo số điểm + zoom + offset paint (điểm chỉ append khi live; zoom/pan đổi
-- → transform đổi → phải tính lại). Cache trên bảng stroke — KHÔNG vào JSON:
-- serialize chỉ copy id/page/color/width/points (pagestore.lua:271-277) nên field
-- lạ tự rơi; fromTable cũng chỉ copy field quen → không bao giờ đọc cache từ file.
local zoom = (view.state and view.state.zoom) or 1
local key = #pts .. ":" .. zoom .. ":" .. ox .. ":" .. oy
local cache = stroke._smooth_cache
local verts, path
if cache and cache.key == key then
    verts, path = cache.verts, cache.path
else
    verts = Smoothing.rdp(pts, Viewlayer.SMOOTH_EPS)
    path = Smoothing.catmull_rom(verts, Viewlayer.SMOOTH_MAX_SUB)
    stroke._smooth_cache = { key = key, verts = verts, path = path }
end
Viewlayer._render_smooth(bb, verts, path, w, Blitbuffer.COLOR_BLACK)
```

(thay dòng `Viewlayer.draw_segments(bb, pts, w, Blitbuffer.COLOR_BLACK)` hiện tại;
phần transform/offset/w giữ nguyên). **Live stroke** = bảng route.active (append điểm
→ key đổi → tính lại đúng 1 lần/điểm mới); **committed** = bảng addStroke tạo (cache
tính lần đầu, hit mọi frame sau). Hai bảng cùng points → cùng verts/path → **H1**.

**KHÔNG đụng:** `draw_segments` · `stroke_points_screen` (drop ngoài khung giữ nguyên —
H4; smooth SAU drop, hạn chế cong mép ghi TIETHUAT rev.4) · `circle_points` ·
`cluster_rects/hit_ui/selected_cell/pen_dot_d/eraser_rr` · `_paint_cluster` + glyph
(H5 — vẫn draw_segments thường) · `current_pages` · paintTo (pcall sẵn — H10).

### 2.3 `viettrang.koplugin/inputadapter.lua` — CHỈ sửa `_dirty_points` (dòng ~179)

Trong vòng bbox sẵn có, theo dõi thêm maxgap² (không thêm vòng lặp):

```lua
local maxgap2 = 0
-- trong vòng for hiện có:
    local dx, dy = p.x - prevx, p.y - prevy   -- prev = điểm trước (cập nhật cuối vòng)
    local d2 = dx*dx + dy*dy
    if d2 > maxgap2 then maxgap2 = d2 end
-- sau vòng:
local m = math.ceil((width or Inputadapter.STROKE.width) / 2) + 2
        + math.ceil(math.sqrt(maxgap2) / 3)   -- P3: overshoot spline khi điểm thưa
```

**Cơ sở ĐO ĐƯỢC** (§4): overshoot worst = **0.1215 × maxgap** trên 1203 case (400 random
walk bước 2–80px đổi hướng tới ±160° × zoom 1/1.5/3 + zigzag thưa 70/80 + cluster-jump
200px + spike 2px); margin `ceil(maxgap/3)` ≈ 0.333×maxgap = **headroom ~2.7×**, phủ
100% case (+0.5 dung sai floor renderer). Rect vẫn w/h ≥ 1 (H3). Không đổi gì khác
trong adapter (route/erase/cluster giữ nguyên).

### 2.4 `verify-viettrang.lua` — giữ 218 + thêm ~60 (mục tiêu ~278, EXIT=0)

**Đã kiểm: 218 check cũ KHÔNG bị vỡ** — verify hiện chỉ test `draw_segments` trực tiếp
(3 check, dòng 1106–1118) + `stroke_points_screen` (2 check, 1095–1104) + round-trip
zoom (813); **không check nào assert pixel của `_paint_stroke`** → thêm smoothing không
đụng check cũ. Loader `package.path = plugin_dir .. "/?.lua;"` (dòng 44) →
`require("smoothing")` tự chạy, không sửa loader.

Stub bb mới (pattern sẵn có dòng 1107–1110, thêm paintCircle):
```lua
local rec = {}
local bb = {
    paintRect = function(_, x, y, w, h, c) table.insert(rec, { "r", x, y, w, h, c }) end,
    paintCircle = function(_, x, y, r, c) table.insert(rec, { "c", x, y, r, c }) end,
}
```

Nhóm check mới (port từ `ref-smoothing/experiment.lua` — 20 check đã PASS + integration):
1. **RDP** (8): thẳng 101→2 · **ε=1 giữ jitter ±1 xen kẽ (>100 điểm — bài học)** · ε=2
   gom ≤4 · random ±1 ε=2 ≤6/301 · hook 5px giữ ≥3 đỉnh · góc L giữ đỉnh · endpoint ·
   0/1/2 điểm + ε=0 · 5000 điểm không tràn stack.
2. **CR** (6): đi qua mọi điểm sai số <1e-6 · 2 điểm→2 · 0/1 điểm · điểm trùng không
   NaN · subdivision clamp (200px → ≤21 điểm) · không tự cắt trong đoạn zigzag 5/20/60.
3. **draw_stroke/_render_smooth** (6): call-log có paintCircle tại 2 đầu + mọi đỉnh
   sau-RDP, r=floor(w/2) · w=1 → KHÔNG circle · w=3 → r=1 · tọa độ circle NGUYÊN
   (floor+0.5) · pts rỗng → không vẽ · màu truyền đúng.
4. **H1 live==committed** (3): cùng points, render 2 lần qua draw_stroke → call-log
   GIỐNG HỆT từng phần tử; qua đường `_paint_stroke` store vs active (deps giả) → giống;
   cache hit không đổi output.
5. **H2 nét cũ** (3): render stroke mẫu → `stroke.points` deep-compare nguyên xi;
   serialize không đổi (không lẫn `_smooth_cache`); path mượt hơn input jitter.
6. **Cache** (4): lần 2 cùng key không tính lại (đếm lần gọi rdp qua wrap hoặc kiểm
   identity bảng cache) · đổi zoom/ox/oy/#điểm → tính lại · cache không vào serialize ·
   undo/clear không rò (bảng mất → GC).
7. **Margin adapter** (5): zigzag thưa → rect mới ⊇ bbox smooth (zoom 1/1.5/3) ·
   maxgap=0 (1 điểm) → margin cũ, không lỗi · rect w/h ≥ 1 · so rect cũ < rect mới
   khi gap lớn · điểm dày (gap≤2) → margin ≈ cũ (+1).
8. **Mép khung H4** (2): điểm điều khiển ngoài khung → drop như cũ, không crash;
   live==committed vẫn đúng với stroke vượt mép.
9. **Perf budget** (2): 5000 điểm → stamps ≤ 1.5× thô + đỉnh (đo thật: 30866 vs 30950
   + 594 circles — đạt); smooth < 100ms host (đo thật ~40ms).
10. **Determinism** (1): cùng input 2 lần → output giống hệt.
+ ~10 check biên bổ sung khi code (nil/xấu fail-open, w lẻ, zoom lớn…).

### 2.5 `README.md` (proto) + `probe-pressure.lua` + `ref-smoothing/`

README: thêm mô tả render mượt + tham số + cache. Probe + ref-smoothing đã có sẵn
(không thuộc plugin, không vào deploy/APK — probe chỉ push khi đo, xoá ngay sau).

## 3. Reference implementation (ĐÃ TEST — nguồn copy cho smoothing.lua)

File thật: **`proto-viettrang/ref-smoothing/smoothing_ref.lua`** + **`experiment.lua`**
(chạy: `docker run --rm -v "$PWD/proto-viettrang/ref-smoothing":/r -w /r alpine:latest
sh -c 'apk add --no-cache lua5.1 >/dev/null && lua5.1 /r/experiment.lua'` →
**P3-REF: 20 PASS, 0 FAIL, REF_EXIT=0** — output thật phiên 2026-11-16).

Toàn bộ code reference (copy nguyên văn, chỉ đổi header):

```lua
local S = {}

local function dist(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

-- Ramer-Douglas-Peucker, iterative (explicit stack — no recursion overflow at 5000 pts).
-- eps: perpendicular distance to chord (screen px). Keeps endpoints + corners.
function S.rdp(pts, eps)
    local n = #pts
    local out = {}
    if n == 0 then return out end
    if n <= 2 or eps <= 0 then
        for i = 1, n do out[i] = { x = pts[i].x, y = pts[i].y } end
        return out
    end
    local keep = { [1] = true, [n] = true }
    local stack = { { 1, n } }
    while #stack > 0 do
        local seg = table.remove(stack)
        local a, b = seg[1], seg[2]
        if b > a + 1 then
            local ax, ay = pts[a].x, pts[a].y
            local bx, by = pts[b].x, pts[b].y
            local dx, dy = bx - ax, by - ay
            local len2 = dx * dx + dy * dy
            local maxd, idx = -1, -1
            if len2 == 0 then
                for i = a + 1, b - 1 do
                    local d = dist(pts[i], pts[a])
                    if d > maxd then maxd, idx = d, i end
                end
            else
                local len = math.sqrt(len2)
                local c = bx * ay - by * ax
                for i = a + 1, b - 1 do
                    local d = math.abs(dy * pts[i].x - dx * pts[i].y + c) / len
                    if d > maxd then maxd, idx = d, i end
                end
            end
            if maxd > eps then
                keep[idx] = true
                stack[#stack + 1] = { a, idx }
                stack[#stack + 1] = { idx, b }
            end
        end
    end
    for i = 1, n do
        if keep[i] then out[#out + 1] = { x = pts[i].x, y = pts[i].y } end
    end
    return out
end

-- Centripetal Catmull-Rom (alpha=0.5) via Barry-Goldman pyramid.
-- Interpolates THROUGH every input point. max_sub clamp per segment (2..max_sub).
-- Duplicate-point segments (zero knot interval) fall back to linear.
function S.catmull_rom(pts, max_sub)
    max_sub = max_sub or 10
    local n = #pts
    local out = {}
    if n == 0 then return out end
    out[1] = { x = pts[1].x, y = pts[1].y }
    if n == 1 then return out end
    if n == 2 then
        out[2] = { x = pts[2].x, y = pts[2].y }
        return out
    end
    local P = { pts[1] }
    for i = 1, n do P[#P + 1] = pts[i] end
    P[#P + 1] = pts[n]
    for i = 1, n - 1 do
        local p0, p1, p2, p3 = P[i], P[i + 1], P[i + 2], P[i + 3]
        local d01, d12, d23 = dist(p0, p1), dist(p1, p2), dist(p2, p3)
        local sub = math.max(2, math.min(max_sub, math.ceil(d12 / 2)))
        if d01 == 0 or d12 == 0 or d23 == 0 then
            for j = 1, sub do
                local t = j / sub
                out[#out + 1] = { x = p1.x + (p2.x - p1.x) * t,
                                  y = p1.y + (p2.y - p1.y) * t }
            end
        else
            local t0 = 0
            local t1 = t0 + math.sqrt(d01) -- alpha=0.5: knot increment = |dP|^0.5
            local t2 = t1 + math.sqrt(d12)
            local t3 = t2 + math.sqrt(d23)
            for j = 1, sub do
                if j == sub then
                    out[#out + 1] = { x = p2.x, y = p2.y } -- snap exact endpoint
                else
                    local t = t1 + (t2 - t1) * j / sub
                    local a1x = ((t1 - t) * p0.x + (t - t0) * p1.x) / (t1 - t0)
                    local a1y = ((t1 - t) * p0.y + (t - t0) * p1.y) / (t1 - t0)
                    local a2x = ((t2 - t) * p1.x + (t - t1) * p2.x) / (t2 - t1)
                    local a2y = ((t2 - t) * p1.y + (t - t1) * p2.y) / (t2 - t1)
                    local a3x = ((t3 - t) * p2.x + (t - t2) * p3.x) / (t3 - t2)
                    local a3y = ((t3 - t) * p2.y + (t - t2) * p3.y) / (t3 - t2)
                    local b1x = ((t2 - t) * a1x + (t - t0) * a2x) / (t2 - t0)
                    local b1y = ((t2 - t) * a1y + (t - t0) * a2y) / (t2 - t0)
                    local b2x = ((t3 - t) * a2x + (t - t1) * a3x) / (t3 - t1)
                    local b2y = ((t3 - t) * a2y + (t - t1) * a3y) / (t3 - t1)
                    out[#out + 1] = {
                        x = ((t2 - t) * b1x + (t - t1) * b2x) / (t2 - t1),
                        y = ((t2 - t) * b1y + (t - t1) * b2y) / (t2 - t1),
                    }
                end
            end
        end
    end
    return out
end

function S.smooth(pts, eps, max_sub)
    return S.catmull_rom(S.rdp(pts, eps), max_sub)
end

return S
```

## 4. Số liệu ĐO ĐƯỢC (host Lua 5.1 alpine, 2026-11-16 — máy thật mới chốt fps)

| Phép đo | Kết quả |
|---|---|
| RDP ε=1, jitter ±1 xen kẽ 201 điểm | **giữ 201** (FAIL khử jitter — deviation 2>ε) → chọn ε=2 |
| RDP ε=2, jitter ±1 xen kẽ / random ±1 (301đ) | **2 / ≤6 điểm** — khử sạch |
| RDP ε=2, hook thật 5px + góc L | **GIỮ đỉnh** (không mất nét thật) |
| CR nội suy | sai số qua điểm gốc **< 1e-6**; không tự cắt trong đoạn (zigzag 5/20/60px) |
| Overshoot spline | worst **0.1215 × maxgap** / 1203 case → margin ceil(maxgap/3) phủ 100% (headroom 2.7×) |
| Stroke 5000 điểm (hình viết tay) | RDP ε=2 còn **594** đỉnh → path **4919** điểm → stamps **30866** (thô 30950 — **không nổ**, ≈1.0×) + 594 paintCircle |
| Thời gian smooth 5000 điểm | **~40ms/lần host Lua5.1** (LuaJIT máy nhanh hơn nhiều — VẪN phải cache §2.2 + đo fps máy) |
| Determinism | 2 lần chạy output **giống hệt từng điểm** |

## 5. Bẫy triển khai (đúc kết phiên này — đừng lặp)

1. **ε=1 không khử jitter ±1** (đo rồi) — khởi điểm ε=2; muốn mượt hơn nữa: tăng ε
   hoặc thêm centered 3-point average TRƯỚC rdp (fallback có chủ đích, KHÔNG mặc định;
   nhớ average làm lệch điểm → phải test lại H1/H2 + overshoot).
2. **paintCircle tọa độ NGUYÊN** — getPixelP pointer arithmetic cắt số thực (blitbuffer.lua:830);
   truyền float = lệch pixel. r NGUYÊN, r=0 → skip (w=1).
3. **Cache là BẮT BUỘC** không phải tối ưu tùy chọn — paintTo render lại mọi nét mỗi
   repaint; key = #pts:zoom:ox:oy; field `_smooth_cache` không bao giờ vào JSON
   (serialize/fromTable copy field tường minh — đã kiểm pagestore.lua:271/342).
4. **Smooth SAU drop-ngoài-khung** (H4) — đừng "sửa tiện" stroke_points_screen;
   cong mép là hạn chế đã chấp nhận, ghi TIETHUAT rev.4.
5. **Glyph KHÔNG smooth** (H5) — chỉ `_paint_stroke` đổi; cluster/bar/chip giữ nguyên.
6. Lua: pattern không `|` · `_()` phải `local _ = require("gettext")` · vòng for `_i`
   (smoothing thuần không gettext — tránh luôn) · `lfs.dir` 2 giá trị (không dùng ở đây).
7. Rect dirty w,h ≥ 1 + Geom đủ w/h (bẫy rect0×0) · transform floor +0.001 không đổi.
8. Không toast mới (H8) · log chỉ mã/đếm (H7) · probe là công cụ tạm ngoài plugin.
9. Verify cũ không vỡ (đã kiểm §2.4) — nếu check cũ FAIL khi code = mình đụng nhầm
   draw_segments/stroke_points_screen, xem lại chứ KHÔNG sửa ngưỡng check cũ.
10. Push chỉ để TEST; backup `.bak-<ngày push>` trước khi đè (quy tắc file); APK = M4 riêng.

## 6. Q3 PRESSURE — khảo sát sơ bộ ĐÃ XONG (đợt sau làm, đừng điều tra lại)

Chi tiết đầy đủ: plan P3 §1 + handover CONET §3 (BỔ SUNG 2026-11-16). Tóm tắt:
- Chỗ gãy: `base/ffi/input_android.lua` (bridge MotionEvent→EV_ABS) chỉ phát X/Y/TOOL_TYPE
  — **vứt pressure**. Hàm đọc `AMotionEvent_getPressure/getTouchMajor` **có sẵn ffi cdef**
  (android.lua:628–659) → không cần C/Kotlin.
- `input.lua` không cất pressure vào slot (`pressure_event` chỉ drop hover) → Q3 pressure
  = **2 sửa core nhỏ + build APK** (thuần Lua) — **duyệt riêng ranh giới core**.
- `slot.timev` ĐÃ CÓ mỗi frame SYN (input.lua:1098) → **speed-taper không cần core**;
  lưu taper sau reopen = thêm field `t` + sửa serialize/fromTable (duyệt schema riêng).
- Probe không-core đã viết sẵn (`probe-pressure.lua`, syntax OK) + chủ dự án ĐÃ ĐỒNG Ý
  push khi cắm máy (§0 bước 2). Kết quả probe quyết định: pressure thật → Q3 pressure;
  hằng số → speed-taper hoặc bỏ.
- Grep log `tool=` KHÔNG thấy pressure (log không in field đó) — đừng tốn thời gian.

## 7. Checklist máy P3 (sau push — chủ dự án chấm mắt + log)

P2c 6 mục trước (§0). Rồi: ① nét mượt thấy rõ (chữ tay + vòng, bút + ngón, zoom 1×/lớn)
② live không nhấp nháy/nhảy hình lúc nhấc tay (H1) ③ đầu nét + góc TRÒN ④ fps không lag
(nét dài 3–5s; nếu lag: kiểm cache hoạt động, giảm MAX_SUB/tăng ε — KHÔNG để live≠committed)
⑤ xoay không worse ⑥ undo/xoá/lưu/reopen giữ mượt + **md5 pagestrokes trước/sau KHỚP**
(H2) ⑦ regression 11 mục P2b + 6 mục P2c + glyph không đổi hình ⑧ bằng chứng log+file
(ảnh Tab8C stale — V3.6), grep NGAY mỗi lượt (keep.log xoay nhanh — V3.7), ghi `## [V3.8]`.

## 8. Gate + DoD (3 gate output thật + exit trước khi báo xong)

Lệnh copy-paste: handover CONET §6 (prototype ~278 · 6 verify pipefail · baseline 968/968
diff chỉ font-test upstream). Thêm: chạy lại `ref-smoothing/experiment.lua` nếu sửa
thuật toán (20 PASS). Cuối phiên: STATE header + nhật ký + TIETHUAT rev.4 + SFTP
(plan P3 + file này + CONET + TIETHUAT — sha256 khớp host↔sftp).

**Definition of done P3:** code đúng spec §2 (5 file, không core/schema/UX) · verify
~278 PASS 0 FAIL exit=0 · 6 verify GATE_EXIT=0 · baseline 968/968 · máy: P2c PASS +
checklist §7 PASS (chủ dự án xác nhận) + probe pressure có kết quả · ADB-TEST [V3.7]/[V3.8] ·
TIETHUAT rev.4 · STATE + SFTP. APK chờ M4 duyệt riêng.
