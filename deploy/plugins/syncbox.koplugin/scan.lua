--[[--
scan.lua — thu thập dữ liệu để gửi (ai-notes · nét vẽ · note/highlight).

Khoá sách = partial_md5_checksum (băm nội dung, path-independent).
document_id của writenote/viettrang là random theo máy → KHÔNG dùng làm khoá.

Kết quả:
  {
    manifest = {v=1, from={...}, scope={...}, files={...}, total_bytes=N},
    items    = { {index, name, kind, path, size, sha256, book_md5, book_key_kind, book_title}, ... },
    stats    = { ai_notes=n, notes=n, pagestrokes=n, annotations=n, bytes=N, books=n },
    skipped  = { temp=n, corrupt=n, no_book=n, limit=n, too_big=n, duplicate=n, missing=n },
  }

@module syncbox (scan)
]]

local lfs = require("libs/libkoreader-lfs")
local DocSettings = require("docsettings")
local DataStorage = require("datastorage")
local logger = require("logger")

local Util = require("sb_util")

local Scan = {}

-- E6f: path IO-được cho file sách trong SAF tree (elite). lfs/io.open path ảo
-- có thể denied (Android 16 cả stat cũng fail) → resolve sang bản copy cache.
-- Path GỐC vẫn giữ cho key/title; chỉ IO dùng bản resolve. Ngoài tree/khác
-- flavor: trả nguyên (0 đổi hành vi).
local function io_path_for(path)
    if type(path) ~= "string" or path == "" then return path end
    if lfs.attributes(path, "mode") ~= nil then return path end
    if Util.in_tree and Util.in_tree(path) and Util.native_path then
        return Util.native_path(path) or path
    end
    return path
end

local CAPS = {
    ai_file = 2 * 1024 * 1024,
    ai_files = 300,
    draw_file = 5 * 1024 * 1024,
    draw_files = 300,
    ann_books = 400,
    ann_bytes = 20 * 1024 * 1024,
    -- Sách: cap riêng (server MAX_BOOK_MB=80, request body Workers ≤100MB)
    book_file = 80 * 1024 * 1024,
    total_bytes = 200 * 1024 * 1024,
}

-- Định dạng sách được gửi (kind = "book")
local BOOK_EXTS = {
    epub = true, pdf = true, mobi = true, prc = true, pdb = true, azw3 = true, azw = true,
    fb2 = true, djvu = true, cbz = true, cbr = true, cb7 = true, txt = true, rtf = true,
    html = true, htm = true, xhtml = true, md = true, zip = true,
}

local DRAW_DIRS = {
    notes = { dir = "notes", kind = "notes" },
    pagestrokes = { dir = "pagestrokes", kind = "pagestrokes" },
}

local function is_temp(name)
    return name:match("%.tmp$") ~= nil
        or name:match("%.old$") ~= nil
        or name:match("%.part$") ~= nil
        or name:match("%.bak%-%d+$") ~= nil
        or name:match("%.corrupt%-%d+$") ~= nil
end

local function new_result(scope)
    return {
        scope = scope,
        items = {},
        stats = { ai_notes = 0, notes = 0, pagestrokes = 0, annotations = 0, bytes = 0, books = 0 },
        skipped = { temp = 0, corrupt = 0, no_book = 0, limit = 0, too_big = 0, duplicate = 0, missing = 0 },
        seen = {},
        counted = {}, -- đánh dấu sách ĐÃ ĐẾM — KHÔNG dùng seen (tránh trùng key dedupe "book|md5")
    }
end

local function can_add(res, size)
    if res.stats.bytes + size > CAPS.total_bytes then
        res.skipped.limit = res.skipped.limit + 1
        return false
    end
    return true
end

local function add_item(res, item)
    -- Sách (kind=book) dùng book_md5 thay sha256 (ffi/sha2 không hash dòng được file lớn)
    if not item.sha256 and item.kind ~= "book" then
        res.skipped.corrupt = res.skipped.corrupt + 1
        return false
    end
    local key = item.kind .. "|" .. tostring(item.book_md5 or item.name)
    if res.seen[key] then
        res.skipped.duplicate = res.skipped.duplicate + 1
        return false
    end
    res.seen[key] = true
    item.index = #res.items + 1
    res.items[#res.items + 1] = item
    res.stats[item.kind] = (res.stats[item.kind] or 0) + 1
    res.stats.bytes = res.stats.bytes + item.size
    res.counted = res.counted or {}
    if item.book_md5 and not res.counted[item.book_md5] then
        res.counted[item.book_md5] = true
        res.stats.books = res.stats.books + 1
    end
    return true
end

--------------------------------------------------------------------------------
-- AI-notes
--------------------------------------------------------------------------------

local function scan_ai_notes(res)
    local dir = DataStorage:getDataDir() .. "/ai-notes"
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    local count = 0
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then
            local path = dir .. "/" .. name
            if is_temp(name) then
                res.skipped.temp = res.skipped.temp + 1
            elseif name:match("%.md$") and lfs.attributes(path, "mode") == "file" then
                local size = lfs.attributes(path, "size")
                if count >= CAPS.ai_files or (size or 0) > CAPS.ai_file then
                    res.skipped.limit = res.skipped.limit + 1
                elseif can_add(res, size) then
                    local sha = Util.sha256_file(path)
                    if sha then
                        count = count + 1
                        add_item(res, {
                            name = name, kind = "ai_notes", path = path,
                            size = size, sha256 = sha,
                        })
                    else
                        res.skipped.corrupt = res.skipped.corrupt + 1
                    end
                end
            end
        end
    end
end

--------------------------------------------------------------------------------
-- Nét vẽ (writenote: notes/ · viettrang: pagestrokes/)
--------------------------------------------------------------------------------

local function book_key_for(doc)
    local file = doc and doc.file
    if type(file) ~= "string" or file == "" then return nil, nil, nil end
    local iofile = io_path_for(file)
    if lfs.attributes(iofile, "mode") == "file" then
        local md5 = Util.partial_md5(iofile)
        if md5 then return md5, "content", Util.safe_basename(file) end
    end
    local base = Util.safe_basename(file)
    if not base then return nil, nil, nil end
    local md5 = Util.md5(base)
    if not md5 then return nil, nil, nil end
    return md5, "filename", base
end

local function scan_drawings(res, spec)
    local dir = DataStorage:getDataDir() .. "/" .. spec.dir
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    local count = 0
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then
            local path = dir .. "/" .. name
            if is_temp(name) then
                res.skipped.temp = res.skipped.temp + 1
            elseif name:match("%.json$") and lfs.attributes(path, "mode") == "file" then
                local size = lfs.attributes(path, "size") or 0
                if count >= CAPS.draw_files or size > CAPS.draw_file then
                    res.skipped.limit = res.skipped.limit + 1
                elseif can_add(res, size) then
                    local raw = Util.read_file(path)
                    local doc = raw and Util.json_decode(raw) or nil
                    local valid = doc and (type(doc.drawings) == "table" or type(doc.pages) == "table")
                    if not valid then
                        res.skipped.corrupt = res.skipped.corrupt + 1
                    else
                        local md5, key_kind, title = book_key_for(doc)
                        if not md5 then
                            res.skipped.no_book = res.skipped.no_book + 1
                        else
                            local sha = Util.sha256(raw)
                            if sha then
                                count = count + 1
                                add_item(res, {
                                    name = name, kind = spec.kind, path = path,
                                    size = size, sha256 = sha,
                                    book_md5 = md5, book_key_kind = key_kind,
                                    book_title = title or "",
                                })
                            else
                                res.skipped.corrupt = res.skipped.corrupt + 1
                            end
                        end
                    end
                end
            end
        end
    end
end

--------------------------------------------------------------------------------
-- Note / highlight / bookmark
--------------------------------------------------------------------------------

local function guess_paging(ann)
    if type(ann) ~= "table" then return nil end
    return type(ann.page) == "number" and true or nil
end

local function collect_annotations(res, ui, tmpdir)
    local candidates = {}
    local seen_file = {}

    local function push(file)
        if type(file) == "string" and file ~= "" and not seen_file[file] then
            seen_file[file] = true
            candidates[#candidates + 1] = file
        end
    end

    -- Sách đang mở
    if ui and ui.document and ui.document.file then
        push(ui.document.file)
    end
    -- Lịch sử đọc (tối đa 200)
    local ok, ReadHistory = pcall(require, "readhistory")
    if ok and ReadHistory then
        pcall(function() ReadHistory:_read() end)
        local hist = ReadHistory.hist or {}
        for _i = 1, math.min(#hist, 200) do
            push(hist[_i] and hist[_i].file)
        end
    end

    local bytes = 0
    local books = 0
    local device_id = ""
    pcall(function() device_id = G_reader_settings:readSetting("device_id") or "" end)

    for _i = 1, #candidates do
        if books >= CAPS.ann_books then
            res.skipped.limit = res.skipped.limit + 1
        else
            local file = candidates[_i]
            local iofile = io_path_for(file)
            if lfs.attributes(iofile, "mode") ~= "file" then
                res.skipped.missing = res.skipped.missing + 1
            else
                local ds, list, md5
                pcall(function()
                    ds = DocSettings:open(iofile)
                    list = ds:readSetting("annotations")
                    md5 = ds:readSetting("partial_md5_checksum")
                end)
                if type(list) == "table" and #list > 0 then
                    md5 = md5 or Util.partial_md5(iofile)
                    if not md5 then
                        res.skipped.no_book = res.skipped.no_book + 1
                    else
                        local paging = guess_paging(list[1])
                        local payload = {
                            v = 1,
                            device_id = device_id,
                            datetime = Util.now_str(),
                            paging = paging,
                            annotations = list,
                        }
                        local body = Util.json_encode(payload)
                        local size = body and #body or 0
                        if not body then
                            res.skipped.corrupt = res.skipped.corrupt + 1
                        elseif bytes + size > CAPS.ann_bytes or not can_add(res, size) then
                            res.skipped.limit = res.skipped.limit + 1
                        else
                            local name = "annotations-" .. md5 .. ".json"
                            local path = tmpdir .. "/" .. name
                            local okw = Util.write_atomic(path, body)
                            if not okw then
                                res.skipped.corrupt = res.skipped.corrupt + 1
                            else
                                -- 2026-11-26: size/sha PHẢI lấy từ FILE (server băm bytes
                                -- nhận được → lệch với #body/sha(body) gây 409 sha mismatch)
                                local fsize = lfs.attributes(path, "size") or size
                                local sha = Util.sha256_file(path)
                                if sha and add_item(res, {
                                    name = name, kind = "annotations", path = path,
                                    size = fsize, sha256 = sha,
                                    book_md5 = md5, book_key_kind = "content",
                                    book_title = Util.safe_basename(file) or "",
                                }) then
                                    books = books + 1
                                    bytes = bytes + size
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

--------------------------------------------------------------------------------
-- Sách (file đang đọc) — kind = "book"
--------------------------------------------------------------------------------

local function scan_book(res, opts)
    local file = opts.book_path
    if type(file) ~= "string" or file == "" then
        file = opts.ui and opts.ui.document and opts.ui.document.file
    end
    if type(file) ~= "string" or file == "" then return end
    -- E6f: elite/tree: lfs.stat path ảo có thể fail (Android 16 cả stat cũng
    -- denied) → resolve sang bản copy cache cho MỌI thao tác IO dưới đây.
    -- Path GỐC vẫn giữ trong item (title/path/book_map), chỉ IO dùng bản resolve.
    local iofile = file
    if lfs.attributes(file, "mode") ~= "file" then
        if Util.in_tree and Util.in_tree(file) and Util.native_path then
            iofile = Util.native_path(file) or file
        end
        if lfs.attributes(iofile, "mode") ~= "file" then
            res.skipped.missing = res.skipped.missing + 1
            return
        end
    end

    local name = Util.safe_basename(file) or ""
    local ext = name:match("%.([%w]+)$")
    ext = ext and ext:lower() or ""
    if not BOOK_EXTS[ext] then
        res.skipped.corrupt = res.skipped.corrupt + 1
        return
    end

    local size = lfs.attributes(iofile, "size") or 0
    if size <= 0 or size > CAPS.book_file then
        res.skipped.too_big = res.skipped.too_big + 1
        return
    end
    if not can_add(res, size) then return end

    local md5 = Util.partial_md5(iofile)
    if not md5 then
        res.skipped.no_book = res.skipped.no_book + 1
        return
    end

    local title = name
    pcall(function()
        local ds = DocSettings:open(iofile)
        local props = ds:readSetting("doc_props")
        if type(props) == "table" then
            local t = props.title
            if type(t) == "string" and t ~= "" then title = t end
        end
    end)

    add_item(res, {
        name = name, kind = "book", path = file, size = size,
        sha256 = nil, book_md5 = md5, book_key_kind = "content",
        book_title = title,
    })
end

--------------------------------------------------------------------------------
-- Vị trí đang đọc (sync trang) — kind = "position"
--------------------------------------------------------------------------------

local function scan_position(res, opts)
    local file = opts.book_path
    if type(file) ~= "string" or file == "" then
        file = opts.ui and opts.ui.document and opts.ui.document.file
    end
    if type(file) ~= "string" or file == "" then return end
    local iofile = io_path_for(file)
    if lfs.attributes(iofile, "mode") ~= "file" then
        res.skipped.missing = res.skipped.missing + 1
        return
    end

    local live = opts.ui and opts.ui.doc_settings
    local sidecar
    pcall(function() sidecar = DocSettings:open(iofile) end)
    local function read(k)
        local v
        if live then pcall(function() v = live:readSetting(k) end) end
        if v == nil and sidecar then pcall(function() v = sidecar:readSetting(k) end) end
        return v
    end

    local xp = read("last_xpointer")
    if type(xp) ~= "string" or xp == "" then xp = nil end
    local page = tonumber(read("last_page"))
    local pct = tonumber(read("percent_finished"))
    if not xp and not page then
        res.skipped.no_book = res.skipped.no_book + 1
        return
    end

    local md5 = Util.partial_md5(iofile)
    if not md5 then
        res.skipped.no_book = res.skipped.no_book + 1
        return
    end

    -- HIGHLIGHT cuối (mốc chính xác theo văn bản) — tuỳ chọn cho sync vị trí
    -- (Dấu trang của KOReader để phiên sau.)
    local hl_xp, hl_page, hl_dt
    local list
    pcall(function()
        local live_list = opts.ui and opts.ui.annotation and opts.ui.annotation.annotations
        if type(live_list) == "table" then
            list = live_list
        elseif sidecar then
            list = sidecar:readSetting("annotations")
        end
    end)
    if type(list) == "table" then
        for _i = 1, #list do
            local a = list[_i]
            if type(a) == "table" and a.page ~= nil and a.drawer ~= nil then
                local dt = tostring(a.datetime_updated or a.datetime or "")
                if dt ~= "" and (hl_dt == nil or dt > hl_dt) then
                    if type(a.page) == "string" and a.page ~= "" then
                        hl_dt, hl_xp, hl_page = dt, a.page, tonumber(a.pageno)
                    elseif type(a.page) == "number" then
                        hl_dt, hl_xp, hl_page = dt, nil, a.page
                    end
                end
            end
        end
    end

    local body = Util.json_encode({
        v = 1, book_md5 = md5, xpointer = xp, page = page,
        percent = pct, datetime = Util.now_str(),
        highlight_xpointer = hl_xp, highlight_page = hl_page, highlight_datetime = hl_dt,
    })
    if not body then
        res.skipped.corrupt = res.skipped.corrupt + 1
        return
    end
    local size = #body
    if not can_add(res, size) then return end

    local name = "position-" .. md5 .. ".json"
    local path = opts.tmpdir .. "/" .. name
    if not Util.write_atomic(path, body) then
        res.skipped.corrupt = res.skipped.corrupt + 1
        return
    end
    -- 2026-11-26: size/sha từ FILE sau write (tránh lệch bytes với Content-Length)
    local fsize = lfs.attributes(path, "size") or size
    add_item(res, {
        name = name, kind = "position", path = path, size = fsize,
        sha256 = Util.sha256_file(path),
        book_md5 = md5, book_key_kind = "content",
        book_title = Util.safe_basename(file) or "",
    })
end

--------------------------------------------------------------------------------
-- Quét THEO 1 SÁCH (dùng cho Owner Sync: chỉ sync sách trong thư mục ebooks)
--------------------------------------------------------------------------------

--- Items AI-notes (toàn cục) — dùng cho gói owner "ai_notes".
function Scan.ai_items(tmpdir)
    local res = new_result({ ai_notes = true })
    pcall(scan_ai_notes, res)
    return res.items, res.stats
end

--- Vị trí đang đọc của ĐÚNG 1 sách (kind=position, dùng cho Owner Sync).
function Scan.position_for_book(book_path, tmpdir)
    local res = new_result({ position = true })
    pcall(scan_position, res, { book_path = book_path, tmpdir = tmpdir })
    return res.items[1]
end

function Scan.is_book_ext(ext)
    return BOOK_EXTS[ext] == true
end

--- Tổng dung lượng AI-notes (chỉ đọc size — KHÔNG hash; dùng để quyết định auto sync).
function Scan.ai_total_bytes()
    local dir = DataStorage:getDataDir() .. "/ai-notes"
    if lfs.attributes(dir, "mode") ~= "directory" then return 0 end
    local total = 0
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." and name:match("%.md$") and not is_temp(name) then
            total = total + (lfs.attributes(dir .. "/" .. name, "size") or 0)
        end
    end
    return total
end

--- Quét notes/pagestrokes/annotations của ĐÚNG 1 sách (theo partial_md5 nội dung).
--- @param book_path string
--- @param kinds table {notes=?,pagestrokes=?,annotations=?}
--- @param tmpdir string
--- @return items, stats|nil
function Scan.for_book(book_path, kinds, tmpdir, opts)
    kinds = kinds or {}
    opts = opts or {}
    if type(book_path) ~= "string" or book_path == "" then return nil, nil end
    -- E6f: như scan_book — stat-guard cho path tree, giữ path gốc cho key.
    local iofile = book_path
    if lfs.attributes(book_path, "mode") ~= "file" then
        if Util.in_tree and Util.in_tree(book_path) and Util.native_path then
            iofile = Util.native_path(book_path) or book_path
        end
        if lfs.attributes(iofile, "mode") ~= "file" then return nil, nil end
    end
    local md5 = Util.partial_md5(iofile)
    if not md5 then return nil, nil end

    local res = new_result(kinds)
    local title = Util.safe_basename(book_path) or ""

    -- nét vẽ (writenote/pagestrokes) của đúng sách này
    for _k, spec in pairs(DRAW_DIRS) do
        if kinds[spec.kind] then
            local dir = DataStorage:getDataDir() .. "/" .. spec.dir
            if lfs.attributes(dir, "mode") == "directory" then
                for name in lfs.dir(dir) do
                    if name ~= "." and name ~= ".." and name:match("%.json$") and not is_temp(name) then
                        local path = dir .. "/" .. name
                        local raw = Util.read_file(path)
                        local doc = raw and Util.json_decode(raw) or nil
                        if doc then
                            local dmd5 = book_key_for(doc)
                            if dmd5 == md5 then
                                local size = lfs.attributes(path, "size") or #raw
                                local sha = Util.sha256(raw)
                                if sha and can_add(res, size) then
                                    add_item(res, {
                                        name = name, kind = spec.kind, path = path,
                                        size = size, sha256 = sha,
                                        book_md5 = md5, book_key_kind = "content",
                                        book_title = title,
                                    })
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- note/highlight: ƯU TIÊN bộ nhớ LIVE khi sách đang mở (highlight mới chưa flush .sdr)
    if kinds.annotations then
        local list
        local live = opts.ui and opts.ui.annotation
        if live and type(live.annotations) == "table" then
            list = live.annotations
        else
            local ds
            pcall(function()
                ds = DocSettings:open(book_path)
                list = ds:readSetting("annotations")
            end)
        end
        if type(list) == "table" and #list > 0 then
            local device_id = ""
            pcall(function() device_id = G_reader_settings:readSetting("device_id") or "" end)
            -- datetime = mốc của annotation MỚI NHẤT (KHÔNG dùng now) → sha ổn định,
            -- tránh đẩy lại gói ghi chú mỗi lượt sync (gây ANR/traffic).
            local newest = ""
            for _i = 1, #list do
                local dt = list[_i] and list[_i].datetime
                if type(dt) == "string" and dt > newest then newest = dt end
            end
            local payload = {
                v = 1, device_id = device_id, datetime = newest,
                paging = guess_paging(list[1]), annotations = list,
            }
            local body = Util.json_encode(payload)
            if body then
                local size = #body
                local name = "annotations-" .. md5 .. ".json"
                local path = tmpdir .. "/" .. name
                if can_add(res, size) and Util.write_atomic(path, body) then
                    -- 2026-11-26: lấy size/sha từ FILE (xem scan_annotations ở trên)
                    local fsize = lfs.attributes(path, "size") or size
                    local fsha = Util.sha256_file(path)
                    add_item(res, {
                        name = name, kind = "annotations", path = path,
                        size = fsize, sha256 = fsha,
                        book_md5 = md5, book_key_kind = "content",
                        book_title = title,
                    })
                end
            end
        end
    end

    return res.items, res.stats
end

--- Manifest tối thiểu từ danh sách items (dùng cho owner push).
function Scan.manifest_for(items, scope, device_label, app, device_id)
    local files, bytes = {}, 0
    for _i = 1, #(items or {}) do
        local it = items[_i]
        it.index = _i
        files[_i] = {
            index = _i, name = it.name, kind = it.kind, size = it.size,
            sha256 = it.sha256, book_md5 = it.book_md5,
            book_key_kind = it.book_key_kind, book_title = it.book_title,
        }
        bytes = bytes + (it.size or 0)
    end
    -- Ưu tiên UUID syncbox (để máy nhận biết gói của CHÍNH nó mà bỏ qua).
    local dev_id = device_id
    if type(dev_id) ~= "string" or dev_id == "" then
        pcall(function() dev_id = G_reader_settings:readSetting("device_id") or "" end)
    end
    if type(dev_id) ~= "string" or dev_id == "" then dev_id = "unknown-device" end
    local sc = {}
    for k in pairs(scope or {}) do sc[k] = scope[k] and true or false end
    return {
        v = 1,
        from = {
            device_id = dev_id,
            label = Util.clean_text(device_label or "", 100),
            app = Util.clean_text(app or "KhoSach syncbox", 64),
        },
        scope = sc,
        files = files,
        total_bytes = bytes,
    }
end

--------------------------------------------------------------------------------
-- Public
--------------------------------------------------------------------------------

--- @param opts { scope=table, ui=table|nil, tmpdir=string, device_label=string, app=string }
function Scan.collect(opts)
    opts = opts or {}
    local scope = opts.scope or {}
    local res = new_result(scope)
    local tmpdir = opts.tmpdir
    if not tmpdir or not Util.ensure_dir(tmpdir) then
        return nil, { kind = "local", message = "no_tmpdir" }
    end

    -- KHÔNG nuốt lỗi im lặng: ghi log để chẩn đoán trên máy
    local function safe(fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then logger.warn("syncbox scan error:", tostring(err)) end
    end
    if scope.ai_notes then safe(scan_ai_notes, res) end
    if scope.notes then safe(scan_drawings, res, DRAW_DIRS.notes) end
    if scope.pagestrokes then safe(scan_drawings, res, DRAW_DIRS.pagestrokes) end
    if scope.annotations then safe(collect_annotations, res, opts.ui, tmpdir) end
    if scope.book then safe(scan_book, res, opts) end
    if scope.position then safe(scan_position, res, opts) end

    if #res.items == 0 then
        return nil, { kind = "empty" }
    end

    local device_id = ""
    pcall(function() device_id = G_reader_settings:readSetting("device_id") or "" end)
    if device_id == "" then
        device_id = "unknown-device"
    end

    local files = {}
    for _i = 1, #res.items do
        local it = res.items[_i]
        files[_i] = {
            index = it.index,
            name = it.name,
            kind = it.kind,
            size = it.size,
            sha256 = it.sha256,
            book_md5 = it.book_md5,
            book_key_kind = it.book_key_kind,
            book_title = it.book_title,
        }
    end

    local manifest = {
        v = 1,
        from = {
            device_id = device_id,
            label = Util.clean_text(opts.device_label or "", 100),
            app = Util.clean_text(opts.app or "KhoSach syncbox", 64),
        },
        scope = {
            ai_notes = scope.ai_notes and true or false,
            notes = scope.notes and true or false,
            pagestrokes = scope.pagestrokes and true or false,
            annotations = scope.annotations and true or false,
            book = scope.book and true or false,
            position = scope.position and true or false,
        },
        files = files,
        total_bytes = res.stats.bytes,
    }

    logger.info("syncbox scan: files", #res.items, "bytes", res.stats.bytes,
        string.format("skipped dup=%d too_big=%d missing=%d corrupt=%d no_book=%d limit=%d",
            res.skipped.duplicate, res.skipped.too_big, res.skipped.missing,
            res.skipped.corrupt, res.skipped.no_book, res.skipped.limit))
    return { manifest = manifest, items = res.items, stats = res.stats, skipped = res.skipped }
end

Scan.CAPS = CAPS
Scan.is_temp = is_temp

return Scan
