--[[--
merge.lua — 4 thuật toán merge (thuần, host-test được) + áp pending vào máy.

Nguyên tắc:
- Union, KHÔNG xoá dữ liệu của máy nhận (an toàn; xoá lan truyền để GĐ2).
- AI-notes: nối + dedupe theo nội dung block (idempotent).
- Note/highlight: khớp vị trí (core semantics); bản sửa mới hơn thắng.
- writenote: union theo `drawing.id` (id duy nhất toàn cục); `updated` mới hơn thắng.
- pagestrokes: union theo hash nội dung nét (id contact không dùng được).
- Mọi ghi file: backup theo ngày + ghi nguyên tử.

@module syncbox (merge)
]]

local lfs = require("libs/libkoreader-lfs")
local DataStorage = require("datastorage")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local Util = require("sb_util")

local M = {}

local MAX_DRAWINGS = 200
local MAX_STROKES_PER_DRAWING = 500
local MAX_POINTS_PER_STROKE = 5000
local MAX_PAGES = 20000
local MAX_STROKES_PER_PAGE = 500

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[k] = copy(val) end
    return out
end

local id_counter = 0
local addr_seed = tonumber(tostring({}):match("0x(%x+)"), 16) or 0

local function gen_id()
    id_counter = id_counter + 1
    return string.format("%x-%x-%x", os.time(), addr_seed % 0xffffff, id_counter)
end

local function text_strip_right(s)
    return (s:gsub("%s+$", ""))
end

--------------------------------------------------------------------------------
-- 1. AI-notes
--------------------------------------------------------------------------------

--- Tách file .md thành header (# ...) + các block (## HH:MM · heading ...) + preamble.
function M.parse_notes(text)
    text = (text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    local header, blocks, cur, pre = nil, {}, nil, {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
        if line:match("^##%s") then
            if cur then blocks[#blocks + 1] = table.concat(cur, "\n") end
            cur = { line }
        elseif cur then
            cur[#cur + 1] = line
        elseif line:match("^#%s") and header == nil then
            header = line
        else
            pre[#pre + 1] = line
        end
    end
    if cur then blocks[#blocks + 1] = table.concat(cur, "\n") end
    local clean = {}
    for _i = 1, #blocks do
        local b = blocks[_i]
        local lines = {}
        for l in (b .. "\n"):gmatch("([^\n]*)\n") do
            lines[#lines + 1] = text_strip_right(l)
        end
        local s = table.concat(lines, "\n")
        s = s:gsub("^\n+", ""):gsub("\n+$", "")
        if s ~= "" then clean[#clean + 1] = s end
    end
    local preamble = table.concat(pre, "\n"):gsub("^%s*\n", ""):gsub("\n+$", "")
    return header, clean, preamble
end

local function note_key(block)
    return Util.sha256(block) or block
end

--- @return string merged_text, table stats {added, duplicate, kept}
function M.ai_notes(local_text, remote_text)
    local local_header, local_blocks, local_pre = M.parse_notes(local_text)
    local remote_header, remote_blocks, remote_pre = M.parse_notes(remote_text)

    local seen = {}
    local out = {}
    for _i = 1, #local_blocks do
        local b = local_blocks[_i]
        out[#out + 1] = b
        seen[note_key(b)] = true
    end
    local added, duplicate = 0, 0
    for _i = 1, #remote_blocks do
        local b = remote_blocks[_i]
        local k = note_key(b)
        if seen[k] then
            duplicate = duplicate + 1
        else
            seen[k] = true
            out[#out + 1] = b
            added = added + 1
        end
    end

    local header = local_header or remote_header
    local preamble = (local_pre ~= "" and local_pre) or remote_pre
    local parts = {}
    if header then parts[#parts + 1] = header end
    if preamble and preamble ~= "" then parts[#parts + 1] = preamble end
    if #out > 0 then parts[#parts + 1] = table.concat(out, "\n\n") end
    local merged = table.concat(parts, "\n\n")
    if merged ~= "" then merged = merged .. "\n" end

    if #out == 0 and local_text and local_text ~= "" and merged == "" then
        merged = local_text
    end

    return merged, { added = added, duplicate = duplicate, kept = #local_blocks }
end

--- Merge file AI-notes tại `path` với nội dung nhận được.
function M.apply_ai_notes(path, remote_text)
    local local_text = Util.read_file(path) or ""
    local merged, stats = M.ai_notes(local_text, remote_text)
    if merged == local_text then
        return stats
    end
    Util.backup_daily(path)
    local ok, err = Util.write_atomic(path, merged)
    if not ok then return nil, tostring(err) end
    return stats
end

--------------------------------------------------------------------------------
-- 2. Note / highlight / bookmark (mirror readerannotation.lua:293-335)
--------------------------------------------------------------------------------

local function is_paging_list(list)
    local first = list and list[1]
    return type(first) == "table" and type(first.page) == "number"
end

local function same_annotation(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    local a_bookmark = a.drawer == nil
    local b_bookmark = b.drawer == nil
    if a_bookmark ~= b_bookmark then return false end
    if a.page ~= b.page then return false end
    if type(a.pos0) == "table" or type(b.pos0) == "table" then
        local ap0, bp0 = a.pos0 or {}, b.pos0 or {}
        local ap1, bp1 = a.pos1 or {}, b.pos1 or {}
        return ap0.x == bp0.x and ap0.y == bp0.y and ap1.x == bp1.x and ap1.y == bp1.y
    end
    return a.pos1 == b.pos1
end

local function ann_time(a)
    return tostring(a.datetime_updated or a.datetime or "")
end

--- @return table merged_list, table stats {added, updated, kept}
function M.annotations(local_list, remote_list, opts)
    opts = opts or {}
    local out = {}
    for _i = 1, #(local_list or {}) do out[#out + 1] = copy(local_list[_i]) end

    local added, updated, kept, rejected = 0, 0, 0, 0
    for _i = 1, #(remote_list or {}) do
        local r = remote_list[_i]
        if type(r) ~= "table" then
            rejected = rejected + 1
        else
            local idx
            for j = 1, #out do
                if same_annotation(out[j], r) then idx = j; break end
            end
            if idx == nil then
                out[#out + 1] = copy(r)
                added = added + 1
            elseif ann_time(r) > ann_time(out[idx]) then
                out[idx] = copy(r)
                updated = updated + 1
            else
                kept = kept + 1
            end
        end
    end
    return out, { added = added, updated = updated, kept = kept, rejected = rejected }
end

--- Áp payload annotations vào ReaderUI đang mở.
function M.apply_annotations(ui, payload)
    if type(ui) ~= "table" or type(ui.annotation) ~= "table" then return nil, "no_ui" end
    if type(payload) ~= "table" or type(payload.annotations) ~= "table" then return nil, "bad_payload" end

    local is_paging = ui.paging and true or false
    local remote_paging = payload.paging and true or false
    if is_paging ~= remote_paging then return nil, "paging_mismatch" end

    local local_list = ui.annotation.annotations
    if type(local_list) ~= "table" then local_list = {} end

    local merged, stats = M.annotations(local_list, payload.annotations, {})
    ui.annotation.annotations = merged
    pcall(function() ui.annotation:updateAnnotations(true, true) end)
    pcall(function() ui.view:resetHighlightBoxesCache() end)
    pcall(function() ui:saveSettings() end)
    pcall(function() UIManager:setDirty(ui.dialog or "all", "ui") end)
    return stats
end

--------------------------------------------------------------------------------
-- 3. writenote (notes/<id>.json) — union theo drawing.id
--------------------------------------------------------------------------------

local function newer(a, b)
    local ta = tostring(a or "")
    local tb = tostring(b or "")
    return ta > tb
end

--- @param local_doc table|nil
--- @param remote_doc table payload máy gửi
--- @param local_doc_id string id local (bắt buộc)
--- @param local_file string|nil đường dẫn sách trên máy này (ghi lại cho đúng)
function M.writenote(local_doc, remote_doc, local_doc_id, local_file)
    if type(remote_doc) ~= "table" or type(remote_doc.drawings) ~= "table" then
        return nil, nil, "bad_payload"
    end
    local out
    if type(local_doc) == "table" and type(local_doc.drawings) == "table" then
        out = copy(local_doc)
    else
        out = { version = 1, document_id = local_doc_id, drawings = {} }
    end
    out.drawings = out.drawings or {}

    local added, updated, kept = 0, 0, 0
    for id, d in pairs(remote_doc.drawings) do
        if type(id) == "string" and type(d) == "table" then
            local cur = out.drawings[id]
            if cur == nil then
                out.drawings[id] = copy(d)
                out.drawings[id].id = id
                added = added + 1
            elseif newer(d.updated, cur.updated) then
                out.drawings[id] = copy(d)
                out.drawings[id].id = id
                updated = updated + 1
            else
                kept = kept + 1
            end
        end
    end

    -- Giới hạn (không cắt im lặng)
    local count = 0
    for _ in pairs(out.drawings) do count = count + 1 end
    if count > MAX_DRAWINGS then return nil, nil, "limit_drawings" end
    for id, d in pairs(out.drawings) do
        local strokes = d.strokes or {}
        if #strokes > MAX_STROKES_PER_DRAWING then return nil, nil, "limit_strokes:" .. tostring(id) end
        for _i = 1, #strokes do
            local pts = strokes[_i].points or {}
            if #pts > MAX_POINTS_PER_STROKE then return nil, nil, "limit_points:" .. tostring(id) end
        end
    end

    out.document_id = local_doc_id
    if local_file then out.file = local_file end
    return out, { added = added, updated = updated, kept = kept }
end

--------------------------------------------------------------------------------
-- 4. pagestrokes (<id>.json) — union theo hash nội dung nét
--------------------------------------------------------------------------------

local function point_xy(p)
    if type(p) ~= "table" then return 0, 0 end
    local x = p.x
    local y = p.y
    if x == nil then x = p[1] end
    if y == nil then y = p[2] end
    return tonumber(x) or 0, tonumber(y) or 0
end

local function norm_points(points)
    local parts = {}
    for _i = 1, #(points or {}) do
        local x, y = point_xy(points[_i])
        parts[#parts + 1] = string.format("%.1f,%.1f", x, y)
    end
    return table.concat(parts, ";")
end

local function stroke_hash(page, s)
    return Util.sha256(tostring(page) .. "|" .. tostring(s.color) .. "|" .. tostring(s.width) .. "|" .. norm_points(s.points))
end

local function normalize_stroke(s, page)
    local out = { color = s.color, width = s.width, points = {} }
    if s.page ~= nil then out.page = s.page else out.page = tonumber(page) or page end
    for _i = 1, #(s.points or {}) do
        local p = s.points[_i]
        local x, y = point_xy(p)
        local np = { x = x, y = y }
        if type(p) == "table" then
            if p.p ~= nil then np.p = p.p end
            if p.v ~= nil then np.v = p.v end
        end
        out.points[#out.points + 1] = np
    end
    return out
end

function M.pagestrokes(local_store, remote_store, local_doc_id, local_file)
    if type(remote_store) ~= "table" or type(remote_store.pages) ~= "table" then
        return nil, nil, "bad_payload"
    end
    local out
    if type(local_store) == "table" and type(local_store.pages) == "table" then
        out = copy(local_store)
    else
        out = { version = 1, document_id = local_doc_id, pages = {}, meta = {} }
    end
    out.pages = out.pages or {}

    local added, duplicate, skipped = 0, 0, 0
    local page_count = 0
    for _ in pairs(out.pages) do page_count = page_count + 1 end

    for page, list in pairs(remote_store.pages) do
        if type(list) == "table" then
            if out.pages[page] == nil then
                out.pages[page] = {}
                page_count = page_count + 1
            end
            local target = out.pages[page]
            local seen = {}
            for _i = 1, #target do seen[stroke_hash(page, target[_i])] = true end
            for _i = 1, #list do
                local s = list[_i]
                if type(s) == "table" then
                    local h = stroke_hash(page, s)
                    if seen[h] then
                        duplicate = duplicate + 1
                    elseif #target >= MAX_STROKES_PER_PAGE then
                        skipped = skipped + 1
                    else
                        local ns = normalize_stroke(s, page)
                        target[#target + 1] = ns
                        seen[stroke_hash(page, ns)] = true
                        added = added + 1
                    end
                else
                    skipped = skipped + 1
                end
            end
        end
    end

    if page_count > MAX_PAGES then return nil, nil, "limit_pages" end

    out.document_id = local_doc_id
    if local_file then out.file = local_file end
    out.meta = out.meta or {}
    local total, pages = 0, 0
    for _ in pairs(out.pages) do
        pages = pages + 1
        total = total + #out.pages[_]
    end
    out.meta.strokes = total
    out.meta.pages = pages

    return out, { added = added, duplicate = duplicate, skipped_limit = skipped }
end

--------------------------------------------------------------------------------
-- Áp pending (book-scoped)
--------------------------------------------------------------------------------

local function doc_id_key(ui, which)
    local ds = ui.doc_settings
    if not ds then return nil end
    local key = which == "notes" and "writenote_document_id" or "viettrang_document_id"
    local id = ds:readSetting(key)
    local created = false
    if type(id) ~= "string" or id == "" then
        id = gen_id()
        ds:saveSetting(key, id)
        created = true
    end
    return id, created
end

function M.apply_writenote(ui, payload)
    if type(ui) ~= "table" or type(ui.doc_settings) ~= "table" then return nil, "no_ui" end
    local id, created = doc_id_key(ui, "notes")
    local path = DataStorage:getDataDir() .. "/notes/" .. id .. ".json"
    local raw = Util.read_file(path)
    local local_doc = raw and Util.json_decode(raw) or nil
    local book_file = ui.document and ui.document.file or nil
    local merged, stats, err = M.writenote(local_doc, payload, id, book_file)
    if not merged then return nil, err end
    local body = Util.json_encode(merged)
    if not body then return nil, "encode_failed" end
    Util.backup_daily(path)
    local ok, werr = Util.write_atomic(path, body)
    if not ok then return nil, tostring(werr or "write_failed") end
    if created then pcall(function() ui:saveSettings() end) end
    return stats
end

function M.apply_pagestrokes(ui, payload)
    if type(ui) ~= "table" or type(ui.doc_settings) ~= "table" then return nil, "no_ui" end
    local id, created = doc_id_key(ui, "pagestrokes")
    local path = DataStorage:getDataDir() .. "/pagestrokes/" .. id .. ".json"
    local raw = Util.read_file(path)
    local local_store = raw and Util.json_decode(raw) or nil
    local book_file = ui.document and ui.document.file or nil
    local merged, stats, err = M.pagestrokes(local_store, payload, id, book_file)
    if not merged then return nil, err end
    local body = Util.json_encode(merged)
    if not body then return nil, "encode_failed" end
    Util.backup_daily(path)
    local ok, werr = Util.write_atomic(path, body)
    if not ok then return nil, tostring(werr or "write_failed") end
    if created then pcall(function() ui:saveSettings() end) end
    return stats
end

--------------------------------------------------------------------------------
-- Pending store
--------------------------------------------------------------------------------

local PENDING_FILES = {
    annotations = "annotations.json",
    notes = "notes.json",
    pagestrokes = "pagestrokes.json",
    position = "position.json",
}

--- Mốc sửa đổi mới nhất trong thư mục .sdr của sách đang mở (mtime).
local function sdr_mtime(ui)
    local f = ui and ui.document and ui.document.file
    if type(f) ~= "string" or f == "" then return 0 end
    local sdr = f .. ".sdr"
    if lfs.attributes(sdr, "mode") ~= "directory" then return 0 end
    local newest = 0
    for name in lfs.dir(sdr) do
        if name ~= "." and name ~= ".." then
            local m = lfs.attributes(sdr .. "/" .. name, "modification") or 0
            if m > newest then newest = m end
        end
    end
    return newest
end

--- "YYYY-MM-DD HH:MM:SS" → epoch (nil nếu sai định dạng).
local function parse_dt(s)
    local y, mo, d, h, mi, se = tostring(s or "")
        :match("^(%d%d%d%d)%-(%d%d)%-(%d%d) (%d%d):(%d%d):(%d%d)$")
    if not y then return nil end
    return os.time{ year = tonumber(y), month = tonumber(mo), day = tonumber(d),
        hour = tonumber(h), min = tonumber(mi), sec = tonumber(se) }
end

--- Áp vị trí đang đọc (sync trang): ghi last_xpointer/last_page vào .sdr.
--- CHỈ gọi khi mở sách (không gọi lúc đang đọc — tránh nhảy trang).
--- Luật xung đột: remote CŨ hơn lần đọc local (.sdr mtime) → "stale" (bỏ, không lỗi).
--- payload = { xpointer = "...", page = N, percent = 0.xx, datetime = "YYYY-MM-DD HH:MM:SS" }
--- @param opts table|nil { mode = "auto"|"percent"|"highlight" }
function M.apply_position(ui, payload, opts)
    opts = opts or {}
    if type(payload) ~= "table" then return nil, "bad_payload" end
    local rts = parse_dt(payload.datetime)
    local lmtime = sdr_mtime(ui)
    if rts and lmtime > 0 and rts < lmtime - 60 then
        return nil, "stale"
    end
    local xp = type(payload.xpointer) == "string" and payload.xpointer ~= "" and payload.xpointer or nil
    local page = tonumber(payload.page)
    local pct = tonumber(payload.percent)
    if pct and pct > 1 then pct = pct / 100 end -- chấp nhận 0..1 hoặc 0..100
    if pct and pct < 0 then pct = 0 end
    if not xp and not page and not pct then return nil, "empty" end

    local hl_xp = payload.highlight_xpointer
    if type(hl_xp) ~= "string" or hl_xp == "" then hl_xp = nil end
    local hl_page = tonumber(payload.highlight_page)
    local mode = tostring(opts.mode or "auto")

    -- Chọn mốc: HIGHLIGHT cuối (chính xác theo văn bản) hay % sách
    local use_hl = false
    local function near(p)
        if p and page then return math.abs(p - page) <= 2 end
        return true
    end
    if hl_xp or hl_page then
        if mode == "highlight" then
            use_hl = true
        elseif mode == "percent" then
            use_hl = false
        else
            use_hl = near(hl_page) -- auto: chỉ khi gần chỗ đang đọc
        end
    end

    local ok_ev, Event = pcall(require, "ui/event")
    local jumped = false
    local how = nil
    if ok_ev and Event and ui and ui.handleEvent then
        if use_hl then
            if hl_xp then
                local okj = pcall(function() ui:handleEvent(Event:new("GotoXPointer", hl_xp)) end)
                if okj then jumped, how = true, "highlight-xpointer" end
            elseif hl_page then
                local okj = pcall(function() ui:handleEvent(Event:new("GotoPage", hl_page)) end)
                if okj then jumped, how = true, "highlight-page" end
            end
        end
        -- Fallback: percent (ổn định giữa máy) → xpointer → page
        if not jumped and pct then
            local okj = pcall(function() ui:handleEvent(Event:new("GotoPercent", pct * 100)) end)
            if okj then jumped, how = true, "percent" end
        end
        if not jumped and xp then
            local okj = pcall(function() ui:handleEvent(Event:new("GotoXPointer", xp)) end)
            if okj then jumped, how = true, "xpointer" end
        end
        if not jumped and page then
            local okj = pcall(function() ui:handleEvent(Event:new("GotoPage", page)) end)
            if okj then jumped, how = true, "page" end
        end
    end

    -- Lưu vị trí THỰC sau khi nhảy (để mở lại đúng chỗ; tránh ghi số trang "ảo")
    local cur_xp, cur_page
    pcall(function() if ui.document and ui.document.getXPointer then cur_xp = ui.document:getXPointer() end end)
    pcall(function() if ui.rolling and ui.rolling.current_page then cur_page = ui.rolling.current_page end end)
    if not cur_page then
        pcall(function() if ui.paging and ui.paging.current_page then cur_page = ui.paging.current_page end end)
    end
    local ds = ui and ui.doc_settings
    if ds then
        local sx = cur_xp or xp
        if sx then pcall(function() ds:saveSetting("last_xpointer", sx) end) end
        if cur_page or page then pcall(function() ds:saveSetting("last_page", cur_page or page) end) end
        pcall(function() ui:saveSettings() end)
    end

    if not ds and not jumped then return nil, "no_target" end
    return { xpointer = cur_xp or xp, page = cur_page or page, percent = pct,
        how = how, used_highlight = use_hl }
end

function M.stage(book_md5, kind, body, meta)
    if type(book_md5) ~= "string" or not book_md5:match("^%x+$") or #book_md5 ~= 32 then
        return nil, "bad_md5"
    end
    local file = PENDING_FILES[kind]
    if not file then return nil, "bad_kind" end
    local dir = Util.pending_dir() .. "/" .. book_md5
    if not Util.ensure_dir(dir) then return nil, "mkdir_failed" end

    local ok, err = Util.write_atomic(dir .. "/" .. file, body)
    if not ok then return nil, tostring(err) end

    local meta_path = dir .. "/meta.json"
    local old = Util.read_file(meta_path)
    local m = old and Util.json_decode(old) or {}
    if type(m) ~= "table" then m = {} end
    m.title = (meta and meta.title) or m.title
    m.sender = (meta and meta.sender) or m.sender
    m.received_at = os.time()
    m.kinds = m.kinds or {}
    m.kinds[kind] = true
    local body_meta = Util.json_encode(m)
    if body_meta then Util.write_atomic(meta_path, body_meta) end
    return true
end

function M.has_pending(book_md5)
    local dir = Util.pending_dir() .. "/" .. tostring(book_md5)
    if lfs.attributes(dir, "mode") ~= "directory" then return false end
    for _k, file in pairs(PENDING_FILES) do
        if lfs.attributes(dir .. "/" .. file, "mode") == "file" then return true end
    end
    return false
end

local function dir_empty(dir)
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then return false end
    end
    return true
end

--- Áp pending của sách đang mở.
--- opts.skip = { position = true, ... } → KHÔNG áp loại đó (để lượt sau).
--- @return summary|nil, err|nil
function M.apply_pending(ui, book_md5, opts)
    opts = opts or {}
    local skip = opts.skip or {}
    local dir = Util.pending_dir() .. "/" .. tostring(book_md5)
    if lfs.attributes(dir, "mode") ~= "directory" then return nil, "none" end

    local summary = { annotations = nil, notes = nil, pagestrokes = nil, position = nil, errors = {} }
    local applied = 0
    for kind, file in pairs(PENDING_FILES) do
        local path = dir .. "/" .. file
        local raw = Util.read_file(path)
        if raw and not skip[kind] then
            local payload = Util.json_decode(raw)
            if not payload then
                summary.errors[#summary.errors + 1] = kind .. ":bad_json"
            else
                local stats, err
                if kind == "annotations" then
                    stats, err = M.apply_annotations(ui, payload)
                elseif kind == "notes" then
                    stats, err = M.apply_writenote(ui, payload)
                elseif kind == "position" then
                    stats, err = M.apply_position(ui, payload, { mode = opts.mode })
                else
                    stats, err = M.apply_pagestrokes(ui, payload)
                end
                if stats then
                    summary[kind] = stats
                    os.remove(path)
                    applied = applied + 1
                elseif err == "stale" then
                    -- vị trí remote cũ hơn lần đọc trên máy này → bỏ (không phải lỗi)
                    os.remove(path)
                    summary.stale = (summary.stale or 0) + 1
                    applied = applied + 1
                else
                    summary.errors[#summary.errors + 1] = kind .. ":" .. tostring(err)
                end
            end
        end
    end

    -- còn payload nào chưa áp không? nếu hết thì dọn meta.json + thư mục
    local left = false
    for _k, f in pairs(PENDING_FILES) do
        if lfs.attributes(dir .. "/" .. f, "mode") == "file" then left = true end
    end
    if not left then
        os.remove(dir .. "/meta.json")
        if dir_empty(dir) then os.remove(dir) end
    end

    if applied == 0 and #summary.errors == 0 then return nil, "none" end
    return summary
end

--- Dọn pending cũ (> days ngày). @return số gói đã xoá
function M.cleanup_stale(days)
    local base = Util.pending_dir()
    if lfs.attributes(base, "mode") ~= "directory" then return 0 end
    local cutoff = os.time() - (tonumber(days) or 30) * 86400
    local removed = 0
    for name in lfs.dir(base) do
        if name ~= "." and name ~= ".." then
            local dir = base .. "/" .. name
            if lfs.attributes(dir, "mode") == "directory" then
                local meta = Util.read_file(dir .. "/meta.json")
                local m = meta and Util.json_decode(meta) or nil
                local at = m and tonumber(m.received_at) or nil
                if at and at < cutoff then
                    for _k, f in pairs(PENDING_FILES) do os.remove(dir .. "/" .. f) end
                    os.remove(dir .. "/meta.json")
                    os.remove(dir)
                    removed = removed + 1
                end
            end
        end
    end
    return removed
end

M.gen_id = gen_id
M.PENDING_FILES = PENDING_FILES

return M
