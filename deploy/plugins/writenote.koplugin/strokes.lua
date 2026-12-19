--[[--
strokes.lua — LOGIC THUẦN cho canvas vẽ (M2, cờ thử nghiệm).

KHÔNG require UI/KOReader — host test được toàn bộ:
  - Route input (down/move/up) → hành động start/extend/erase/finish/restart/ignore
    + quyết định dominate (loại slot khỏi gesture detection) — HỢP ĐỒNG với
    Input:registerStylusCallback (input.lua:473-525): dominance chốt tại DOWN
    và giữ nguyên đến UP (tránh để GestureDetector kẹt contact một nửa).
  - Vẽ nét: clip về canvas tham chiếu, sampling (min distance + max points).
  - Undo/redo theo HÀNH ĐỘNG (1 nét = 1; 1 lượt tẩy gộp mọi nét bị gỡ = 1).
  - Schema JSON version=1: validate loại/giới hạn/phiên bản lạ.
  - Marker "[KHO-VE:<id>]" quản lý riêng, tách khỏi văn bản người dùng.

@module writenote.strokes
--]]

local Strokes = {}

Strokes.SCHEMA_VERSION = 1

Strokes.LIMITS = {
    min_point_dist = 2,       -- px tham chiếu — bỏ điểm gần hơn (sampling)
    max_points_per_stroke = 5000,
    max_strokes = 500,
    max_file_bytes = 5 * 1024 * 1024,
    restart_gap_ratio = 0.3,  -- nhảy > 30% đường chéo → cắt nét (cancel không có up)
    eraser_radius = 12,       -- px tham chiếu — bán kính quét tẩy (gỡ cả nét)
}

-- Màu: ưu tiên sắc xám (e-ink đơn sắc không phân biệt màu bão hòa).
-- id lưu trong JSON; map sang BB.* lúc render (canvas.lua).
Strokes.COLORS = {
    { id = "black", bb = "COLOR_BLACK" },  -- 0x00
    { id = "dark",  bb = "COLOR_GRAY_5" }, -- 0x55
    { id = "light", bb = "COLOR_GRAY_9" }, -- 0x99
}
-- 5 mức độ dày (px tham chiếu) — thêm 2 mức xen giữa (kế hoạch §3a).
-- Tương thích: giá trị 2/5/9 của JSON cũ giữ nguyên; 3/7 vẫn nằm trong khoảng
-- validate 1–64 nên BẢN CŨ (validate không đổi) đọc được file có nét mới.
Strokes.WIDTHS = { 2, 3, 5, 7, 9 }
-- Mặc định PHẢI là 5 — trước đây là WIDTHS[2]; sau khi chèn mức mới thì
-- WIDTHS[2] == 3 → phải trỏ tường minh, không được đổi mặc định sang 3.
Strokes.DEFAULT_WIDTH = 5

--------------------------------------------------------------------------------
-- ID — ngẫu nhiên duy nhất, KHÔNG dựa tên sách hay hash đường dẫn (kế hoạch §3)
--------------------------------------------------------------------------------

local id_counter = 0
local addr = tonumber(tostring({}):match("0x(%x+)"), 16) or 0

function Strokes.gen_id()
    id_counter = id_counter + 1
    return string.format("%x-%x-%x", os.time(), addr % 0xffffff, id_counter)
end

--------------------------------------------------------------------------------
-- Canvas model
--------------------------------------------------------------------------------

function Strokes.new_canvas(ref_w, ref_h)
    assert(type(ref_w) == "number" and ref_w > 0, "ref_w")
    assert(type(ref_h) == "number" and ref_h > 0, "ref_h")
    local c = {
        ref_w = ref_w, ref_h = ref_h,
        tool = "pen",
        color = Strokes.COLORS[1].id,
        width = Strokes.DEFAULT_WIDTH,
        limit_hit = nil,       -- "strokes"|"points" — canvas báo cho người dùng
        strokes = {},        -- { {color, width, points={{x,y},...}}, ... }
        undo_stack = {},     -- ops: {kind="add",...} | {kind="erase",removed={...}}
        redo_stack = {},
        current = nil,       -- nét bút đang vẽ
        pending_erase = nil, -- { {index, stroke}, ... } trong 1 lượt tẩy
    }
    c.diag = math.sqrt(ref_w * ref_w + ref_h * ref_h)
    c.max_dist2 = (Strokes.LIMITS.restart_gap_ratio * c.diag) ^ 2
    return c
end

--- Khôi phục canvas từ drawing đã lưu (deep copy strokes).
function Strokes.canvas_from_drawing(d)
    local c = Strokes.new_canvas(d.ref_w, d.ref_h)
    for _, s in ipairs(d.strokes) do
        local pts = {}
        for i, p in ipairs(s.points) do pts[i] = { p[1], p[2] } end
        table.insert(c.strokes, { color = s.color, width = s.width, points = pts })
    end
    return c
end

--- Snapshot canvas → drawing table (idempotent, không chia sẻ reference mảng).
function Strokes.drawing_from_canvas(c, id, anchor)
    local arr = {}
    for i, s in ipairs(c.strokes) do arr[i] = s end -- stroke table bất biến sau pen_up
    return {
        id = id,
        anchor = anchor,
        ref_w = c.ref_w,
        ref_h = c.ref_h,
        strokes = arr,
        updated = os.date("%Y-%m-%d %H:%M:%S"),
    }
end

function Strokes.set_tool(c, tool)
    if tool == "pen" or tool == "eraser" then c.tool = tool end
end

--- Đổi kích thước tham chiếu — CHỈ khi chưa có nét nào (layout cuối,
-- trước khi vẽ; drawing cũ giữ ref của nó và dùng letterbox khi render).
function Strokes.set_ref(c, ref_w, ref_h)
    assert(type(ref_w) == "number" and ref_w > 0
        and type(ref_h) == "number" and ref_h > 0, "set_ref size")
    assert(#c.strokes == 0 and not c.current
        and #c.undo_stack == 0 and #c.redo_stack == 0,
        "set_ref only before any drawing")
    c.ref_w, c.ref_h = ref_w, ref_h
    c.diag = math.sqrt(ref_w * ref_w + ref_h * ref_h)
    c.max_dist2 = (Strokes.LIMITS.restart_gap_ratio * c.diag) ^ 2
    return true
end

function Strokes.set_color(c, color_id)
    for _, cdef in ipairs(Strokes.COLORS) do
        if cdef.id == color_id then c.color = color_id return true end
    end
    return false
end

function Strokes.set_width(c, w)
    for _, width in ipairs(Strokes.WIDTHS) do
        if width == w then c.width = w return true end
    end
    return false
end

local function clip(c, x, y)
    if x < 0 then x = 0 elseif x > c.ref_w then x = c.ref_w end
    if y < 0 then y = 0 elseif y > c.ref_h then y = c.ref_h end
    return x, y
end

local function dist2(x0, y0, x1, y1)
    local dx, dy = x1 - x0, y1 - y0
    return dx * dx + dy * dy
end

local function point_seg_dist2(px, py, x0, y0, x1, y1)
    local dx, dy = x1 - x0, y1 - y0
    local len2 = dx * dx + dy * dy
    local t = 0
    if len2 > 0 then
        t = ((px - x0) * dx + (py - y0) * dy) / len2
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    return dist2(px, py, x0 + t * dx, y0 + t * dy)
end

--------------------------------------------------------------------------------
-- Vẽ bút
--------------------------------------------------------------------------------

function Strokes.pen_down(c, x, y)
    if c.current then return false end
    if #c.strokes >= Strokes.LIMITS.max_strokes then
        -- reached giới hạn: đánh dấu để canvas THÔNG BÁO (không im lặng —
        -- kế hoạch §6.3: người dùng không được tưởng đã vẽ đầy đủ)
        c.limit_hit = "strokes"
        return false
    end
    x, y = clip(c, x, y)
    c.current = { color = c.color, width = c.width, points = { { x, y } } }
    c._pts_limited = nil
    return true
end

--- "ok" | "ignore" | "restart" (nhảy quá xa → cắt nét cũ, bắt đầu nét mới).
function Strokes.pen_move(c, x, y)
    local cur = c.current
    if not cur then return "ignore" end
    x, y = clip(c, x, y)
    local last = cur.points[#cur.points]
    local d2 = dist2(last[1], last[2], x, y)
    if d2 > c.max_dist2 then
        Strokes.pen_up(c)
        return Strokes.pen_down(c, x, y) and "restart" or "ignore"
    end
    if d2 < Strokes.LIMITS.min_point_dist ^ 2 then return "ignore" end
    if #cur.points >= Strokes.LIMITS.max_points_per_stroke then
        -- 1 lần mỗi nét (latch theo object nét) — tránh spam notification
        if c._pts_limited ~= cur then
            c.limit_hit = "points"
            c._pts_limited = cur
        end
        return "ignore"
    end
    cur.points[#cur.points + 1] = { x, y }
    return "ok"
end

function Strokes.pen_up(c)
    local cur = c.current
    if not cur then return false end
    c.current = nil
    table.insert(c.strokes, cur)
    table.insert(c.undo_stack, { kind = "add", index = #c.strokes, stroke = cur })
    c.redo_stack = {} -- hành động mới bỏ nhánh redo
    return true
end

--------------------------------------------------------------------------------
-- Tẩy (1 lượt = 1 undo action, gộp mọi nét bị gỡ)
--------------------------------------------------------------------------------

function Strokes.erase_begin(c)
    if not c.pending_erase then c.pending_erase = {} end
end

--- Quét tại (x,y): gỡ MỌI nét có đoạn/nằm trong bán kính.
-- Index ghi theo THỜI ĐIỂM gỡ (mảng co lại sau mỗi lần gỡ).
function Strokes.erase_at(c, x, y)
    Strokes.erase_begin(c)
    local r2 = Strokes.LIMITS.eraser_radius ^ 2
    local removed = false
    for i = #c.strokes, 1, -1 do
        local s = c.strokes[i]
        local pts = s.points
        local hit = false
        if #pts == 1 then
            hit = dist2(x, y, pts[1][1], pts[1][2]) <= r2
        else
            for j = 1, #pts - 1 do
                if point_seg_dist2(x, y, pts[j][1], pts[j][2],
                        pts[j + 1][1], pts[j + 1][2]) <= r2 then
                    hit = true
                    break
                end
            end
        end
        if hit then
            table.remove(c.strokes, i)
            table.insert(c.pending_erase, { index = i, stroke = s })
            removed = true
        end
    end
    return removed
end

function Strokes.erase_end(c)
    local pe = c.pending_erase
    c.pending_erase = nil
    if not pe or #pe == 0 then return false end
    -- pe = THỨ TỰ GỠ THỰC TẾ (forward). Undo chèn lại NGƯỢC thứ tự gỡ;
    -- redo tẩy lại theo THỨ TỰ gỡ — index luôn hợp lệ tại thời điểm tương ứng.
    table.insert(c.undo_stack, { kind = "erase", removed = pe })
    c.redo_stack = {}
    return true
end

function Strokes.undo(c)
    local op = table.remove(c.undo_stack)
    if not op then return false end
    if op.kind == "add" then
        if c.strokes[op.index] == op.stroke then
            table.remove(c.strokes, op.index)
        end
    else -- erase: chèn lại NGƯỢC thứ tự gỡ (last removed first)
        for i = #op.removed, 1, -1 do
            local item = op.removed[i]
            table.insert(c.strokes, item.index, item.stroke)
        end
    end
    table.insert(c.redo_stack, op)
    return true
end

function Strokes.redo(c)
    local op = table.remove(c.redo_stack)
    if not op then return false end
    if op.kind == "add" then
        table.insert(c.strokes, op.index, op.stroke)
    else -- erase: tẩy lại theo THỨ TỰ gỡ (forward)
        for _, item in ipairs(op.removed) do
            if c.strokes[item.index] == item.stroke then
                table.remove(c.strokes, item.index)
            end
        end
    end
    table.insert(c.undo_stack, op)
    return true
end

function Strokes.can_undo(c) return #c.undo_stack > 0 end
function Strokes.can_redo(c) return #c.redo_stack > 0 end
function Strokes.has_changes(c) return #c.undo_stack > 0 end

--------------------------------------------------------------------------------
-- Route input — HỢP ĐỒNG stylus callback + gesture fallback (chỉ 1 nét active)
--------------------------------------------------------------------------------
--[[
    ev = { kind = "down"|"move"|"up", slot = key, id = number|nil,
           x, y = tọa độ THAM CHIẾU (đã map từ màn hình), inside = bool,
           tool = "pen"|"eraser"|nil (ghi đè công cụ phần cứng, vd ngòi tẩy) }

    Trả về: action = "start"|"extend"|"erase"|"finish"|"restart"|"ignore",
            dominate = bool (true → slot bị loại khỏi gesture detection).

    QUY TẮC dominance (tránh kẹt contact trong GestureDetector):
      - Chốt tại DOWN: inside → dominate=true; ngoài → false (pass).
      - MOVE/UP dùng dominance đã chốt của contact đó.
      - Contact chưa từng thấy (move/up lọt) → pass, ignore.
    Quy tắc khác:
      - Chỉ 1 contact "active" mỗi lúc; slot khác down khi đang active → ignore.
      - id đổi giữa chừng (contact mới cùng slot) → cắt contact cũ + down lại.
      - Eraser: down = begin+quét; move = quét; up = end (1 undo action).
]]

function Strokes.route(c, st, ev)
    local slots = st.slots
    local key = ev.slot
    local rec = slots[key]

    local function end_old_contact()
        if not rec then return false end
        if rec.tool == "eraser" then
            Strokes.erase_end(c)
        elseif rec.active then
            Strokes.pen_up(c)
        end
        return rec.active
    end

    local function any_other_active()
        for k, r in pairs(slots) do
            if k ~= key and r.active then return true end
        end
        return false
    end

    if ev.kind == "up" then
        if not rec then return "ignore", false end
        slots[key] = nil
        local had = end_old_contact()
        if rec.tool == "eraser" then
            return "finish", rec.dominated
        end
        return had and "finish" or "ignore", rec.dominated
    end

    if ev.kind == "down" then
        local had = end_old_contact() -- contact cũ cùng slot (id đổi / cancel)
        if any_other_active() then
            local dom = ev.inside == true
            slots[key] = { active = false, dominated = dom, id = ev.id,
                tool = ev.tool or c.tool, x = ev.x, y = ev.y }
            return "ignore", dom
        end
        local tool = ev.tool or c.tool
        if ev.inside then
            local ok, action
            if tool == "eraser" then
                Strokes.erase_begin(c)
                Strokes.erase_at(c, ev.x, ev.y)
                ok, action = true, "erase"
            else
                ok = Strokes.pen_down(c, ev.x, ev.y)
                action = ok and (had and "restart" or "start") or "ignore"
            end
            slots[key] = { active = ok, dominated = true, id = ev.id,
                tool = tool, x = ev.x, y = ev.y }
            if not ok and tool == "eraser" then Strokes.erase_end(c) end
            return action, true
        else
            slots[key] = { active = false, dominated = false, id = ev.id,
                tool = tool, x = ev.x, y = ev.y }
            return "ignore", false
        end
    end

    -- move
    if not rec then
        return "ignore", false -- chưa thấy down → pass (không kẹt gesture detector)
    end
    if ev.id ~= nil and rec.id ~= nil and ev.id ~= rec.id then
        -- contact mới cùng slot → cắt contact cũ, down lại (dominance chốt lại)
        return Strokes.route(c, st, { kind = "down", slot = key, id = ev.id,
            x = ev.x, y = ev.y, inside = true, tool = ev.tool })
    end
    if not rec.active then
        return "ignore", rec.dominated
    end
    rec.x, rec.y = ev.x, ev.y -- vị trí cuối — dùng khi phải đóng contact bị cancel
    if rec.tool == "eraser" then
        Strokes.erase_at(c, ev.x, ev.y)
        return "erase", true
    end
    local r = Strokes.pen_move(c, ev.x, ev.y)
    if r == "restart" then return "restart", true end
    if r == "ok" then return "extend", true end
    return "ignore", true
end

--- Kết thúc mọi contact đang mở (dialog đóng / suspend). Trả về số nét cắt.
function Strokes.route_flush(c, st)
    local n = 0
    local keys = {}
    for k in pairs(st.slots) do keys[#keys + 1] = k end
    for _, k in ipairs(keys) do
        local rec = st.slots[k]
        st.slots[k] = nil
        if rec.tool == "eraser" then
            if Strokes.erase_end(c) then n = n + 1 end
        elseif rec.active then
            if Strokes.pen_up(c) then n = n + 1 end
        end
    end
    if c.pending_erase then
        if Strokes.erase_end(c) then n = n + 1 end
    end
    return n
end

function Strokes.new_route_state()
    return { slots = {} }
end

--------------------------------------------------------------------------------
-- Tọa độ: ref → canvas hiện tại (letterbox, giữ tỉ lệ — chống xoay/độ phân giải)
--------------------------------------------------------------------------------

function Strokes.layout(ref_w, ref_h, cw, ch)
    local scale = math.min(cw / ref_w, ch / ref_h)
    return scale, math.floor((cw - ref_w * scale) / 2), math.floor((ch - ref_h * scale) / 2)
end

--- Tọa độ màn hình (đã trừ vị trí canvas) → tọa độ tham chiếu.
function Strokes.to_ref(c, x, y, scale, ox, oy)
    return (x - ox) / scale, (y - oy) / scale
end

--------------------------------------------------------------------------------
-- Marker (1 dòng riêng — tách khỏi văn bản người dùng)
--------------------------------------------------------------------------------

Strokes.MARKER_PREFIX = "[KHO-VE:"
Strokes.MARKER_SUFFIX = "]"

function Strokes.build_marker(drawing_id)
    return Strokes.MARKER_PREFIX .. drawing_id .. Strokes.MARKER_SUFFIX
end

function Strokes.find_marker(note)
    if type(note) ~= "string" then return nil end
    return note:match("%[KHO%-VE:([%w%-_]+)%]")
end

--- Trả về note mới + changed. Idempotent, không đụng phần văn bản khác.
function Strokes.add_marker(note, drawing_id)
    local marker = Strokes.build_marker(drawing_id)
    if type(note) == "string" and note:find(marker, 1, true) then
        return note, false
    end
    if type(note) == "string" and note ~= "" then
        return note .. "\n" .. marker, true
    end
    return marker, true
end

--------------------------------------------------------------------------------
-- Schema JSON version=1
--------------------------------------------------------------------------------
--[[
    doc = {
      version = 1, document_id = "...", file = "đường dẫn sách (THÔNG TIN, không làm định danh)",
      drawings = { ["<drawing_id>"] = {
          id, anchor = {pos0, pos1, page, excerpt},  -- anchor để tra cứu/orphan, KHÔNG làm key
          ref_w, ref_h,
          strokes = { {color, width, points={{x,y},...}}, ... },
          updated = "YYYY-MM-DD HH:MM:SS",
      } },
    }
]]

local function is_coord(v, lim)
    return type(v) == "number" and v == v and v >= -1 and v <= lim + 1
end

local function valid_stroke(s, ref_w, ref_h)
    if type(s) ~= "table" then return false end
    local ok_color = false
    if type(s.color) == "string" then
        for _, cdef in ipairs(Strokes.COLORS) do
            if cdef.id == s.color then ok_color = true break end
        end
    end
    if not ok_color then return false end
    if type(s.width) ~= "number" or s.width < 1 or s.width > 64 then return false end
    if type(s.points) ~= "table" or #s.points < 1 then return false end
    if #s.points > Strokes.LIMITS.max_points_per_stroke then return false end
    for _, p in ipairs(s.points) do
        if type(p) ~= "table" or #p < 2
        or not is_coord(p[1], ref_w) or not is_coord(p[2], ref_h) then
            return false
        end
    end
    return true
end

--- Validate + check doc sau decode. Trả về true hoặc false, err.
function Strokes.validate(doc)
    if type(doc) ~= "table" then return false, "not_table" end
    if doc.version ~= Strokes.SCHEMA_VERSION then return false, "bad_version" end
    if type(doc.document_id) ~= "string" or doc.document_id == "" then
        return false, "bad_document_id"
    end
    if type(doc.drawings) ~= "table" then return false, "bad_drawings" end
    local n = 0
    for id, d in pairs(doc.drawings) do
        n = n + 1
        if type(id) ~= "string" or type(d) ~= "table" then return false, "bad_drawing" end
        if d.id ~= id then return false, "bad_drawing_id" end
        if type(d.ref_w) ~= "number" or d.ref_w <= 0
        or type(d.ref_h) ~= "number" or d.ref_h <= 0 then
            return false, "bad_ref_size"
        end
        if type(d.strokes) ~= "table" or #d.strokes > Strokes.LIMITS.max_strokes then
            return false, "bad_strokes"
        end
        for _, s in ipairs(d.strokes) do
            if not valid_stroke(s, d.ref_w, d.ref_h) then return false, "bad_stroke" end
        end
        if d.anchor ~= nil and type(d.anchor) ~= "table" then return false, "bad_anchor" end
    end
    if n > 200 then return false, "too_many_drawings" end
    return true
end

function Strokes.new_doc(document_id)
    return { version = Strokes.SCHEMA_VERSION, document_id = document_id, drawings = {} }
end

function Strokes.get_drawing(doc, drawing_id)
    if type(doc) ~= "table" or type(doc.drawings) ~= "table" then return nil end
    return doc.drawings[drawing_id]
end

--- Ghi/ghi-mới 1 drawing (validate trước khi nhận). Trả về true hoặc false, err.
function Strokes.put_drawing(doc, drawing)
    if type(doc) ~= "table" or type(drawing) ~= "table" then return false, "bad_args" end
    if type(drawing.id) ~= "string" or drawing.id == "" then return false, "bad_id" end
    if type(drawing.ref_w) ~= "number" or drawing.ref_w <= 0
    or type(drawing.ref_h) ~= "number" or drawing.ref_h <= 0 then
        return false, "bad_ref_size"
    end
    if type(drawing.strokes) ~= "table" or #drawing.strokes > Strokes.LIMITS.max_strokes then
        return false, "bad_strokes"
    end
    for _, s in ipairs(drawing.strokes) do
        if not valid_stroke(s, drawing.ref_w, drawing.ref_h) then
            return false, "bad_stroke"
        end
    end
    doc.drawings[drawing.id] = drawing
    return true
end

return Strokes
