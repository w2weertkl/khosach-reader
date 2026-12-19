--[[--
viewlayer.lua — vẽ nét (đã lưu + đang vẽ) và CỤM NÚT NỔI + THANH CỠ NÉT lên trang sách.

Đăng ký làm view module của ReaderView (registerViewModule) → paintTo được
gọi SAU cùng trong ReaderView:paintTo → nét nằm trên nội dung trang.
KHÔNG sửa core; chỉ dùng API registerViewModule có sẵn.

Nét: tọa độ TRANG (pagestore) → qua view:pageToScreenTransform mỗi điểm →
vẽ đoạn bằng paintRect (cùng kỹ thuật canvas.lua của writenote).
Nét ĐANG VẼ (active) do inputadapter giữ → vẽ kèm để thấy nét ngay khi kéo.

CỤM NÚT (P2b — hợp đồng công tắc tổng):
  - Nút bút 56px mép phải = CÔNG TẮC TỔNG. Sáng (đen) khi writing=true (bất kể
    tool — đèn nguồn tính năng); tối (trắng viền đen) khi tắt. Vị trí ỔN ĐỊNH
    (không nhảy khi bật/tắt — layout cụm 2 nút cố định).
  - Nút tẩy 56px ngay DƯỚI nút bút — CHỈ hiện khi writing=true (tính năng con).
    Sáng khi tool=="eraser". Bấm = chuyển bút↔tẩy (không tự bật/tắt tính năng).
  - THANH CỠ 5 ô preset hàng NGANG nép TRÁI nút bút — CHỈ hiện khi writing=true:
    tool pen → cỡ bút PEN_WIDTHS {1,3,5,7,9} (chấm đặc tỉ lệ);
    tool eraser → cỡ tẩy ERASER_RADII {5,10,15,22,30} (vòng tròn rỗng tỉ lệ).
    Ô khớp chính xác giá trị hiện tại → đảo màu (nền đen, glyph trắng).
    P2c: chọn cỡ xong → thanh THU GỌN còn 1 ô (chip sát trái nút bút, nền đen,
    glyph cỡ HIỆN TẠI tỉ lệ theo giá trị thật kể cả giá trị lẻ); bấm chip → mở
    rộng lại 5 ô (kind "bar" ↔ "size",i).
  - Tọa độ lấy từ Screen hiện tại nên tự đúng khi xoay.

Host test được: các hàm thuần (cluster_rects/hit_ui/selected_cell/circle_points/
stroke_points_screen/draw_segments) không require ffi — Blitbuffer chỉ require
LAZY trong khi vẽ.

@module viettrang.viewlayer
--]]

local Pagestore = require("pagestore")
local Smoothing = require("smoothing")
local Taper = require("taper")

local Viewlayer = {}

Viewlayer.BUTTON_SIZE = 56 -- px màn hình (plan: nút 56px mép phải)
Viewlayer.BTN_GAP = 8      -- khoảng cách 2 nút
Viewlayer.BAR_CELL = 44    -- cạnh ô cỡ nét
Viewlayer.BAR_GAP = 4      -- khoảng cách các ô
Viewlayer.BAR_CELLS = 5
Viewlayer.PEN_WIDTHS = { 1, 3, 5, 7, 9 }       -- tọa độ trang (mặc định 3)
Viewlayer.ERASER_RADII = { 5, 10, 15, 22, 30 } -- bán kính tọa độ trang (mặc định 10)
-- P3 làm mượt nét (render-time — KHÔNG đổi dữ liệu): ε=2px MÀN HÌNH
-- (ε=1 ĐO ĐƯỢC KHÔNG khử jitter ±1 xen kẽ — xem ref-smoothing/experiment),
-- subdivision ≤10/đoạn. Chỉnh bằng mắt sau test máy (plan D7), không thêm setting.
Viewlayer.SMOOTH_EPS = 2.0
Viewlayer.SMOOTH_MAX_SUB = 10
-- S2: id nét NGÓN — khớp Inputadapter.TOUCH_ID ("viettrang-finger"); verify
-- kiểm nối 2 hằng. Nét bút id là số → không bao giờ khớp nhánh S2.
Viewlayer.FINGER_ID = "viettrang-finger"

-- =====================================================================
-- Hàm thuần (host test được)
-- =====================================================================

-- Kích thước màn hình hiện tại (xoay tự đúng). nil nếu không có Device.
function Viewlayer.screen_dims()
    local ok, Device = pcall(require, "device")
    if ok and Device and Device.screen then
        return { w = Device.screen:getWidth(), h = Device.screen:getHeight() }
    end
    return nil
end

-- Layout cụm nút + thanh. dims = {w,h} (mặc định Screen); size = cạnh nút;
-- writing = đang bật tính năng (quyết định thanh + nút tẩy có hiện không);
-- expanded = thanh mở rộng 5 ô (true/mặc định) hay thu gọn 1 ô chip (false) — P2c.
-- Nút bút giữ vị trí ổn định dù writing hay không (layout cụm 2 nút cố định).
-- Trả { pen=rect, erase=rect, bar={rect×5}|{rect×1}|nil } hoặc nil nếu không có dims.
function Viewlayer.cluster_rects(dims, size, writing, expanded)
    dims = dims or Viewlayer.screen_dims()
    if not dims or not dims.w or not dims.h then return nil end
    size = size or Viewlayer.BUTTON_SIZE
    local margin = 4
    local x = dims.w - size - margin
    local group_h = 2 * size + Viewlayer.BTN_GAP
    local pen_y = math.floor((dims.h - group_h) / 2)
    local pen = { x = x, y = pen_y, w = size, h = size }
    local erase = { x = x, y = pen_y + size + Viewlayer.BTN_GAP, w = size, h = size }
    local bar = nil
    if writing then
        bar = {}
        local by = pen_y + math.floor((size - Viewlayer.BAR_CELL) / 2)
        if expanded == false then
            -- P2c: chip 1 ô nép sát trái nút bút (vị trí ô phải nhất của thanh mở)
            bar[1] = { x = x - 8 - Viewlayer.BAR_CELL, y = by,
                       w = Viewlayer.BAR_CELL, h = Viewlayer.BAR_CELL }
        else
            local total = Viewlayer.BAR_CELLS * Viewlayer.BAR_CELL
                + (Viewlayer.BAR_CELLS - 1) * Viewlayer.BAR_GAP
            local bx = x - 8 - total
            for i = 1, Viewlayer.BAR_CELLS do
                bar[i] = {
                    x = bx + (i - 1) * (Viewlayer.BAR_CELL + Viewlayer.BAR_GAP),
                    y = by, w = Viewlayer.BAR_CELL, h = Viewlayer.BAR_CELL,
                }
            end
        end
    end
    return { pen = pen, erase = erase, bar = bar }
end

local function inside(r, x, y)
    return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

-- Hit-test cụm nút + thanh. Trả "pen" | "erase" | "size", index | "bar" | nil.
-- Nút tẩy + thanh CHỈ hit khi writing=true (tắt bút = tắt tính năng con).
-- P2c: thanh thu gọn → ô chip trả "bar" (bấm = mở rộng lại); mở rộng → "size",i.
-- Boundary: inclusive trái/trên, exclusive phải/dưới.
function Viewlayer.hit_ui(x, y, dims, size, writing, expanded)
    local c = Viewlayer.cluster_rects(dims, size, writing, expanded)
    if not c then return nil end
    if inside(c.pen, x, y) then return "pen" end
    if writing then
        if inside(c.erase, x, y) then return "erase" end
        if c.bar then
            if expanded == false then
                if inside(c.bar[1], x, y) then return "bar" end
            else
                for i, r in ipairs(c.bar) do
                    if inside(r, x, y) then return "size", i end
                end
            end
        end
    end
    return nil
end

-- Ô đang chọn = khớp CHÍNH XÁC giá trị hiện tại (spin cho giá trị lẻ → nil).
function Viewlayer.selected_cell(values, current)
    if type(values) ~= "table" or type(current) ~= "number" then return nil end
    for i, v in ipairs(values) do
        if v == current then return i end
    end
    return nil
end

-- P2c: đường kính chấm bút theo giá trị (kể cả giá trị lẻ spin 1–10), clamp 4–30px.
function Viewlayer.pen_dot_d(v)
    if type(v) ~= "number" then v = 3 end
    local d = math.floor(4 + (v - 1) / 8 * 26 + 0.5)
    if d < 4 then d = 4 elseif d > 30 then d = 30 end
    return d
end

-- P2c: bán kính vòng tẩy theo giá trị (kể cả giá trị lẻ spin 4–40), clamp 3–17px.
function Viewlayer.eraser_rr(v)
    if type(v) ~= "number" then v = 10 end
    local r = math.floor(4 + (v - 5) / 25 * 13 + 0.5)
    if r < 3 then r = 3 elseif r > 17 then r = 17 end
    return r
end

-- Đa giác n đỉnh xấp xỉ vòng tròn (khép kín) — vẽ glyph tẩy bằng draw_segments.
function Viewlayer.circle_points(cx, cy, r, n)
    n = n or 16
    local pts = {}
    for i = 0, n do
        local a = 2 * math.pi * i / n
        pts[#pts + 1] = {
            x = math.floor(cx + r * math.cos(a) + 0.5),
            y = math.floor(cy + r * math.sin(a) + 0.5),
        }
    end
    return pts
end

-- Vẽ 1 nét đã có tọa độ MÀN (pts) — đoạn nối bằng ô vuông (vẽ nét liền).
-- bb chỉ cần có paintRect (Blitbuffer thật hoặc stub host).
function Viewlayer.draw_segments(bb, pts, w, color)
    if type(pts) ~= "table" or #pts == 0 then return end
    w = math.max(1, math.floor(w or 1))
    local half = math.floor(w / 2)
    local function dot(x, y)
        bb:paintRect(x - half, y - half, w, w, color)
    end
    if #pts == 1 then
        dot(pts[1].x, pts[1].y)
        return
    end
    for i = 1, #pts - 1 do
        local x0, y0 = pts[i].x, pts[i].y
        local x1, y1 = pts[i + 1].x, pts[i + 1].y
        local dx, dy = x1 - x0, y1 - y0
        local steps = math.max(math.abs(dx), math.abs(dy))
        steps = steps < 1 and 1 or math.floor(steps)
        for s = 0, steps do
            local t = s / steps
            dot(math.floor(x0 + dx * t + 0.5), math.floor(y0 + dy * t + 0.5))
        end
    end
end

-- Q3: rasterizer TAPER — như draw_segments nhưng độ dày đổi theo `p` từng đoạn
-- (lerp p tuyến tính → mult → làm tròn ≥1). Bất biến Taper.apply: pts hoặc toàn
-- có p hoặc không — nhánh p nil → mult=1.0 (an toàn, không crash).
function Viewlayer.draw_segments_tapered(bb, pts, w, color)
    if type(pts) ~= "table" or #pts == 0 then return end
    w = math.max(1, math.floor(w or 1))
    local function width_at(p)
        local wi = math.floor(w * Taper.mult(p) + 0.5)
        if wi < 1 then wi = 1 end
        return wi
    end
    local function dot(x, y, wi)
        local half = math.floor(wi / 2)
        bb:paintRect(x - half, y - half, wi, wi, color)
    end
    if #pts == 1 then
        dot(pts[1].x, pts[1].y, width_at(pts[1].p))
        return
    end
    for i = 1, #pts - 1 do
        local x0, y0 = pts[i].x, pts[i].y
        local x1, y1 = pts[i + 1].x, pts[i + 1].y
        local p0, p1 = pts[i].p, pts[i + 1].p
        local dx, dy = x1 - x0, y1 - y0
        local steps = math.max(math.abs(dx), math.abs(dy))
        steps = steps < 1 and 1 or math.floor(steps)
        for s = 0, steps do
            local t = s / steps
            local p
            if p0 ~= nil and p1 ~= nil then p = p0 + (p1 - p0) * t end
            dot(math.floor(x0 + dx * t + 0.5), math.floor(y0 + dy * t + 0.5), width_at(p))
        end
    end
end

-- P3: renderer lõi nét mượt — stamp path (rasterizer CŨ) + cap/join TRÒN bằng
-- paintCircle đặc tại MỌI đỉnh sau-RDP (2 đầu nét + đỉnh giữ lại = bo góc gấp).
-- bb cần paintRect + paintCircle (Blitbuffer thật: blitbuffer.lua:2004 paintCircle
-- w=nil → w=r → ĐẶC). Tọa độ NGUYÊN (floor+0.5) — getPixelP dùng pointer arithmetic
-- → LuaJIT CẮT số thực (không round). Circle CHỈ khi r = floor(w/2) ≥ 2 (w ≥ 5):
-- nét mảnh w ≤ 3 (mặc định) cap 1px không phân biệt — bỏ cho nhẹ (perf frame).
function Viewlayer._render_smooth(bb, verts, path, w, color)
    Viewlayer.draw_segments(bb, path, w, color)
    local r = math.floor(w / 2)
    if r >= 2 then
        for _, v in ipairs(verts) do
            bb:paintCircle(math.floor(v.x + 0.5), math.floor(v.y + 0.5), r, color)
        end
    end
end

-- Q3: renderer mượt + TAPER — path/verts mang `p` (đã apply+smooth3 trước rdp).
-- Width mỗi đoạn = w×mult(lerp p) · circle theo width ĐỈNH (r=floor(w×mult(p)/2)≥2).
function Viewlayer._render_smooth_tapered(bb, verts, path, w, color)
    Viewlayer.draw_segments_tapered(bb, path, w, color)
    for _, v in ipairs(verts) do
        local r = math.floor(w * Taper.mult(v.p) / 2)
        if r >= 2 then
            bb:paintCircle(math.floor(v.x + 0.5), math.floor(v.y + 0.5), r, color)
        end
    end
end

-- P3: pipeline nét mượt ĐẦY ĐỦ — smooth(points màn) rồi render.
-- CẢ live lẫn committed đi qua đây (cùng input → cùng output → hợp đồng
-- "live == committed pixel"). bb cần paintRect + paintCircle.
function Viewlayer.draw_stroke(bb, pts, w, color)
    if type(pts) ~= "table" or #pts == 0 then return end
    w = math.max(1, math.floor(w or 1))
    local verts = Smoothing.rdp(pts, Viewlayer.SMOOTH_EPS)
    local path = Smoothing.catmull_rom(verts, Viewlayer.SMOOTH_MAX_SUB)
    Viewlayer._render_smooth(bb, verts, path, w, color)
end

-- S2 — làm mượt DISPLAY nét ngón: trung bình3 cửa sổ co dần ở2 đầu.
--   · điểm ĐẦU giữ nguyên (neo đúng vị trí chạm — không trôi điểm mở nét);
--   · đuôi = trung bình2 điểm cuối (KHÔNG lookahead → không lag khi kéo);
--   · n < 3 → trả nguyên (nét quá ngắn không có gì để lọc).
-- Paint-only: dữ liệu route/JSON KHÔNG đổi. O(1)/điểm — không lặp lại bài học
-- perf P3 (LIVE vẽ RDP+CR mỗi frame → "viết nhanh bị delay").
function Viewlayer.smooth3(pts)
    local n = #pts
    if n < 3 then return pts end
    local out = {}
    out[1] = { x = pts[1].x, y = pts[1].y, p = pts[1].p, v = pts[1].v }
    for i = 2, n - 1 do
        out[i] = { x = (pts[i - 1].x + pts[i].x + pts[i + 1].x) / 3,
                   y = (pts[i - 1].y + pts[i].y + pts[i + 1].y) / 3,
                   p = pts[i].p, v = pts[i].v }
    end
    out[n] = { x = (pts[n - 1].x + pts[n].x) / 2,
               y = (pts[n - 1].y + pts[n].y) / 2,
               p = pts[n].p, v = pts[n].v }
    return out
end

-- Trang hiện tại đang thấy (mảng). Paging → getCurrentPageList; reflow → 1 trang.
function Viewlayer.current_pages(view)
    if not view then return {} end
    if view.ui and view.ui.paging then
        if view.getCurrentPageList then
            local ok, pages = pcall(view.getCurrentPageList, view)
            if ok and type(pages) == "table" and #pages > 0 then return pages end
        end
        if view.state and view.state.page then return { view.state.page } end
        return {}
    end
    local doc = view.ui and view.ui.document
    if doc and doc.getCurrentPage then
        local ok, p = pcall(doc.getCurrentPage, doc)
        if ok and p then return { p } end
    end
    return {}
end

-- Tọa độ MÀN của 1 nét (bỏ điểm ngoài khung — pageToScreenTransform trả nil).
-- Q3: mang theo CẢ `p` (lực) lẫn `v` (speed) — KHÔNG mang thì taper chết
-- (render không bao giờ thấy data — bug "code đúng mà không hiệu lực").
function Viewlayer.stroke_points_screen(view, page, stroke)
    local out = {}
    if not view or not view.pageToScreenTransform or not stroke
        or type(stroke.points) ~= "table" then
        return out
    end
    for _, p in ipairs(stroke.points) do
        local ok, r = pcall(view.pageToScreenTransform, view, page,
            { x = p.x, y = p.y, w = 1, h = 1 })
        if ok and type(r) == "table" and r.x ~= nil and r.y ~= nil then
            table.insert(out, { x = r.x, y = r.y, p = p.p, v = p.v })
        end
    end
    return out
end

-- =====================================================================
-- View module (cần paintTo; registerViewModule tự gắn view/ui vào self)
-- =====================================================================

-- deps: get_state() · get_store() · active_strokes() · get_width()? ·
--       get_eraser_radius()? · button_size? · log_err?
function Viewlayer.new(deps)
    assert(type(deps) == "table", "viewlayer.new: deps table required")
    local v = { deps = deps }
    setmetatable(v, { __index = Viewlayer })
    return v
end

function Viewlayer:paintTo(bb, x, y)
    local ok, err = pcall(self._paint, self, bb, x, y)
    if not ok then
        local fn = self.deps.log_err
        if fn then pcall(fn, "paint:" .. tostring(err)) end
    end
end

function Viewlayer:_paint(bb, x, y)
    local Blitbuffer = require("ffi/blitbuffer")
    local view = self.view -- được registerViewModule gắn vào
    if not view then return end
    local st = self.deps.get_state()
    if not st then return end

    x, y = x or 0, y or 0

    -- 1) nét đã lưu của các trang đang thấy
    local store = self.deps.get_store()
    local pages = Viewlayer.current_pages(view)
    local page_set = {}
    for _, page in ipairs(pages) do
        page_set[page] = true
        local strokes = Pagestore.getStrokes(store, page)
        if strokes then
            for _, s in ipairs(strokes) do
                self:_paint_stroke(bb, view, page, s, x, y, Blitbuffer)
            end
        end
    end

    -- 2) nét ĐANG VẼ (chưa lift) — RAW như bản cũ (hợp đồng mới: settle khi commit)
    local active = self.deps.active_strokes and self.deps.active_strokes() or {}
    for _, s in ipairs(active) do
        if page_set[s.page] then
            self:_paint_stroke(bb, view, s.page, s, x, y, Blitbuffer, true)
        end
    end

    -- 3) cụm nút + thanh cỡ (hiện nút ≠ đang viết; thanh/nút tẩy chỉ khi viết)
    if st.button_visible then
        self:_paint_cluster(bb, st, x, y, Blitbuffer)
    end
end

function Viewlayer:_paint_stroke(bb, view, page, stroke, ox, oy, Blitbuffer, is_active)
    local pts = Viewlayer.stroke_points_screen(view, page, stroke)
    if #pts == 0 then return end
    local zoom = (view.state and view.state.zoom) or 1
    local w = math.max(1, math.floor((stroke.width or 3) * zoom + 0.5))
    -- tọa độ trang đã transform sang màn (view space) → cộng offset paint
    if ox ~= 0 or oy ~= 0 then
        for _, p in ipairs(pts) do
            p.x, p.y = p.x + ox, p.y + oy
        end
    end
    -- S2: cờ state.shrink + nét NGÓN → làm mượt (LIVE paint-only / COMMIT
    -- pre-smooth trước RDP). state nil (stub host chưa set) = coi như TẮT —
    -- hành vi y hệt cũ; production luôn có state (nilOrTrue = bật).
    local st = self.deps.get_state and self.deps.get_state()
    local smooth_on = st ~= nil and stroke.id == Viewlayer.FINGER_ID
        and st.shrink ~= false

    -- LIVE (đang vẽ): Q-B' (chủ dự án duyệt 2026-11-17 — kiểu NeoReader):
    -- THẤY LỰC NGAY — hình THÔ (không RDP/CR/circle mỗi frame — giữ perf P3) nhưng
    -- width theo lực `p` (apply → lerp từng điểm stamp). Nét không có data
    -- (ngón/nét cũ/chưa APK) → apply=false → draw_segments y hệt bản cũ.
    if is_active then
        -- S2 (ngón): smooth3 cửa sổ3 — neo điểm đầu, đuôi không lookahead.
        if smooth_on then pts = Viewlayer.smooth3(pts) end
        if Taper.apply(pts) then
            Viewlayer.draw_segments_tapered(bb, pts, w, Blitbuffer.COLOR_BLACK)
        else
            Viewlayer.draw_segments(bb, pts, w, Blitbuffer.COLOR_BLACK)
        end
        return
    end
    -- COMMITTED: Q3 taper (apply gắn `p` cho MỌI điểm — stroke không v → false,
    -- không đụng gì) → smooth PER-STROKE + cache (tính 1 lần, hit mọi frame sau).
    -- Key = #pts + zoom + offset paint + cờ S2 (đổi cờ → repaint tính lại).
    -- Field _smooth_cache KHÔNG vào JSON:
    -- serialize chỉ copy id/page/color/width/points, fromTable cũng chỉ copy field
    -- quen (pagestore). `v` bất biến trong nét đã commit → không cần vào key.
    local key = #pts .. ":" .. zoom .. ":" .. ox .. ":" .. oy
        .. (smooth_on and ":s" or "")
    local cache = stroke._smooth_cache
    local verts, path, tapered
    if cache and cache.key == key then
        verts, path, tapered = cache.verts, cache.path, cache.tapered
    else
        tapered = Taper.apply(pts)
        -- S2 (ngón): pre-smooth window3 TRƯỚC RDP → khử jitter/corners sắc
        -- của panel ngón; nét bút (id số) KHÔNG qua nhánh này — render nguyên xi.
        local src = smooth_on and Viewlayer.smooth3(pts) or pts
        verts = Smoothing.rdp(src, Viewlayer.SMOOTH_EPS)
        path = Smoothing.catmull_rom(verts, Viewlayer.SMOOTH_MAX_SUB)
        stroke._smooth_cache = { key = key, verts = verts, path = path,
                                 tapered = tapered }
    end
    if tapered then
        Viewlayer._render_smooth_tapered(bb, verts, path, w, Blitbuffer.COLOR_BLACK)
    else
        Viewlayer._render_smooth(bb, verts, path, w, Blitbuffer.COLOR_BLACK)
    end
end

-- Glyph bút chì: đường chéo + đầu nhọn (đủ nhận ra, không cần icon ngoài).
function Viewlayer:_paint_pen_glyph(bb, r, fg, Blitbuffer)
    local pad = math.floor(r.w * 0.26)
    local thick = math.max(2, math.floor(r.w / 9))
    Viewlayer.draw_segments(bb, {
        { x = r.x + pad, y = r.y + r.h - pad },
        { x = r.x + r.w - pad, y = r.y + pad },
    }, thick, fg)
    bb:paintRect(r.x + r.w - pad - math.floor(thick / 2),
                 r.y + pad - math.floor(thick / 2),
                 thick, thick, fg)
end

-- Glyph cục tẩy: khối chữ nhật + đường chéo phân cách (mặt tẩy nghiêng).
function Viewlayer:_paint_eraser_glyph(bb, r, fg, Blitbuffer)
    local pad = math.floor(r.w * 0.24)
    local thick = math.max(2, math.floor(r.w / 12))
    local x0, y0 = r.x + pad, r.y + pad
    local w, h = r.w - 2 * pad, r.h - 2 * pad
    -- thân tẩy (viền rỗng bằng 4 cạnh)
    Viewlayer.draw_segments(bb, {
        { x = x0, y = y0 }, { x = x0 + w, y = y0 },
        { x = x0 + w, y = y0 + h }, { x = x0, y = y0 + h }, { x = x0, y = y0 },
    }, thick, fg)
    -- đường chéo phân cách mặt tẩy
    Viewlayer.draw_segments(bb, {
        { x = x0, y = y0 + math.floor(h * 0.6) },
        { x = x0 + math.floor(w * 0.6), y = y0 },
    }, thick, fg)
end

function Viewlayer:_paint_cluster(bb, st, ox, oy, Blitbuffer)
    local size = self.deps.button_size or Viewlayer.BUTTON_SIZE
    local c = Viewlayer.cluster_rects(Viewlayer.screen_dims(), size, st.writing, st.bar_expanded)
    if not c then return end

    -- nút bút = đèn nguồn tính năng: sáng khi writing (bất kể tool)
    local pen = { x = c.pen.x + ox, y = c.pen.y + oy, w = c.pen.w, h = c.pen.h }
    local bg, fg
    if st.writing then
        bg, fg = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    else
        bg, fg = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK
    end
    bb:paintRect(pen.x, pen.y, pen.w, pen.h, bg)
    if not st.writing then
        bb:paintBorder(pen.x, pen.y, pen.w, pen.h, 2, Blitbuffer.COLOR_BLACK)
    end
    self:_paint_pen_glyph(bb, pen, fg, Blitbuffer)

    -- nút tẩy + thanh cỡ: CHỈ khi đang viết (tính năng con)
    if not st.writing then return end

    local er = { x = c.erase.x + ox, y = c.erase.y + oy, w = c.erase.w, h = c.erase.h }
    local er_lit = st.tool == "eraser"
    local ebg, efg
    if er_lit then
        ebg, efg = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    else
        ebg, efg = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK
    end
    bb:paintRect(er.x, er.y, er.w, er.h, ebg)
    if not er_lit then
        bb:paintBorder(er.x, er.y, er.w, er.h, 2, Blitbuffer.COLOR_BLACK)
    end
    self:_paint_eraser_glyph(bb, er, efg, Blitbuffer)

    -- thanh cỡ: 5 ô preset (mở rộng) hoặc 1 ô chip cỡ hiện tại (thu gọn — P2c)
    if not c.bar then return end
    local is_pen = st.tool ~= "eraser"
    local values = is_pen and Viewlayer.PEN_WIDTHS or Viewlayer.ERASER_RADII
    local current
    if is_pen then
        current = self.deps.get_width and self.deps.get_width() or 3
    else
        current = self.deps.get_eraser_radius and self.deps.get_eraser_radius() or 10
    end
    local collapsed = st.bar_expanded == false
    local sel = Viewlayer.selected_cell(values, current)
    for i, cell in ipairs(c.bar) do
        local r = { x = cell.x + ox, y = cell.y + oy, w = cell.w, h = cell.h }
        -- chip: luôn đảo màu + glyph cỡ HIỆN TẠI (kể cả giá trị lẻ);
        -- ô mở rộng: đảo màu khi khớp chính xác preset
        local selected = collapsed or (i == sel)
        local v = collapsed and current or values[i]
        local cbg = selected and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
        local cfg = selected and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
        bb:paintRect(r.x, r.y, r.w, r.h, cbg)
        bb:paintBorder(r.x, r.y, r.w, r.h, 2, Blitbuffer.COLOR_BLACK)
        local cx = r.x + math.floor(r.w / 2)
        local cy = r.y + math.floor(r.h / 2)
        if is_pen then
            -- chấm đặc, đường kính tỉ lệ giá trị (clamp 4–30px)
            Viewlayer.draw_segments(bb, { { x = cx, y = cy } }, Viewlayer.pen_dot_d(v), cfg)
        else
            -- vòng tròn rỗng, bán kính tỉ lệ giá trị (clamp 3–17px)
            Viewlayer.draw_segments(bb,
                Viewlayer.circle_points(cx, cy, Viewlayer.eraser_rr(v), 16), 2, cfg)
        end
    end
end

return Viewlayer
