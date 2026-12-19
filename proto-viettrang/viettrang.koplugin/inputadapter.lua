--[[--
inputadapter.lua — chiếm input KHI ĐANG VIẾT (bút + ngón tay) + chế độ TẨY (P2b).

Hai kênh, không đụng core:
  1. Stylus callback (Input:registerStylusCallback) — bút/eraser/highlighter:
     NUỐT trọn (trả true → slot loại khỏi GestureDetector → không lật trang).
     Ngón tay lọt qua routeStylusEvents (slot == pen_slot) → lọc tool → trả false.
  2. Touch zones fullscreen trên ReaderUI (registerTouchZones) — ngón tay:
     touch/pan/pan_release vẽ; tap/swipe/hold*/double_tap bị NUỐT khi đang viết
     (không lật trang, không bôi đen). Zone của mình mang `overrides` = MỌI zone
     đang có trên ui._zones (đặt handler mình TRƯỚC mọi zone đọc sách — depgraph:
     addNodeDep(zone_cua_họ, zone_của_mình) → serialize ra mình trước).

Chỉ đăng ký khi bật viết hoặc nút hiện; gỡ khi tắt → trả nguyên hành vi đọc sách cũ.

CỤM NÚT + THANH CỠ (P2b — công tắc tổng):
  - hit_ui(x,y) → "pen" | "erase" | "size",index. Action CHỈ ở DOWN (1 lần/contact):
    pen → toggle_writing (CÔNG TẮC TỔNG bật/tắt cả tính năng);
    erase → toggle_eraser (chuyển bút↔tẩy, chỉ khi đang viết);
    size → pick_size(index) (main áp preset theo tool hiện tại).
    Mọi event sau của cùng contact chỉ nuốt (kể cả trượt ra khỏi cụm).
  - Width/radius CHỐT TẠI DOWN (get_width/get_eraser_radius) — đổi cỡ giữa nét
    không ảnh hưởng nét đang vẽ; nét cũ giữ độ dày đã lưu.

CHẾ ĐỘ TẨY (writing=true):
  - tool=="eraser": cả ngón lẫn bút chà → XOÁ nét (erase_at), không tạo nét mới.
  - Ngòi tẩy vật lý (TOOL_ERASER): luôn xoá khi writing=true kể cả mode bút.
  - writing=false: ngòi tẩy KHÔNG làm gì (trả false — đọc bình thường).
  - Save xoá MỘT lần khi kết thúc contact (on_erase_end) — không lưu mỗi frame.

Tọa độ: luôn qua view:screenToPageTransform → tọa độ TRANG (xem pagestore).
Nét đang vẽ (active) do viewlayer vẽ kèm — nên adapter exposing active_strokes().
Không ghi log nội dung sách — chỉ log mã lỗi/đếm.

@module viettrang.inputadapter
--]]

local Pagestore = require("pagestore")
local Taper = require("taper")

local Inputadapter = {}

local TOOL_PEN, TOOL_ERASER, TOOL_HIGHLIGHTER = 1, 2, 3 -- Input.TOOL_TYPE_*
local TOUCH_ID = "viettrang-finger" -- id cố định cho route ngón tay

-- S3 — HOÃN CỤM (chủ dự án duyệt 2026-11-26): nét ngón nhấc tay CHƯA render —
-- đưa vào hàng đợi `pending` (vẫn vẽ THÔ như live). Mỗi hoạt động → bump hẹn giờ;
-- khi không còn nét nào đang vẽ mà0.3s không có hoạt động → flush: render cả cụm
-- (áp S2 thu nhỏ2× + smooth), mỗi nét vẫn TÁCH RIÊNG (không gộp).
Inputadapter.IDLE_FLUSH = 0.3 -- giây

-- S2 — HỆ SỐ THU NHỎ (duyệt 2026-11-26 vòng2): 2× làm VỠ nét khi viết nhiều
-- (mỗi nét co quanh neo riêng → khe hở giữa nét giãn ra) → chủ dự án chốt
-- giảm ~10% (khoảng 8–12%). Width GIỮ NGUYÊN (không trừ bậc).
Inputadapter.SHRINK_SCALE = 0.9

Inputadapter.STROKE = { color = 0x000000, width = 3 } -- tọa độ trang (page units)
Inputadapter.ERASER_RADIUS_DEFAULT = 10 -- tọa độ trang

-- Zone mình đăng ký (fullscreen) — verify đọc trực tiếp từ bảng này.
Inputadapter.ZONES = {
    { id = "viettrang_touch",         ges = "touch" },
    { id = "viettrang_pan",           ges = "pan" },
    { id = "viettrang_pan_release",   ges = "pan_release" },
    { id = "viettrang_tap",           ges = "tap" },
    { id = "viettrang_swipe",         ges = "swipe" },
    { id = "viettrang_hold",          ges = "hold" },
    { id = "viettrang_hold_pan",      ges = "hold_pan" },
    { id = "viettrang_hold_release",  ges = "hold_release" },
    { id = "viettrang_double_tap",    ges = "double_tap" },
}
local OWN_IDS = {}
for _, z in ipairs(Inputadapter.ZONES) do
    OWN_IDS[z.id] = true
end
Inputadapter.OWN_IDS = OWN_IDS

-- =====================================================================
-- Tạo adapter. deps:
--   ui           ReaderUI (registerTouchZones/unRegisterTouchZones/_zones)
--   input        Device.input (registerStylusCallback)
--   view         ReaderView (screenToPageTransform)
--   get_state    function -> mode state (writing / button_visible / tool)
--   store        pagestore table HOẶC function() -> store (lazy load từ main)
--   on_commit    function(page)  — nét đã lưu vào store → main autosave
--   bump_idle    function()      — S3: có hoạt động → reset hẹn giờ render cụm0.3s
--   on_dirty     function(page, rect_page) — rect tọa độ TRANG (w/h ≥ 1) → repaint
--   hit_ui       function(x, y) -> "pen"|"erase"|"size",index|nil (viewlayer)
--   toggle_writing function() — nút bút = CÔNG TẮC TỔNG (main toggleWriting)
--   toggle_eraser  function() — nút tẩy = chuyển bút↔tẩy (chỉ khi đang viết)
--   toggle_bar     function() — P2c: chip cỡ = đảo thu gọn/mở rộng thanh
--   pick_size      function(index) — ô cỡ thứ index (main áp preset theo tool)
--   get_width      function() -> number (độ dày nét hiện tại, chốt lúc DOWN)
--   get_eraser_radius function() -> number (bán kính tẩy hiện tại, chốt lúc DOWN)
--   erase_at       function(page, x, y, r) -> count (xoá nét, trả số nét đã xoá)
--   on_erase_end   function(count) — kết thúc contact xoá → main save + notify
--   notify       function(msg) optional
--   log_err      function(msg) optional (mặc định nuốt — host test không cần logger)
-- =====================================================================
function Inputadapter.new(deps)
    assert(type(deps) == "table", "inputadapter.new: deps table required")
    local a = {
        deps = deps,
        zones_registered = false,
        _zones = nil,
        _stylus_cb = nil,
        _stylus_prev = nil,
        touch_route = Pagestore.newRoute(),
        pen_routes = {}, -- [slot] = route
        _pen = {},       -- [slot] = { id, btn, erase } — theo contact bút
        _erase_touch = nil, -- { radius, count } — contact xoá ngón tay
        pending = {},    -- S3: nét ngón đã nhấc tay, CHỜ render (idle0.3s)
        _idle_strikes = 0, -- S3: số nhịp idle liên tiếp bị guard chặn (≥2 → force)
    }
    setmetatable(a, { __index = Inputadapter })
    return a
end

local function call_opt(fn, ...)
    if fn then
        local ok, err = pcall(fn, ...)
        if not ok then return false, err end
    end
    return true
end

function Inputadapter:_err(msg)
    local fn = self.deps.log_err
    if fn then pcall(fn, tostring(msg)) end
end

function Inputadapter:_notify(msg)
    local fn = self.deps.notify
    if fn then pcall(fn, tostring(msg)) end
end

-- Độ dày nét hiện tại (main cache; fallback 3 nếu nil/hỏng/lỗi).
function Inputadapter:_width()
    local fn = self.deps.get_width
    if fn then
        local ok, w = pcall(fn)
        if ok and type(w) == "number" and w >= 1 then return w end
    end
    return Inputadapter.STROKE.width
end

-- Bán kính tẩy hiện tại (main cache; fallback 10 nếu nil/hỏng/lỗi).
function Inputadapter:_radius()
    local fn = self.deps.get_eraser_radius
    if fn then
        local ok, r = pcall(fn)
        if ok and type(r) == "number" and r >= 1 then return r end
    end
    return Inputadapter.ERASER_RADIUS_DEFAULT
end

-- =====================================================================
-- screen → page (tọa độ TRANG). nil nếu không transform được.
-- =====================================================================
function Inputadapter:_to_page(x, y)
    local view = self.deps.view
    if not view or not view.screenToPageTransform then return nil end
    local ok, pos = pcall(view.screenToPageTransform, view, { x = x, y = y })
    if not ok or type(pos) ~= "table" then return nil end
    if pos.page == nil or pos.x == nil or pos.y == nil then return nil end
    return pos
end

-- =====================================================================
-- Nét đã vẽ xong (≥ 2 điểm) → vào store + báo repaint + autosave.
-- Nét 1 điểm (tap/chạm nhẹ) → BỎ (không tạo chấm oan).
-- =====================================================================
function Inputadapter:_store()
    local s = self.deps.store
    if type(s) == "function" then return s() end -- lazy load từ main
    return s
end

-- ==== S2 — thu nhỏ nét NGÓN (chủ dự án duyệt 2026-11-26) =======================
-- Neo tại điểm chạm ĐẦU (points[1]): p' = p0 + (p − p0) × SHRINK_SCALE — p0
-- BẤT BIẾN. Thuần — host test được. CHỈ gọi cho id == TOUCH_ID khi cờ bật.

function Inputadapter.shrink_points(pts)
    local p0 = pts[1]
    local k = Inputadapter.SHRINK_SCALE
    local out = { { x = p0.x, y = p0.y, p = p0.p, v = p0.v } }
    for i = 2, #pts do
        local p = pts[i]
        out[i] = { x = p0.x + (p.x - p0.x) * k,
                   y = p0.y + (p.y - p0.y) * k,
                   p = p.p, v = p.v }
    end
    return out
end

function Inputadapter:_commit(stroke)
    if type(stroke) ~= "table" or type(stroke.points) ~= "table" then return false end
    if #stroke.points < 2 then return false end

    -- S2 — thu nhỏ nét NGÓN tại đây (TRƯỚC khi vào store — dữ liệu lưu là bản
    -- đã thu, tẩy/undo/smoothing/save đều thấy đúng thứ user thấy lúc nhấc).
    -- Cờ state.shrink (mode): bật lại mỗi lần mở pen, tắt được từ menu; nil = bật.
    local orig_points, orig_width = stroke.points, stroke.width
    local st = self.deps.get_state and self.deps.get_state()
    if stroke.id == TOUCH_ID and st and st.shrink ~= false then
        stroke.points = Inputadapter.shrink_points(orig_points)
    end

    local store = self:_store()
    local ok, err = Pagestore.addStroke(store, stroke.page, stroke)
    if not ok then
        self:_err("addStroke:" .. tostring(err))
        return false
    end
    call_opt(self.deps.on_commit, stroke.page)
    -- Dirty dùng bbox NÉT GỐC (không phải bản thu): bản thu luôn nằm bên trong
    -- bbox gốc (mọi điểm mới = trung điểm p0–pi, lồi → trong bbox cũ) →
    -- 1 lần repaint phủ CẢ vùng pixel nét live cũ lẫn nét nhỏ mới.
    self:_dirty_points(orig_points, stroke.page, orig_width)
    return true
end

-- Báo vùng bẩn (bbox của các điểm, tọa độ trang, w/h ≥ 1).
-- P3: margin có thêm overshoot spline khi điểm thưa — maxgap/3 (đo thật: overshoot
-- worst 0.1215×maxgap / 1203 case → ceil(maxgap/3) phủ 100%, headroom ~2.7×;
-- xem HANDOVER-VIETTRANG-P3-SMOOTHING.md §2.3). maxgap tính trong CÙNG vòng bbox.
-- Q3: width dùng width LỚN NHẤT (× max_mult speed) — nét không `v` → max_mult=1
-- → GIỐNG CŨ từng byte (check cũ giữ nguyên).
function Inputadapter:_dirty_points(points, page, width)
    if type(points) ~= "table" or #points == 0 then return end
    local minx, miny = points[1].x, points[1].y
    local maxx, maxy = minx, miny
    local prevx, prevy = minx, miny
    local maxgap2 = 0
    for _, p in ipairs(points) do
        if p.x < minx then minx = p.x end
        if p.x > maxx then maxx = p.x end
        if p.y < miny then miny = p.y end
        if p.y > maxy then maxy = p.y end
        local dx, dy = p.x - prevx, p.y - prevy
        local d2 = dx * dx + dy * dy
        if d2 > maxgap2 then maxgap2 = d2 end
        prevx, prevy = p.x, p.y
    end
    local wmax = (width or Inputadapter.STROKE.width) * Taper.max_mult(points)
    local m = math.ceil(wmax / 2) + 2
        + math.ceil(math.sqrt(maxgap2) / 3)
    local rect = {
        x = minx - m,
        y = miny - m,
        w = math.max(1, (maxx - minx) + m * 2),
        h = math.max(1, (maxy - miny) + m * 2),
    }
    call_opt(self.deps.on_dirty, page, rect)
end

-- Nét đang vẽ (cho viewlayer vẽ live).
-- S3: gồm CẢ nét `pending` (đã nhấc, chờ idle0.3s để render) — vẽ THÔ (is_active)
-- tới khi flush → lúc đó _commit đẩy vào store (áp S2) và bbox gốc dọn sạch pixel.
function Inputadapter:active_strokes()
    local out = {}
    for _, s in ipairs(self.pending) do
        table.insert(out, s)
    end
    if self.touch_route.active then
        table.insert(out, self.touch_route.active)
    end
    for _, r in pairs(self.pen_routes) do
        if r.active then table.insert(out, r.active) end
    end
    return out
end

-- S3 — render cả cụm: commit từng nét pending (áp S2 thu nhỏ/mượt trong _commit).
-- Guard: còn nét "ĐANG VẼ" → chưa flush. NHƯNG nếu bị guard chặn 2 nhịp idle
-- liên tiếp (≈0.6s không có event nào) → nét đó là RÁC (ACTION_CANCEL / mất
-- release) → đóng CƯỠNG BỨC coi như đã nhấc rồi flush — không bao giờ kẹt.
-- Mọi gesture reset _idle_strikes (xem handle_gesture) — đang vẽ thật thì
-- strike luôn về0 trước khi đủ2.
-- Trả true nếu có commit.
function Inputadapter:flush_pending()
    if self.touch_route.active then
        self._idle_strikes = (self._idle_strikes or 0) + 1
        if self._idle_strikes < 2 then return false end
        local _, _, s = Pagestore.route(self.touch_route, "up", { id = TOUCH_ID })
        if s and #s.points >= 2 then
            table.insert(self.pending, s) -- giữ phần đã vẽ (không mất nét)
        end
    end
    self._idle_strikes = 0
    if #self.pending == 0 then return false end
    while #self.pending > 0 do
        local st2 = table.remove(self.pending, 1)
        self:_commit(st2) -- <2 điểm → bỏ (y hệt hành vi cũ)
    end
    return true
end

-- S3: còn việc phải render (pending) hoặc nghi active rác? → main hẹn lại nhịp.
function Inputadapter:has_work()
    return #self.pending > 0 or self.touch_route.active ~= nil
end

-- Kết thúc mọi contact xoá dở (save + notify qua on_erase_end) + hạ cờ cụm nút.
function Inputadapter:_end_erase_contacts()
    if self._erase_touch then
        call_opt(self.deps.on_erase_end, self._erase_touch.count)
        self._erase_touch = nil
    end
    for _, rec in pairs(self._pen) do
        if rec.erase then
            call_opt(self.deps.on_erase_end, rec.erase.count)
        end
    end
    self._pen = {}
    self._btn_contact = nil
end

-- Đổi trang giữa chừng → đóng nét dở + kết thúc xoá dở (không giữ qua trang).
-- S3: render nốt cụm đang hoãn (sang trang = chốt, không giữ pending qua trang).
function Inputadapter:page_changed()
    self:_end_erase_contacts()
    Pagestore.route(self.touch_route, "cancel", {})
    for _, r in pairs(self.pen_routes) do
        Pagestore.route(r, "cancel", {})
    end
    self:flush_pending()
end

-- Action cụm nút — CHỈ gọi ở DOWN (1 lần/contact). pcall từng action (fail-open).
function Inputadapter:_cluster_action(kind, idx)
    if kind == "pen" then
        if self.deps.toggle_writing then pcall(self.deps.toggle_writing) end
    elseif kind == "erase" then
        if self.deps.toggle_eraser then pcall(self.deps.toggle_eraser) end
    elseif kind == "bar" then
        if self.deps.toggle_bar then pcall(self.deps.toggle_bar) end
    elseif kind == "size" and idx then
        if self.deps.pick_size then pcall(self.deps.pick_size, idx) end
    end
end

-- Một frame xoá (stylus): erase_at + cộng count. Nuốt trọn.
function Inputadapter:_stylus_erase_frame(key, id, slot)
    local rec = self._pen[key]
    local er = rec and rec.erase
    if not er or rec.id ~= id then
        if er then call_opt(self.deps.on_erase_end, er.count) end
        er = { radius = self:_radius(), count = 0 }
        self._pen[key] = { id = id, erase = er }
    end
    local pos = self:_to_page(slot.x, slot.y)
    if pos and self.deps.erase_at then
        local ok, n = pcall(self.deps.erase_at, pos.page, pos.x, pos.y, er.radius)
        if ok and type(n) == "number" then er.count = er.count + n end
    end
    return true
end

-- =====================================================================
-- 1. STYLUS (bút) — callback nhận (input, slot) mỗi frame SYN.
--    Trả true = nuốt slot (không lật trang bằng bút khi đang viết).
-- =====================================================================

-- Q3 speed-taper: vận tốc MÀN (px/s) giữa điểm append trước (rec.prev_*) và
-- slot hiện tại. slot.timev = fts number (ui/time — FTS_PRECISION=1e6, µs) →
-- dt = delta/1e6 giây (không require ui/time — host verify không có ffi).
-- dt < 0.5ms (event trùng đồng hồ) / dữ liệu thiếu / dist=0 → nil → render carry.
function Inputadapter._point_speed(rec, slot)
    local tv1, tv2 = rec.prev_tv, slot.timev
    if type(tv1) ~= "number" or type(tv2) ~= "number" then return nil end
    if type(rec.prev_sx) ~= "number" or type(rec.prev_sy) ~= "number"
        or type(slot.x) ~= "number" or type(slot.y) ~= "number" then
        return nil
    end
    local dt = (tv2 - tv1) / 1e6
    if dt < 0.0005 then return nil end
    local dx = slot.x - rec.prev_sx
    local dy = slot.y - rec.prev_sy
    return Taper.sanitize_v(math.sqrt(dx * dx + dy * dy) / dt)
end

function Inputadapter:handle_slot(slot)
    local st = self.deps.get_state()
    if not st then return false end

    local tool = slot and slot.tool
    if tool ~= TOOL_PEN and tool ~= TOOL_ERASER and tool ~= TOOL_HIGHLIGHTER then
        return false -- ngón tay / tool lạ → để gesture xử lý
    end

    local key = slot.slot or 0
    local id = slot.id
    local up = id == nil or id < 0
    local rec = self._pen[key]
    local is_down = not up and (rec == nil or rec.id ~= id)

    -- contact ĐANG bấm cụm nút bằng bút → nuốt (không vẽ, không lật trang);
    -- action CHỈ xảy ra 1 lần ở DOWN (không lặp theo frame).
    if rec and rec.btn then
        if up then
            self._pen[key] = nil
            return true
        end
        if rec.id == id then
            return true -- cùng contact đang bấm nút (kéo đi vẫn nuốt)
        end
        self._pen[key] = nil -- contact MỚI (id khác) → xử lý như down bên dưới
    end

    if up then
        if rec and rec.erase then
            call_opt(self.deps.on_erase_end, rec.erase.count)
        end
        self._pen[key] = nil
        if not st.writing then return false end
        -- nhấc bút trong chế độ tẩy → đã kết thúc contact xoá, nuốt
        if tool == TOOL_ERASER or st.tool == "eraser" then return true end
    elseif is_down then
        -- id đổi giữa chừng mà contact cũ đang xoá → kết thúc trước
        if rec and rec.erase then
            call_opt(self.deps.on_erase_end, rec.erase.count)
        end
        local kind, idx
        if st.button_visible and self.deps.hit_ui then
            kind, idx = self.deps.hit_ui(slot.x, slot.y)
        end
        if kind then
            self._pen[key] = { id = id, btn = true }
            self:_cluster_action(kind, idx)
            return true
        end
        self._pen[key] = { id = id }
    end

    if not st.writing then return false end

    -- NHÁNH TẨY (trước nhánh vẽ): ngòi tẩy vật lý HOẶC mode tẩy.
    -- writing=false đã return false ở trên → ngòi tẩy không làm gì khi tắt bút.
    if tool == TOOL_ERASER or st.tool == "eraser" then
        return self:_stylus_erase_frame(key, id, slot)
    end

    local route = self.pen_routes[key]
    if not route then
        route = Pagestore.newRoute()
        self.pen_routes[key] = route
    end

    -- phân loại down/move/up
    local kind
    if up then
        kind = "up"
    elseif route.active then
        kind = "move"
    else
        kind = "down"
    end

    -- id đổi giữa chừng (mất up) → đóng nét cũ trước rồi down mới
    if kind == "move" and route.active and route.active.id ~= slot.id then
        local _, _, old = Pagestore.route(route, "up", { id = route.active.id })
        if old then self:_commit(old) end
        kind = "down"
    end

    local ev = { color = Inputadapter.STROKE.color, width = self:_width() }
    if kind == "up" then
        -- slot.id đã là -1 khi nhấc → route "up" so với id ĐÃ LƯU lúc down
        ev.id = route.active and route.active.id or slot.id
    else
        ev.id = slot.id
        local pos = self:_to_page(slot.x, slot.y)
        if not pos then
            Pagestore.route(route, "cancel", {})
            return true -- đang viết + tool bút → vẫn nuốt
        end
        ev.page = pos.page
        ev.x = pos.x
        ev.y = pos.y
    end

    local n_before = route.active and #route.active.points or 0
    local action, _, stroke = Pagestore.route(route, kind, ev)

    -- Q3: ghi dữ liệu cho điểm VỪA append (kênh stylus luôn có slot):
    --   `p` = lực MotionEvent 0–1 (ưu tiên, kiểu NeoReader — cần APK core mới);
    --   `v` = speed px/s (fallback khi chưa có pressure).
    -- Điểm ĐẦU: có `p` (lực ở down) nhưng KHÔNG `v` (chưa có đoạn trước);
    -- append bị filter (dist<2) → KHÔNG update prev (v span tới điểm kế tiếp).
    local rec2 = self._pen[key]
    if rec2 and kind ~= "up" and route.active and ev.x ~= nil then
        if action == "start" or action == "restart" then
            rec2.prev_sx, rec2.prev_sy, rec2.prev_tv = slot.x, slot.y, slot.timev
            local pr = Taper.sanitize_p(slot.pressure)
            if pr then
                route.active.points[#route.active.points].p = pr
            end
        elseif action == "extend" and #route.active.points > n_before then
            local pt = route.active.points[#route.active.points]
            local pr = Taper.sanitize_p(slot.pressure)
            if pr then pt.p = pr end
            local v = Inputadapter._point_speed(rec2, slot)
            if v then pt.v = v end
            rec2.prev_sx, rec2.prev_sy, rec2.prev_tv = slot.x, slot.y, slot.timev
        end
    end

    if action == "restart" and stroke then
        self:_commit(stroke) -- nét cũ bị mất up → vẫn lưu
    elseif action == "finish" and stroke then
        self:_commit(stroke)
    elseif (action == "start" or action == "extend") and stroke then
        self:_dirty_points({ stroke.points[#stroke.points] }, stroke.page, stroke.width)
    end
    return true
end

-- =====================================================================
-- Chế độ TẨY bằng NGÓN (touch zones) — không tạo nét, chỉ xoá + nuốt.
-- =====================================================================
function Inputadapter:_touch_erase(ges_type, pos)
    local er = self._erase_touch
    local function frame()
        if not er or not pos then return end
        local p = self:_to_page(pos.x, pos.y)
        if not p then return end
        if self.deps.erase_at then
            local ok, n = pcall(self.deps.erase_at, p.page, p.x, p.y, er.radius)
            if ok and type(n) == "number" then er.count = er.count + n end
        end
    end
    if ges_type == "touch" then
        if er then call_opt(self.deps.on_erase_end, er.count) end
        er = { radius = self:_radius(), count = 0 }
        self._erase_touch = er
        frame()
    elseif ges_type == "pan" or ges_type == "hold_pan" then
        if not er then
            er = { radius = self:_radius(), count = 0 }
            self._erase_touch = er
        end
        frame()
    elseif ges_type == "pan_release" or ges_type == "hold_release"
        or ges_type == "tap" or ges_type == "swipe" or ges_type == "double_tap" then
        if er then
            call_opt(self.deps.on_erase_end, er.count)
            self._erase_touch = nil
        end
    end
    -- hold: giữ nguyên contact xoá (chưa nhấc tay)
    return true
end

-- =====================================================================
-- 2. TOUCH ZONES (ngón tay) — handler zone. Trả true = nuốt gesture.
--    Chỉ vẽ khi đang viết; không viết → false (đọc sách bình thường).
-- =====================================================================
function Inputadapter:handle_gesture(ges_type, ges)
    local st = self.deps.get_state()
    if not st then return false end

    -- S3: MỌI gesture khi đang viết = hoạt động → reset hẹn giờ render cụm.
    -- ĐẶT TRƯỚC mọi nhánh return (cụm nút/_btn_contact): bản đầu bump nằm sau →
    -- release bị cụm nuốt = không hẹn giờ → nét kẹt tới lần chạm sau (bug 2026-11-26).
    if st.writing then
        self._idle_strikes = 0
        call_opt(self.deps.bump_idle)
    end

    local pos = ges and ges.pos

    -- CỤM NÚT + THANH CỠ: chạm vào → action đúng 1 lần ở DOWN; mọi event
    -- trong vùng cụm bị nuốt (không vẽ lên nút, không lật trang).
    local kind, idx
    if st.button_visible and pos and self.deps.hit_ui then
        kind, idx = self.deps.hit_ui(pos.x, pos.y)
    end
    local is_release = ges_type == "tap" or ges_type == "swipe"
        or ges_type == "pan_release" or ges_type == "hold_release"
    if kind then
        if ges_type == "touch" then
            self._btn_contact = true
            self:_cluster_action(kind, idx)
            return true
        end
        if is_release then
            local started_on_cluster = self._btn_contact == true
            self._btn_contact = nil
            if started_on_cluster then
                return true -- contact CỤM kết thúc bình thường
            end
            -- FIX (2026-11-26): ngón đang VẼ rồi nhả TRONG vùng cụm → KHÔNG nuốt
            -- — rơi xuống xử lý kết thúc nét. Trước đây bị nuốt ở đây → nét kẹt
            -- tới lần chạm sau mới render ("chạm1 điểm khác mới render").
        else
            return true -- pan/hold lọt vào cụm khi đang vẽ → nuốt (hành vi cũ)
        end
    end
    if self._btn_contact then
        -- contact bắt đầu trên cụm rồi trượt ra → vẫn nuốt (không vẽ dở dang)
        if is_release then
            self._btn_contact = nil
        end
        return true
    end

    if not st.writing then return false end

    -- CHẾ ĐỘ TẨY (ngón): xoá nét, không tạo nét mới
    if st.tool == "eraser" then
        return self:_touch_erase(ges_type, pos)
    end

    local function to_page()
        if not pos then return nil end
        return self:_to_page(pos.x, pos.y)
    end
    local function down()
        local p = to_page()
        if not p then return end
        Pagestore.route(self.touch_route, "down", {
            id = TOUCH_ID,
            page = p.page,
            x = p.x,
            y = p.y,
            color = Inputadapter.STROKE.color,
            width = self:_width(),
        })
        -- S2 (thư pháp): mốc tốc độ đầu nét — chỉ khi cờ bật (tắt = nét đều cũ).
        if st.shrink ~= false then
            self._touch_prev = { prev_sx = pos.x, prev_sy = pos.y, prev_tv = ges.time }
        else
            self._touch_prev = nil
        end
    end
    local function move()
        local p = to_page()
        if not p then return end
        if not self.touch_route.active then
            down() -- mất "touch" (vd. bật viết khi ngón đang chạm)
        end
        if not self.touch_route.active then return end
        local n_before = #self.touch_route.active.points
        local _, _, stroke = Pagestore.route(self.touch_route, "move", {
            id = TOUCH_ID, page = p.page, x = p.x, y = p.y,
        })
        if stroke then
            -- S2 (thư pháp): `v` px/s màn cho điểm VỪA append — nguồn taper của
            -- Taper.apply (chậm→đậm, nhanh→mảnh — "vẽ nhanh nét mỏng giả lập
            -- bút"). Điểm bị filter (dist<2) → prev KHÔNG update (v phủ đúng
            -- đoạn — y hệt kênh bút). Cờ tắt → không gắn v → nét đều như cũ.
            local rec = self._touch_prev
            if st.shrink ~= false and rec and #stroke.points > n_before then
                local v = Inputadapter._point_speed(rec, {
                    x = pos.x, y = pos.y, timev = ges.time })
                if v then
                    stroke.points[#stroke.points].v = v
                    rec.prev_sx, rec.prev_sy, rec.prev_tv = pos.x, pos.y, ges.time
                end
            end
            self:_dirty_points({ stroke.points[#stroke.points] }, stroke.page, stroke.width)
        end
    end
    local function finish()
        if not self.touch_route.active then return end
        local _, _, stroke = Pagestore.route(self.touch_route, "up", { id = TOUCH_ID })
        if not stroke then return end
        -- S3 — HOÃN CỤM: đưa vào hàng đợi (CHƯA render — pixel live giữ nguyên);
        -- idle0.3s (bump_idle → flush_pending) sẽ render cả cụm, nét nào ra nét đó.
        if #stroke.points >= 2 then
            table.insert(self.pending, stroke)
        end -- < 2 điểm → bỏ (không tạo chấm oan)
    end

    if ges_type == "touch" then
        -- contact mới trong khi còn nét dở (ngón thứ 2 / event lặp) → đóng trước
        finish()
        down()
    elseif ges_type == "pan" or ges_type == "hold_pan" then
        move()
    elseif ges_type == "pan_release" or ges_type == "hold_release" then
        finish()
    elseif ges_type == "tap" or ges_type == "swipe" or ges_type == "double_tap" then
        finish() -- chạm nhẹ (1 điểm) → bỏ, không tạo chấm
    elseif ges_type == "hold" then
        -- giữ yên: để nguyên nét dở (1 điểm) — hold_release sẽ đóng
    end
    -- Mọi loại trên đều bị NUỐT khi đang viết (không lật trang, không bôi đen)
    return true
end

-- =====================================================================
-- Đăng ký / gỡ (gọi khi bật/tắt viết)
-- =====================================================================
function Inputadapter:_zone_defs(overrides)
    local zones = {}
    for _, z in ipairs(Inputadapter.ZONES) do
        table.insert(zones, {
            id = z.id,
            ges = z.ges,
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            overrides = overrides,
            handler = function(ges)
                local ok, ret = pcall(self.handle_gesture, self, z.ges, ges)
                if not ok then
                    self:_err("handler:" .. tostring(ret))
                    return false -- lỗi → trả lại đọc sách (không kẹt)
                end
                return ret and true or false
            end,
        })
    end
    return zones
end

-- Danh sách zone đang có trên ui (loại zone của mình) → làm overrides.
function Inputadapter:_existing_zone_ids()
    local ids = {}
    local ui = self.deps.ui
    for id in pairs((ui and ui._zones) or {}) do
        if not OWN_IDS[id] then
            table.insert(ids, id)
        end
    end
    table.sort(ids) -- ổn định, không phụ thuộc thứ tự hash
    return ids
end

-- Bật: đăng ký zones + stylus. Idempotent.
function Inputadapter:enable()
    if self.zones_registered then return true end
    local ui = self.deps.ui
    if not ui or not ui.registerTouchZones then
        self:_err("no_ui")
        return false
    end
    local overrides = self:_existing_zone_ids()
    self._zones = self:_zone_defs(overrides)
    ui:registerTouchZones(self._zones)
    self.zones_registered = true

    -- stylus (thiết bị không có → bỏ qua, ngón tay vẫn vẽ)
    local input = self.deps.input
    if input and input.registerStylusCallback then
        local cb = function(_, slot)
            local ok, dominated = pcall(self.handle_slot, self, slot)
            if not ok then
                self:_err("stylus:" .. tostring(dominated))
                return false
            end
            return dominated and true or false
        end
        self._stylus_prev = input.stylus_callback
        self._stylus_cb = cb
        input:registerStylusCallback(cb)
    end
    return true
end

-- Tắt: đóng nét dở + kết thúc xoá dở + gỡ zones + khôi phục stylus callback cũ.
function Inputadapter:disable()
    -- kết thúc contact xoá (save nốt) + đóng nét dở (không commit — nét dở thì bỏ)
    self:_end_erase_contacts()
    Pagestore.route(self.touch_route, "cancel", {})
    for _, r in pairs(self.pen_routes) do
        Pagestore.route(r, "cancel", {})
    end
    self.pen_routes = {}
    self:flush_pending() -- S3: tắt viết → render nốt cụm đang hoãn (không mất nét)

    if self.zones_registered then
        local ui = self.deps.ui
        if ui and ui.unRegisterTouchZones and self._zones then
            local ok, err = pcall(ui.unRegisterTouchZones, ui, self._zones)
            if not ok then self:_err("unregister:" .. tostring(err)) end
        end
        self._zones = nil
        self.zones_registered = false
    end

    local input = self.deps.input
    if input and self._stylus_cb then
        if input.stylus_callback == self._stylus_cb then
            if self._stylus_prev then
                input:registerStylusCallback(self._stylus_prev)
            elseif input.unregisterStylusCallback then
                input:unregisterStylusCallback()
            end
        end
        -- bên khác đã ghi đè trong lúc mình mở → KHÔNG đụng của họ
        self._stylus_cb = nil
        self._stylus_prev = nil
    end
    return true
end

return Inputadapter
