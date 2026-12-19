--[[--
pagestore.lua — dữ liệu nét theo TRANG + sidecar lưu file (THUẦN, host test được).

Tọa độ: LUÔN tọa độ TRANG (đã qua screenToPageTransform) — không lưu tọa độ
màn hình, nên giữ được khi zoom/xoay/trang cuộn.

AN TOÀN DỮ LIỆU (plan P1):
  - Vị trí: DataStorage:getDataDir()/pagestrokes/<document_id>.json
    (document_id lấy từ doc_settings key riêng, KHÔNG phụ thuộc tên file,
    KHÔNG trộn với notes/<id>.json của writenote).
  - Ghi: .tmp cùng thư mục → đọc lại + validate → os.rename (nguyên tử) →
    giữ nguyên bản cũ nếu bất kỳ bước nào lỗi.
  - Đọc: decode + validate; file hỏng / version lạ → LỖI RÕ, không ghi đè.
  - Không log nội dung sách/ghi chú (chỉ log mã lỗi/đếm).

Hợp đồng route input (giống strokes.lua của writenote):
  dominance chốt tại DOWN và giữ đến UP; id đổi/cancel → đóng nét cũ.

@module viettrang.pagestore
--]]

local Pagestore = {}
local Taper = require("taper")

Pagestore.SCHEMA_VERSION = 1

Pagestore.LIMITS = {
    min_point_dist = 2,        -- px trang — bỏ điểm gần hơn
    max_points_per_stroke = 5000,
    max_strokes_per_page = 500,
    max_pages = 20000,
    max_file_bytes = 5 * 1024 * 1024,
}

-- =====================================================================
-- Dữ liệu trong RAM
-- =====================================================================

function Pagestore.new()
    return { pages = {} } -- pages[page_number] = { stroke, ... }
end

local function pageKey(page)
    -- Số trang (PDF) hoặc chuỗi (CRE, P0 in-session). Giữ nguyên kiểu.
    return page
end

-- Thêm 1 nét hoàn chỉnh vào trang. Trả về ok, err.
function Pagestore.addStroke(store, page, stroke)
    if type(store) ~= "table" or type(store.pages) ~= "table" then
        return false, "bad_store"
    end
    if type(page) ~= "number" and type(page) ~= "string" then
        return false, "bad_page"
    end
    if type(stroke) ~= "table" or type(stroke.points) ~= "table" or #stroke.points == 0 then
        return false, "bad_stroke"
    end
    if #stroke.points > Pagestore.LIMITS.max_points_per_stroke then
        return false, "too_many_points"
    end
    local key = pageKey(page)
    local list = store.pages[key]
    if not list then
        list = {}
        store.pages[key] = list
    end
    if #list >= Pagestore.LIMITS.max_strokes_per_page then
        return false, "too_many_strokes"
    end
    table.insert(list, {
        id = stroke.id,
        page = page,
        color = stroke.color or 0x000000,
        width = stroke.width or 3,
        points = stroke.points,
    })
    return true
end

function Pagestore.getStrokes(store, page)
    if type(store) ~= "table" or type(store.pages) ~= "table" then return nil end
    return store.pages[pageKey(page)]
end

-- Undo nét cuối của trang. Trả nét đã gỡ (nil nếu không có).
function Pagestore.undoLast(store, page)
    local list = Pagestore.getStrokes(store, page)
    if not list or #list == 0 then return nil end
    return table.remove(list)
end

-- Xoá mọi nét của trang. Trả số nét đã xoá.
function Pagestore.clearPage(store, page)
    local list = Pagestore.getStrokes(store, page)
    if not list then return 0 end
    local n = #list
    store.pages[pageKey(page)] = nil
    return n
end

function Pagestore.countAll(store)
    if type(store) ~= "table" or type(store.pages) ~= "table" then return 0 end
    local n = 0
    for _, list in pairs(store.pages) do
        n = n + #list
    end
    return n
end

-- =====================================================================
-- Tẩy (P2b): tìm nét gần điểm tẩy + gỡ nét theo identity
-- =====================================================================

-- Khoảng cách từ điểm (px,py) tới ĐOẠN (ax,ay)-(bx,by). Thuần, host test được.
-- Dùng khoảng cách đoạn (không phải điểm→điểm) để tẩy không lọt nét khi ngón
-- di chuyển nhanh (điểm sampled thưa — min_point_dist=2 nhưng không có max).
function Pagestore.point_seg_dist(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    local t = 0
    if len2 > 0 then
        t = ((px - ax) * dx + (py - ay) * dy) / len2
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
    end
    local cx, cy = ax + t * dx, ay + t * dy
    local ex, ey = px - cx, py - cy
    return math.sqrt(ex * ex + ey * ey)
end

-- Các nét của trang có ÍT NHẤT 1 đoạn cắt vòng tròn tẩy (tâm x,y bán kính r,
-- tọa độ TRANG) — cộng thêm nửa độ dày nét (reach = r + width/2).
-- Trả mảng các stroke table (identity trong store — dùng cho removeStroke).
function Pagestore.strokesNear(store, page, x, y, r)
    local out = {}
    local list = Pagestore.getStrokes(store, page)
    if not list or type(x) ~= "number" or type(y) ~= "number"
        or type(r) ~= "number" or r < 0 then
        return out
    end
    for _, s in ipairs(list) do
        local pts = s.points
        if type(pts) == "table" and #pts > 0 then
            -- Q3: reach theo độ dày LỚN NHẤT của nét (width × max_mult speed).
            -- Nét không có `v` → max_mult=1 → GIỐNG CŨ (r + width/2).
            local reach = r + Taper.stroke_wmax(s) / 2
            local hit = false
            if #pts == 1 then
                hit = Pagestore.point_seg_dist(x, y, pts[1].x, pts[1].y,
                    pts[1].x, pts[1].y) <= reach
            else
                for i = 1, #pts - 1 do
                    if Pagestore.point_seg_dist(x, y, pts[i].x, pts[i].y,
                        pts[i + 1].x, pts[i + 1].y) <= reach then
                        hit = true
                        break
                    end
                end
            end
            if hit then table.insert(out, s) end
        end
    end
    return out
end

-- Gỡ ĐÚNG 1 nét theo identity table (không cần id — tương thích file cũ chưa
-- có id; không đổi schema). Trả true nếu gỡ được. List rỗng → dọn key trang.
function Pagestore.removeStroke(store, page, stroke)
    local list = Pagestore.getStrokes(store, page)
    if not list or type(stroke) ~= "table" then return false end
    for i, s in ipairs(list) do
        if s == stroke then
            table.remove(list, i)
            if #list == 0 then store.pages[pageKey(page)] = nil end
            return true
        end
    end
    return false
end

-- =====================================================================
-- Route input (ngón/bút) → hành động
--   down  : start (nếu id đổi → đóng nét cũ trước: restart)
--   move  : extend
--   up    : finish
--   cancel/other_page: abort (không giữ nét dở)
-- Trả về action, dominate, stroke
--   action ∈ "start"|"extend"|"finish"|"abort"|"ignore"
-- =====================================================================

function Pagestore.newRoute()
    return { active = nil, last_id = nil }
end

local function dist(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

-- Tính toán dominance: true = loại contact khỏi gesture detection (vẽ).
-- Chốt tại DOWN và giữ nguyên đến UP.
function Pagestore.route(route_state, action, ev)
    if type(route_state) ~= "table" or type(ev) ~= "table" then
        return "ignore", false, nil
    end
    if action == "down" then
        -- id khác đi (mất UP trước đó) → đóng nét cũ rồi bắt mới
        if route_state.active and route_state.last_id ~= nil and ev.id ~= route_state.last_id then
            local old = route_state.active
            route_state.active = nil
            route_state.last_id = ev.id
            route_state.active = {
                id = ev.id,
                page = ev.page,
                color = ev.color,
                width = ev.width,
                points = { { x = ev.x, y = ev.y } },
            }
            return "restart", true, old
        end
        route_state.last_id = ev.id
        route_state.active = {
            id = ev.id,
            page = ev.page,
            color = ev.color,
            width = ev.width,
            points = { { x = ev.x, y = ev.y } },
        }
        return "start", true, route_state.active
    elseif action == "move" then
        local a = route_state.active
        if not a or a.id ~= ev.id then return "ignore", false, nil end
        if ev.page ~= a.page then
            -- đổi trang giữa chừng → đóng nét (không vẽ sang trang khác)
            route_state.active = nil
            return "abort", true, a
        end
        local last = a.points[#a.points]
        if dist(last, ev) >= Pagestore.LIMITS.min_point_dist then
            if #a.points >= Pagestore.LIMITS.max_points_per_stroke then
                return "ignore", true, a -- giữ nét, bỏ bớt điểm
            end
            table.insert(a.points, { x = ev.x, y = ev.y })
        end
        return "extend", true, a
    elseif action == "up" then
        local a = route_state.active
        if not a or a.id ~= ev.id then return "ignore", false, nil end
        route_state.active = nil
        return "finish", true, a
    elseif action == "cancel" then
        local a = route_state.active
        route_state.active = nil
        if a then return "abort", true, a end
        return "ignore", false, nil
    end
    return "ignore", false, nil
end

-- =====================================================================
-- Serialize / validate (schema version=1)
-- =====================================================================

function Pagestore.serialize(store, document_id)
    if type(store) ~= "table" or type(store.pages) ~= "table" then
        return nil, "bad_store"
    end
    local pages_out = {}
    local n_pages, n_strokes = 0, 0
    for page, list in pairs(store.pages) do
        if type(list) == "table" and #list > 0 then
            local strokes_out = {}
            for _, s in ipairs(list) do
                table.insert(strokes_out, {
                    id = s.id,
                    page = type(s.page) == "number" and s.page or page,
                    color = s.color,
                    width = s.width,
                    points = s.points,
                })
                n_strokes = n_strokes + 1
            end
            pages_out[tostring(page)] = strokes_out
            n_pages = n_pages + 1
        end
    end
    if n_pages > Pagestore.LIMITS.max_pages then
        return nil, "too_many_pages"
    end
    return {
        version = Pagestore.SCHEMA_VERSION,
        document_id = document_id,
        pages = pages_out,
        meta = { strokes = n_strokes, pages = n_pages },
    }
end

-- Validate bảng đã decode. Trả ok, err.
function Pagestore.validate(tbl)
    if type(tbl) ~= "table" then return false, "not_table" end
    if tbl.version ~= Pagestore.SCHEMA_VERSION then
        return false, "bad_version" -- version lạ → KHÔNG ghi đè
    end
    if type(tbl.pages) ~= "table" then return false, "bad_pages" end
    local n_pages, n_strokes = 0, 0
    for page, list in pairs(tbl.pages) do
        if type(list) ~= "table" then return false, "bad_page_list" end
        if #list > Pagestore.LIMITS.max_strokes_per_page then
            return false, "too_many_strokes"
        end
        for _, s in ipairs(list) do
            if type(s) ~= "table" or type(s.points) ~= "table" or #s.points == 0 then
                return false, "bad_stroke"
            end
            if #s.points > Pagestore.LIMITS.max_points_per_stroke then
                return false, "too_many_points"
            end
            for _, p in ipairs(s.points) do
                if type(p) ~= "table" or type(p.x) ~= "number" or type(p.y) ~= "number" then
                    return false, "bad_point"
                end
                -- Q3: `p` (lực 0–1) + `v` (speed) optional — có thì PHẢI là number
                -- (NaN không sống sót trong JSON; file cũ không có → pass).
                if p.p ~= nil and type(p.p) ~= "number" then
                    return false, "bad_point"
                end
                if p.v ~= nil and type(p.v) ~= "number" then
                    return false, "bad_point"
                end
            end
            n_strokes = n_strokes + 1
        end
        n_pages = n_pages + 1
        if n_pages > Pagestore.LIMITS.max_pages then
            return false, "too_many_pages"
        end
    end
    if n_strokes > Pagestore.LIMITS.max_strokes_per_page * Pagestore.LIMITS.max_pages then
        return false, "too_many_strokes"
    end
    return true, nil
end

-- Bảng đã validate → store
function Pagestore.fromTable(tbl)
    local store = Pagestore.new()
    if type(tbl) ~= "table" or type(tbl.pages) ~= "table" then return store end
    for page, list in pairs(tbl.pages) do
        local num = tonumber(page)
        local key = num or page
        local out = {}
        for _, s in ipairs(list) do
            table.insert(out, {
                id = s.id,
                page = s.page ~= nil and s.page or key,
                color = s.color or 0x000000,
                width = s.width or 3,
                points = s.points,
            })
        end
        if #out > 0 then store.pages[key] = out end
    end
    return store
end

-- =====================================================================
-- Lưu / đọc sidecar (atomic). fs injectable để host test từng bước lỗi.
-- fs = { read(path)->data|nil,err ; write(path,data)->ok,err ;
--        rename(from,to)->ok,err ; remove(path)->ok,err ; exists(path)->bool }
-- =====================================================================

local function default_fs()
    return {
        read = function(path)
            local f = io.open(path, "rb")
            if not f then return nil, "open_read" end
            local data = f:read("*a")
            f:close()
            if not data then return nil, "read_fail" end
            return data, nil
        end,
        write = function(path, data)
            local f = io.open(path, "wb")
            if not f then return false, "open_write" end
            local ok = f:write(data)
            f:close()
            if not ok then return false, "write_fail" end
            return true, nil
        end,
        rename = function(from, to)
            local ok, err = os.rename(from, to)
            if not ok then return false, err or "rename_fail" end
            return true, nil
        end,
        remove = function(path)
            os.remove(path)
            return true, nil
        end,
        exists = function(path)
            local f = io.open(path, "rb")
            if f then f:close() return true end
            return false
        end,
    }
end

local function getCodec()
    if Pagestore._codec then return Pagestore._codec end
    local ok, json = pcall(require, "json")
    if ok and json then return json end
    return nil
end

local function basepath(dir, document_id)
    return dir .. "/" .. tostring(document_id) .. ".json"
end

-- Lưu: tmp → đọc lại + validate → rename. Giữ bản cũ nếu lỗi.
-- Trả ok, err.
function Pagestore.save(dir, document_id, store, fs, codec)
    fs = fs or default_fs()
    codec = codec or getCodec()
    if not codec then return false, "no_json" end
    if type(dir) ~= "string" or dir == "" then return false, "bad_dir" end
    if document_id == nil or tostring(document_id) == "" then return false, "bad_id" end

    local tbl, err = Pagestore.serialize(store, document_id)
    if not tbl then return false, err end

    local encoded = codec.encode(tbl)
    if type(encoded) ~= "string" then return false, "encode_fail" end
    if #encoded > Pagestore.LIMITS.max_file_bytes then return false, "file_too_big" end

    local final = basepath(dir, document_id)
    local tmp = final .. ".tmp"

    local ok, werr = fs.write(tmp, encoded)
    if not ok then
        fs.remove(tmp)
        return false, "write_tmp:" .. tostring(werr)
    end

    -- đọc lại + validate trước khi rename
    local back, rerr = fs.read(tmp)
    if not back then
        fs.remove(tmp)
        return false, "verify_read:" .. tostring(rerr)
    end
    local ok_dec, decoded = pcall(codec.decode, back)
    if not ok_dec or decoded == nil then
        fs.remove(tmp)
        return false, "verify_decode"
    end
    local valid, verr = Pagestore.validate(decoded)
    if not valid then
        fs.remove(tmp)
        return false, "verify_invalid:" .. tostring(verr)
    end
    -- document_id phải khớp (chống ghi nhầm file)
    if decoded.document_id ~= nil and tostring(decoded.document_id) ~= tostring(document_id) then
        fs.remove(tmp)
        return false, "verify_id_mismatch"
    end

    local renamed, nerr = fs.rename(tmp, final)
    if not renamed then
        fs.remove(tmp)
        return false, "rename:" .. tostring(nerr)
    end
    return true, nil
end

-- Đọc sidecar. Trả store, err (err=nil khi OK; file không tồn tại → store rỗng, err="not_found")
function Pagestore.load(dir, document_id, fs, codec)
    fs = fs or default_fs()
    codec = codec or getCodec()
    if not codec then return nil, "no_json" end
    if type(dir) ~= "string" or dir == "" then return nil, "bad_dir" end

    local path = basepath(dir, document_id)
    if not fs.exists(path) then
        return Pagestore.new(), "not_found"
    end
    local data, rerr = fs.read(path)
    if not data then return nil, "read:" .. tostring(rerr) end
    if #data > Pagestore.LIMITS.max_file_bytes then return nil, "file_too_big" end

    local ok_dec, decoded = pcall(codec.decode, data)
    if not ok_dec or decoded == nil then return nil, "decode" end
    local valid, verr = Pagestore.validate(decoded)
    if not valid then return nil, "invalid:" .. tostring(verr) end
    if decoded.document_id ~= nil and tostring(decoded.document_id) ~= tostring(document_id) then
        return nil, "id_mismatch"
    end
    return Pagestore.fromTable(decoded), nil
end

return Pagestore
